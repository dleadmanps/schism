extends Node
## Defences that grow by themselves (tools/godot.sh -- --probe=fort): the ring round both HQs, and posts step by step, for both sides.

var game: Node
var map: Node3D
var forts: RefCounted
var fails := 0

func run(sec: float) -> void:
	for i in int(round(sec / 0.05)):
		if not game.over:
			game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	map = game.map
	forts = game.forts
	if game.args.has("bare"):      # to compare with: the ground without any of it
		for f in ["unbound", "concord"]:
			print("FORT bare: %s has room for %d farms" % [f, _farms(f)])
		get_tree().quit()
		return
	_home()
	if game.args.has("home"):
		get_tree().quit()
		return
	for f in ["unbound", "concord"]:
		_post(f)
	if game.args.has("posts"):
		get_tree().quit()
		return
	for f in ["unbound", "concord"]:
		_man(f)
	for f in ["unbound", "concord"]:
		_joined(f)
	_raids()
	print("==== PROBE FORT %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

func _picture(c0: Vector2i, r: int) -> void:
	for y in range(c0.y - r, c0.y + r + 1):
		var l := "   "
		for x in range(c0.x - r, c0.x + r + 1):
			var c := Vector2i(x, y)
			if not map.in_bounds(c):
				l += "  "
				continue
			var ch := "R" if map.terr(c) == "road" else ("~" if ["water", "ford", "bridge"].has(map.terr(c)) else ("m" if map.terr(c) == "mountain" else "."))
			if map.feature[map.idx(c)] == map.F_FOXHOLE:
				ch = "o"
			if map.blocked.has(c):
				ch = "="
			if map.solid.has(c):
				ch = "#"
			for e in game.entities:
				if e.is_building and e.is_turret and e.cell == c:
					ch = "G" if e.is_gun else "A"
			l += ch + " "
		print(l)

## Can every kind of unit get from the HQ to all crossings, own posts and strongholds (4-neighbour steps, as wide vehicles need)?
func _cut(f: String) -> Array:
	var out: Array = []
	for cls in ["walk", "wheeled", "tracked"]:
		var seen: PackedByteArray = game.works._reach(map.hq_cells[f], {}, cls)
		for k in map.crossings + map.stronghold_cells + [map.hq_cells[Data.other(f)]]:
			var hit := false
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var q: Vector2i = k + Vector2i(dx, dy)
					hit = hit or (map.in_bounds(q) and seen[map.idx(q)] != 0)
			if not hit:
				out.append([cls, k])
	return out

## The most that fit, filling up from each corner in turn.
func _farms(f: String) -> int:
	var fs: RefCounted = game.fac(f)
	var all: Array = []
	for y in 64:
		for x in 64:
			if game.can_place(f, fs.economy_id, Vector2i(x, y)) == "":
				all.append(Vector2(x, y))
	var most := 0
	for corner in [Vector2(0, 0), Vector2(63, 0), Vector2(0, 63), Vector2(63, 63), Vector2(map.hq_cells[f])]:
		all.sort_custom(func(p: Vector2, q: Vector2) -> bool: return p.distance_to(corner) < q.distance_to(corner))
		var got: Array = []
		for c in all:
			if got.all(func(o: Vector2) -> bool: return o.distance_to(c) >= 5.0):
				got.append(c)
		most = maxi(most, got.size())
	print("FORT %s: %d places for a farm, %d at once" % [f, all.size(), most])
	return most

func _home() -> void:
	var n := {}
	for f in ["unbound", "concord"]:
		n[f] = {}
		for p in forts.home[f]:
			n[f][p["kind"]] = int(n[f].get(p["kind"], 0)) + 1
		print(f, " ", n[f])
		_picture(map.hq_cells[f], 13)
	var u: Dictionary = n["unbound"]
	var c: Dictionary = n["concord"]
	check("both HQs: as many walls, holes and guns", absi(u.get("wall", 0) - c.get("wall", 0)) <= 3 and absi(u.get("hole", 0) - c.get("hole", 0)) <= 1 and u["auto"] + u["gun"] == 6 and c["auto"] + c["gun"] == 6 and u["wall"] >= 18, "%s %s" % [u, c])
	for f in ["unbound", "concord"]:
		var cut := _cut(f)
		check(f + ": every way from the HQ is open", cut.is_empty(), str(cut.slice(0, 4)))
		check(f + ": five farms or more still fit at the start", _farms(f) >= 5, str(_farms(f)))
		var b: Node = game.fac(f).hq
		var out := 0
		for uid in Data.factions[f]["units"]:
			if not Data.units[uid].has("needs_water"):
				var way: Array = map.find_path("wheeled" if f == "unbound" else "tracked", map.cell_of(game.exit_spot(b, uid)), map.hq_cells[Data.other(f)])
				out += int(not way.is_empty() and way[-1].distance_to(Vector2(map.hq_cells[Data.other(f)])) < 5.0)
		check(f + ": whoever is trained gets out", out >= 6, str(out))

func _place_post(f: String) -> Node:
	var fs: RefCounted = game.fac(f)
	var h := Vector2(map.hq_cells[f])
	var foe := Vector2(map.hq_cells[Data.other(f)])
	fs.supply = 5000.0
	fs.explored.fill(1)
	var best := Vector2i(-1, -1)
	var bd := 1e9
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if Vector2(c).distance_to(h) > 12.0 and Vector2(c).distance_to(foe) < bd and game.can_place(f, Data.factions[f]["post"], c) == "":
				bd = Vector2(c).distance_to(foe)
				best = c
	game.place(f, Data.factions[f]["post"], best)
	return fs.posts()[-1]

func _kinds(a: Dictionary) -> Dictionary:
	var out := {"wall": 0, "hole": 0, "auto": 0, "gun": 0}
	for p in a["pieces"]:
		out[p["kind"]] += int(forts._held(p))
	return out

func _post(f: String) -> void:
	var other: String = Data.other(f)
	var log0: int = game.stats.get("barricade", 0)
	var b := _place_post(f)
	run(12)
	var i0: Dictionary = forts.info(b)
	check(f + " post: grows once it is finished", i0.get("step", -1) == 0 and i0["next"] == "Barricades" and i0["left"] > 30.0, str(i0))
	run(60)
	var a: Dictionary = forts.areas[b.eid]
	var k1 := _kinds(a)
	check(f + " post: first walls and a hole", k1["wall"] >= 2 and k1["auto"] == 0, str(k1))
	check(f + " post: the enemy sees none of it", a["pieces"].all(func(p: Dictionary) -> bool: return p["ent"] == null or not p["ent"].seen_by.get(other, false)))
	b.take_damage(10, null, {})
	var age: float = a["age"]
	run(5)
	check(f + " post: pauses under attack", forts.info(b)["why"] == "under attack" and is_equal_approx(a["age"], age), str(forts.info(b)))
	run(230)
	var k := _kinds(a)
	check(f + " post: last step", forts.info(b)["step"] == 4 and forts.info(b)["left"] < 0.0 and k["auto"] == 1 and k["gun"] == 1 and k["wall"] >= 5, "%s %s" % [k, forts.info(b)])
	_picture(b.cell, 7)
	if k["auto"] == 0:
		return
	var t: Node = a["pieces"].filter(func(p: Dictionary) -> bool: return p["kind"] == "auto")[0]["ent"]
	run(20)
	check(f + " post: all of it is better now", t.tier == 2 and t.max_hp > float(t.d["hp"]) * 1.4, "%d hp" % t.max_hp)
	check(f + " post: nothing in the log", int(game.stats.get("barricade", 0)) == log0)
	check(f + ": every way is open round the post", _cut(f).is_empty() and _cut(other).is_empty())
	t.hp *= 0.5
	var w: Node = a["pieces"].filter(func(p: Dictionary) -> bool: return p["kind"] == "wall" and p["ent"] != null)[0]["ent"]
	w.take_damage(9999, null, {})
	t.take_damage(9999, null, {})
	run(8)
	var low := _kinds(a)
	run(75)
	check(f + " post: lost pieces come back one at a time", low["wall"] == k["wall"] - 1 and low["auto"] == 0 and _kinds(a) == k, "%s -> %s" % [low, _kinds(a)])
	t = a["pieces"].filter(func(p: Dictionary) -> bool: return p["kind"] == "auto")[0]["ent"]
	var walls: Array = a["pieces"].filter(func(p: Dictionary) -> bool: return p["kind"] == "wall" and p["ent"] != null).map(func(p: Dictionary) -> Node: return p["ent"])
	var cell: Vector2i = b.cell
	b.take_damage(99999, null, {})
	run(3)
	check(f + " post: when it falls the turret is silent, the walls stay", t.alive and t.passive and walls.all(func(x: Node) -> bool: return x.alive) and not forts.areas.has(b.eid))
	game.fac(f).supply = 5000.0
	game.place(f, Data.factions[f]["post"], cell)
	run(30)
	var b2: Node = game.fac(f).posts()[-1]
	forts.face(b2, b2.gpos + (Vector2(map.hq_cells[f]) - b2.gpos))
	run(260)
	var k2 := _kinds(forts.areas[b2.eid])
	check(f + " post: a new one there takes the turret over and turns to the chosen side", b2.cell == cell and k2["auto"] == 1 and is_instance_valid(t) and t.alive and not t.passive, "%s %s, alive %s, %.1f away, %s" % [k2, forts.info(b2), t.alive, t.gpos.distance_to(b2.gpos), forts.areas[b2.eid]["pieces"].filter(func(p: Dictionary) -> bool: return p["kind"] != "wall")])
	_picture(b2.cell, 7)

## Two farms side by side outside the HQ ring: one outline round both, nothing walled in.
func _joined(f: String) -> void:
	var fs: RefCounted = game.fac(f)
	for k in forts.areas.keys():
		var old: Dictionary = forts.areas[k]
		if old["f"] == f and not old["b"].is_post:
			old["b"].take_damage(99999, null, {})
	run(1)
	fs.explored.fill(1)
	fs.supply = 5000.0
	var h := Vector2(map.hq_cells[f])
	var got: Array = []
	var all: Array = []
	for y in 64:
		for x in 64:
			if Vector2(x, y).distance_to(h) > 9.0 and game.can_place(f, fs.economy_id, Vector2i(x, y)) == "":
				all.append(Vector2i(x, y))
	for c in all:
		for o in all:
			if got.is_empty() and Vector2(o).distance_to(Vector2(c)) >= 5.0 and Vector2(o).distance_to(Vector2(c)) < 6.5:
				got = [c, o]
	if got.is_empty():
		check(f + " farms: room for two side by side", false, "%d places" % all.size())
		return
	for c in got:
		var err: String = game.place(f, fs.economy_id, c)
		if err != "":
			print("FORT second farm refused: ", err)
	run(240)
	var two: Array = forts.areas.values().filter(func(a: Dictionary) -> bool: return a["f"] == f and not a["b"].is_post)
	var bad := 0
	var cells := {}
	for a in two:
		for p in a["pieces"]:
			if p["kind"] == "wall" and forts._held(p):
				cells[p["cell"]] = true
				bad += int(got.any(func(o: Vector2i) -> bool: return Vector2(o).distance_to(Vector2(p["cell"])) < 2.9))
	check(f + " farms: both grown, one outline, nothing between them", two.size() == 2 and bad == 0 and two.all(func(a: Dictionary) -> bool: return a["step"] == 2) and cells.size() >= 2, "%s walls %d, between %d" % [two.map(func(a: Dictionary) -> Dictionary: return _kinds(a)), cells.size(), bad])
	check(f + " farms: still working, ways open", two.all(func(a: Dictionary) -> bool: return a["b"].active) and _cut(f).is_empty())
	check(f + " farms: within the upper limit", forts._count(f, "walls") <= 40 and forts._count(f, "guns") <= 10)
	_picture((got[0] + got[1]) / 2, 7)

func _clear_men() -> void:
	for u in game.fac("unbound").units.duplicate() + game.fac("concord").units.duplicate():
		u.take_damage(99999, null, {})
	run(0.5)

func _man(f: String) -> void:
	_clear_men()
	var other: String = Data.other(f)
	var uid := "ub_rifleman" if f == "unbound" else "cc_android"
	var h := Vector2(map.hq_cells[f])
	var dir: Vector2 = (Vector2(map.hq_cells[other]) - h).normalized()
	var guns: Array = game.guns.list.filter(func(g: Node) -> bool: return g.faction == f and g.gpos.distance_to(h) < 10.0)
	var gun: Node = guns[0]
	var sq: RefCounted = game.spawn_squad(uid, f, Vector2(map.nearest_passable("foot", map.cell_of(gun.gpos - gun.look * 3.0))))
	check(f + " gun: silent while nobody is there", gun.passive and gun.weapon == null)
	check(f + " gun: the squad may take it", sq.why_no_gun(gun) == "" and sq.order_gun(gun) == "", sq.why_no_gun(gun))
	run(8)
	var man: Variant = gun.gunner
	check(f + " gun: one man takes it", gun.manned and man != null and man.weapon.has("mount") and sq.gun == gun and sq.alive().filter(func(u: Node) -> bool: return u.manning != null).size() == 1, str(gun.manned))
	if not gun.manned:
		return
	var own: Dictionary = man.d["weapon"]
	var k: float = (man.weapon["damage"] * man.weapon["accuracy"] / man.weapon["cooldown"]) / (own["damage"] * own["accuracy"] / own["cooldown"])
	check(f + " gun: much stronger than his own weapon", k > 1.7 and man.weapon["range"] > own["range"], "%.1f times" % k)
	for u in sq.alive():
		u.max_hp = 5000.0
		u.hp = 5000.0
	# in front it hits, behind it does not
	var foe_id := "cc_android" if f == "unbound" else "ub_rifleman"
	var foe: Node = game.spawn_unit(foe_id, other, Vector2(map.nearest_passable("foot", map.cell_of(gun.gpos + gun.look * 6.0))))
	foe.weapon = null
	foe.max_hp = 3000.0
	foe.hp = 3000.0
	run(1)
	check(f + " gun: turns to the front only", man.has_shot(foe) or not map.los(man.cell, foe.cell, maxi(man.ground_level(), foe.ground_level())))
	foe.gpos = gun.gpos - gun.look * 5.0
	foe.sync_pos()
	check(f + " gun: not behind", not man.has_shot(foe))
	foe.take_damage(99999, null, {})
	man.take_damage(99999, null, {})
	run(10)
	var next: Variant = gun.gunner
	check(f + " gun: the next man takes over", gun.manned and is_instance_valid(next) and next.alive and next.weapon.has("mount"))
	sq.order_move(gun.gpos - gun.look * 5.0)
	run(4)
	check(f + " gun: a move order leaves it", gun.gunner == null and sq.gun == null and not next.weapon.has("mount") and not next.immobile and next.gpos.distance_to(gun.gpos) > 2.0)
	# the enemy takes it
	_clear_men()
	var es: RefCounted = game.spawn_squad(foe_id, other, Vector2(map.nearest_passable("foot", map.cell_of(gun.gpos - gun.look * 2.0))))
	for u in es.alive():
		u.max_hp = 5000.0
		u.hp = 5000.0
	es.order_gun(gun)
	run(8)
	check(f + " gun: an empty one can be taken by the enemy", gun.manned and gun.faction == other and game.fac(other).buildings.has(gun))
	var last: Variant = gun.gunner
	gun.take_damage(99999, null, {})
	run(1)
	check(f + " gun: shot down, the man lives with his own weapon", is_instance_valid(last) and last.alive and not last.weapon.has("mount") and not last.immobile and es.gun == null)
	_clear_men()

## Not a rule, a measure: what comes through the starting defences.
func _raids() -> void:
	for f in ["unbound", "concord"]:
		var other: String = Data.other(f)
		var uid := "ub_rifleman" if other == "unbound" else "cc_android"
		for n in [1, 3]:
			for u in game.fac("unbound").units.duplicate() + game.fac("concord").units.duplicate():
				u.take_damage(99999, null, {})
			var hq: Node = game.fac(f).hq
			hq.hp = hq.max_hp
			var foe := Vector2(map.hq_cells[other])
			var from: Vector2 = hq.gpos + (foe - hq.gpos).normalized() * 17.0
			var sqs: Array = []
			for i in n:
				var sq: RefCounted = game.spawn_squad(uid, other, Vector2(map.nearest_passable("foot", map.cell_of(from + Vector2(i, i)))))
				sq.order_attack(hq)
				sqs.append(sq)
			var before: int = game.fac(f).buildings.size()
			run(90)
			var left := 0
			for sq in sqs:
				left += sq.size()
			print("FORT raid of %d on the %s HQ: %d men left, HQ %d of %d, pieces lost %d" % [n, f, left, int(hq.hp), int(hq.max_hp), before - game.fac(f).buildings.size()])
			if n == 1:
				check(f + ": one squad does not take the HQ", hq.hp > hq.max_hp * 0.8 and left <= 1)
