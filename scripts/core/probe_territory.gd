extends Node
## Territory checks (tools/godot.sh -- --probe=territory): ownership, building rules, conversion, contest, workers.

var game: Node
var fails := 0
var land: RefCounted
var map: Node3D

func run(sec: float) -> void:
	for i in int(sec / 0.05):
		game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	map = game.map
	land = game.get("territory")
	if land == null or not Data.units.has("ub_worker"):
		check("territory and the workers are wired in", false)
		_end()
		return
	for f in ["unbound", "concord"]:
		game.fac(f).supply = 5000.0
		game.fac(f).explored.fill(1)
		game.fac(f).hq.weapon = null
		for u in game.fac(f).units.duplicate():
			u.take_damage(99999, null, {})
	_start()
	_building()
	_converting()
	_crew()
	_contest()
	_guard()
	_stays()
	_paths()
	_goes_on()
	_end()

func _end() -> void:
	print("==== PROBE TERRITORY %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

func _start() -> void:
	var a: float = land.share("unbound")
	var b: float = land.share("concord")
	check("the land is split about evenly", a > 0.4 and b > 0.4 and a + b > 0.95, "unbound %.2f concord %.2f" % [a, b])
	check("each HQ stands on its own land", land.owner_at(map.hq_cells["unbound"]) == "unbound" and land.owner_at(map.hq_cells["concord"]) == "concord")
	var wet := 0
	for y in 64:
		for x in 64:
			if ["water", "mountain"].has(map.terr(Vector2i(x, y))) and land.owner_at(Vector2i(x, y)) != "":
				wet += 1
	check("water and mountain are neutral", wet == 0, str(wet))

## Foreign dry cells within reach of own land, nearest to the HQ first, away from enemy bases.
func _front(f: String, wide: bool = false) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1e9
	for y in range(6, 58):
		for x in range(6, 58):
			var c := Vector2i(x, y)
			var dd := Vector2(c).distance_to(Vector2(map.hq_cells[f]))
			if dd >= bd or not map.buildable(c) or map.feature[map.idx(c)] != 0 or land.can_convert(f, c) != "":
				continue
			if wide and land.convert_cells_preview(f, c).size() < 40:
				continue
			bd = dd
			best = c
	return best

func _building() -> void:
	var c := _front("unbound")
	check("found a front line", c.x >= 0, str(c))
	check("base building refused on enemy land", land.can_build_base("unbound", land.footprint("ub_post", c)) != "" and game.can_place("unbound", "ub_post", c) != "")
	check("the refusal names the land, not something else", game.can_place("unbound", "ub_post", c).contains("land"), game.can_place("unbound", "ub_post", c))
	game.fac("unbound").vis.fill(1)
	check("barricade allowed on enemy land", game.can_place("unbound", "ub_barricade", c) == "", game.can_place("unbound", "ub_barricade", c))
	var foe: Node = game.spawn_building("cc_barricade", "concord", c, true)
	var spots := [0, 0]
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var ring := maxi(absi(dx), absi(dy))
			if ring > 0 and (land.can_build_field("unbound", c + Vector2i(dx, dy)) != "") != (ring == 1):
				spots[ring - 1] += 1
	check("field structures refused only right next to an enemy structure", spots == [0, 0], str(spots))
	check("own structures do not matter", land.can_build_field("concord", c + Vector2i(1, 0)) == "")
	var digger: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(c + Vector2i(1, 0)))
	digger.weapon = null
	var free: bool = map._ground_ok(digger.cell)
	check("foxhole refused right next to an enemy structure", free and not digger.order_dig(), "" if free else "bad ground for the test")
	foe.take_damage(99999, null, {})
	check("foxhole allowed on enemy land otherwise", digger.order_dig())
	digger.take_damage(99999, null, {})

func _worker(f: String, at: Vector2i) -> Node:
	return game.spawn_squad("ub_worker" if f == "unbound" else "cc_worker", f, Vector2(map.nearest_passable("foot", at))).alive()[0]

func _converting() -> void:
	var c := _front("unbound", true)
	var u := _worker("unbound", c + Vector2i(-1, 1))
	check("a worker is bought alone and has no weapon", u.squad.max_size == 1 and u.weapon == null)
	var far := Vector2i(50, 16)
	check("far land refused", land.order_convert(u, far) != "", land.can_convert("unbound", far))
	check("own land refused", land.can_convert("unbound", map.hq_cells["unbound"]) != "")
	var v0: int = land.version
	var s0: float = land.share("unbound")
	var got: Array = []
	var cb := func(cells: Array, _f: String) -> void: got.append_array(cells)
	land.converted.connect(cb)
	var e: String = land.order_convert(u, c)
	check("order accepted", e == "", e)
	run(8)
	var p: Dictionary = land.progress(u)
	check("it works and reports progress", not p.is_empty() and p["state"] == "work" and p["done"] >= 2 and p["total"] >= 40, str(p))
	check("cells turn one at a time, about 1.5 s each", got.size() >= 2 and got.size() <= 6, str(got.size()))
	run(45)
	check("share, version and signal follow", land.version > v0 and land.share("unbound") > s0 and got.size() >= 25, "%d cells" % got.size())
	check("base building allowed on the converted cell", land.owner_at(c) == "unbound" and land.can_build_base("unbound", [c]) == "")
	var foe: Node = game.spawn_unit("cc_android", "concord", u.gpos + Vector2(3, 0))
	foe.weapon = null
	run(1)
	u.order_attack(foe)
	u.squad.order_attack(foe)
	run(1)
	check("a worker never attacks", u.state_name != "attack" and u.target == null and is_equal_approx(foe.hp, foe.max_hp), u.state_name)
	foe.take_damage(99999, null, {})
	u.order_move(u.gpos + Vector2(-2, 2))
	check("another order ends the work", land.progress(u).is_empty())
	u.take_damage(99999, null, {})
	run(2)
	var kept := 0
	for q in got:
		if land.owner_at(q) == "unbound":
			kept += 1
	check("converted cells stay when the worker dies", (not is_instance_valid(u) or not u.alive) and kept == got.size() and kept > 0, "%d of %d" % [kept, got.size()])
	if "biome" in map:
		var same := 0
		for q in got:
			if map.biome[map.idx(q)] == 1:
				same += 1
		check("the map's biome follows", same == got.size(), "%d of %d" % [same, got.size()])
	land.converted.disconnect(cb)

func _crew() -> void:
	var c := _front("concord", true)
	var n := [0]
	var cb := func(cells: Array, _f: String) -> void: n[0] += cells.size()
	land.converted.connect(cb)
	var ws: Array = []
	for i in 3:
		var w := _worker("concord", c + Vector2i(i - 1, -1))
		ws.append(w)
		land.order_convert(w, c)
	run(20)
	var rate: float = n[0] / 20.0 * float(land.rules["cell_time"])
	check("three workers are faster than one, slower than three", rate > 1.3 and rate < 2.6, "%.2f times one worker" % rate)
	land.converted.disconnect(cb)
	for w in ws:
		w.take_damage(99999, null, {})

func _contest() -> void:
	var c := _front("unbound", true)
	var u := _worker("unbound", c)
	land.order_convert(u, c)
	run(4)
	var foe: Node = game.spawn_unit("cc_android", "concord", u.gpos + Vector2(1, 0))
	foe.weapon = foe.weapon.duplicate()
	foe.weapon["damage"] = 0
	foe.weapon["accuracy"] = 0.0
	run(1)
	var turned := 0
	for i in 20:
		var near := {}
		for q in land.convert_cells_preview("unbound", c):
			if Vector2(q).distance_to(foe.gpos) <= float(land.rules["contest_range"]) - 0.6:
				near[q] = true
		run(0.5)
		for q in near:
			if land.owner_at(q) == "unbound" and Vector2(q).distance_to(foe.gpos) <= float(land.rules["contest_range"]):
				turned += 1
	check("cells next to an enemy soldier do not turn", turned == 0 and land.contested("unbound", foe.cell), str(turned))
	check("work resumes when he is gone", _after(foe, u, c))
	u.take_damage(99999, null, {})

func _after(foe: Node, u: Node, c: Vector2i) -> bool:
	foe.take_damage(99999, null, {})
	if not is_instance_valid(u) or not u.alive:
		print("      the worker died")
		return false
	var s0: float = land.share("unbound")
	if land.progress(u).is_empty():
		land.order_convert(u, c)
	run(8)
	return land.share("unbound") > s0

func _guard() -> void:
	var c := _front("unbound", true)
	# an enemy post a little behind the front
	var pc := Vector2i(-1, -1)
	for r in range(2, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var q := c + Vector2i(dx, dy)
				if pc.x < 0 and map.buildable(q) and land.owner_at(q) == "concord" and Vector2(q).distance_to(Vector2(c)) >= 3.5:
					pc = q
	var post: Node = game.spawn_building("cc_post", "concord", pc, true)
	post.seen_by["unbound"] = true
	check("land next to an enemy post is refused", land.can_convert("unbound", pc + Vector2i(1, 0)) != "" and land.guarded("unbound", pc))
	var u := _worker("unbound", c)
	var held0 := _held(pc)
	var s0: float = land.share("unbound")
	var e: String = land.order_convert(u, c)
	run(150)
	check("cells held by an enemy post do not turn, others do", e == "" and _held(pc) == held0 and held0 > 10 and land.share("unbound") > s0, "%s held %d of %d" % [e, _held(pc), held0])
	post.take_damage(99999, null, {})
	run(12)
	check("they turn once the post is destroyed", land.owner_at(pc) == "unbound" or land.can_convert("unbound", pc) == "")
	u.take_damage(99999, null, {})

## Concord cells within the guard distance of a post.
func _held(pc: Vector2i) -> int:
	var n := 0
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			if Vector2(dx, dy).length() <= 3.0 and land.owner_at(pc + Vector2i(dx, dy)) == "concord":
				n += 1
	return n

## Enemies near and shooting at him: a worker neither moves nor stops working, with or without a computer opponent leading him.
func _stays() -> void:
	for f in ["unbound", "concord"]:
		for led in [false, true]:
			var c := _front(f, true)
			var u := _worker(f, c)
			u.max_hp = 9000.0
			u.hp = 9000.0
			var ai: Node = null
			if led:
				ai = load("res://scripts/ai/opponent.gd").new()
				ai.setup(game, f)
				game.add_child(ai)
			land.order_convert(u, c)
			var t := 0.0
			while u.worker.state != "work" and t < 40.0:
				run(0.25)
				t += 0.25
			var at: Vector2 = u.gpos
			var foe: RefCounted = game.spawn_squad("cc_android" if f == "unbound" else "ub_rifleman", Data.other(f), at + (Vector2(map.hq_cells[f]) - at).normalized() * 4.0)
			var was: int = u.worker.done
			var far := 0.0
			for i in 12:
				if led:
					if ai.land_ai == null:
						ai.land_ai = load("res://scripts/ai/territory_ai.gd").new(ai)
					ai.land_ai._run(u)
				run(1.0)
				far = maxf(far, u.gpos.distance_to(at))
			check("%s worker%s under fire stays and works" % [f, " of the AI" if led else ""], u.hp < 9000.0 and far < 0.4 and u.worker.done > was, "%d damage, moved %.2f, %d cells turned" % [9000 - int(u.hp), far, u.worker.done - was])
			for m in foe.alive():
				m.die("test")
			u.die("test")
			if ai != null:
				ai.free()

## One order, then area after area by himself (DESIGN 25).
func _goes_on() -> void:
	for f in ["unbound", "concord"]:
		for u in game.fac(f).units.duplicate():
			u.take_damage(99999, null, {})
	var c := _front("unbound", true)
	var u := _worker("unbound", c + Vector2i(-1, 1))
	var v := _worker("unbound", c + Vector2i(-2, 1))
	check("a new worker waits for his first order", land.closest_work(u.worker, []).x >= 0 and not u.worker.auto)
	land.order_convert(u, c)
	land.order_convert(v, c)
	var goals := {u: {}, v: {}}
	var both := 0
	for i in 400:
		run(1)
		for w in [u, v]:
			if w.worker.active() and w.worker.goal != c:
				goals[w][w.worker.goal] = true
		if goals[u].size() > 0 and goals[v].size() > 0 and u.worker.active() and v.worker.active():
			both += int(Vector2(u.worker.goal).distance_to(Vector2(v.worker.goal)) > 5.0)
			if both > 5:
				break
	check("after the first area each goes on by himself", goals[u].size() > 0 and goals[v].size() > 0, "%s %s" % [goals[u].keys(), goals[v].keys()])
	check("two workers take different areas", both > 5, str(both))
	u.order_move(u.gpos + Vector2(-1, 1))
	v.order_stop()
	run(15)
	check("a move order or stop ends it", land.progress(u).is_empty() and land.progress(v).is_empty() and not u.worker.auto and not v.worker.auto)

func _paths() -> void:
	var a: Vector2i = map.nearest_passable("foot", map.hq_cells["unbound"] + Vector2i(3, -3))
	var b: Vector2i = map.nearest_passable("foot", map.hq_cells["concord"] + Vector2i(-3, 3))
	var foot0: Array = map.find_path("foot", a, b)
	var open := {}
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if map.passable("foot", c):
				open[c] = true
	# turn a broad band across the middle, both ways
	var band: Array = []
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if absi(x - y) < 24 and land.is_land(c):
				band.append(c)
	for f in ["unbound", "concord", "unbound"]:
		land.set_owner(band, f)
	var shut := 0
	for c in open:
		if not map.passable("foot", c):
			shut += 1
	var ok_ := true
	for cls in ["foot", "wheeled", "tracked"]:
		var way: Array = map.find_path(cls, a, b)
		ok_ = ok_ and not way.is_empty() and way[-1].distance_to(Vector2(b)) < 1.5
	check("conversion closes no path", ok_ and not foot0.is_empty(), "%d cells turned, %d single cells now blocked" % [band.size(), shut])
	var good := 0
	for c in band:
		if land.owner_at(c) == "unbound" or land.guarded("unbound", c):
			good += 1
	check("a broad band can change hands", good == band.size(), "%d of %d" % [good, band.size()])
