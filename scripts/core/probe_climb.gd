extends Node
## People on foot over barricades (tools/godot.sh -- --probe=climb): straight over a long line, round a short piece, side by side, vehicles
## go round or stay out, nobody ends on top, nobody gets stuck, nobody crosses by his own decision.

const Climb = preload("res://scripts/units/climb.gd")
var game: Node
var map: Node3D
var fails := 0
var o := Vector2i.ZERO
var walls: Array = []

func run(sec: float, each: Callable = Callable()) -> void:
	for i in int(sec / 0.05):
		game.sim_step(0.05)
		if each.is_valid():
			each.call()

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	map = game.map
	for f in ["unbound", "concord"]:
		game.fac(f).supply = 5000.0
		game.fac(f).explored.fill(1)
		game.fac(f).hq.weapon = null
		for u in game.fac(f).units.duplicate():
			u.take_damage(99999, null, {})
	_site()
	_shapes()
	_both_sides()
	_everyone()
	_vehicles()
	_own_will()
	_stop()
	_seal()
	_cost()
	print("==== PROBE CLIMB %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

## Open grass, 17 x 13 cells, for all classes.
func _site() -> void:
	var bs := 1e9
	for y in range(10, map.SIZE - 10):
		for x in range(10, map.SIZE - 10):
			var s := 0.0
			for dy in range(-6, 7):
				for dx in range(-8, 9):
					var c := Vector2i(x + dx, y + dy)
					if not map.passable("foot", c) or not map.passable("wheeled", c):
						s += 1.0
					elif map.feature[map.idx(c)] != 0:
						s += 0.2
			if s < bs:
				bs = s
				o = Vector2i(x, y)
	print("site %s, %.1f" % [o, bs])

func _wall(cells: Array, f: String = "unbound") -> void:
	_clear()
	for c: Vector2i in cells:
		if map.passable("foot", o + c):
			walls.append(game.spawn_building(game.works.barricade_of(f), f, o + c, true))
	map.relink_all()

func _clear() -> void:
	for f in ["unbound", "concord"]:
		for u in game.fac(f).units.duplicate():
			u.take_damage(99999, null, {})
	for b in walls:
		if is_instance_valid(b) and b.alive:
			b.take_damage(99999, null, {})
	walls.clear()
	run(0.5)

func _row(a: int, b: int, step: Vector2i = Vector2i(0, 1)) -> Array:
	return range(a, b + 1).map(func(i: int) -> Vector2i: return step * i)

## Sends a squad and reports {over: climbed, on: ended in a barricade's cell, far: not at the goal, most: at the same time, time}.
func _send(sq: RefCounted, to: Vector2, sec: float = 20.0) -> Dictionary:
	var out := {"over": {}, "on": 0, "far": 0, "most": 0, "gap": 9.0, "time": 0.0, "top_shots": 0}
	sq.order_move(to)
	var t := [0.0]
	run(sec, func() -> void:
		t[0] += 0.05
		var up: Array = sq.alive().filter(func(u: Node) -> bool: return Climb.on_top(u))
		out["most"] = maxi(out["most"], up.size())
		for u in up:
			out["over"][u] = true
			for v in up:
				if u != v:
					out["gap"] = minf(out["gap"], u.gpos.distance_to(v.gpos))
		if out["time"] == 0.0 and sq.alive().all(func(u: Node) -> bool: return u.state_name == "idle") and t[0] > 1.0:
			out["time"] = t[0])
	for u in sq.alive():
		if map.blocked.has(u.cell) or not u.climbing.is_empty():
			out["on"] += 1
		if u.gpos.distance_to(to) > sq.area() + 0.6:
			out["far"] += 1
	return out

func _say(r: Dictionary) -> String:
	return "%d climbed, %d at once, closest %.2f cells, %d on top, %d not there, %.1f s" % [r["over"].size(), r["most"], r["gap"], r["on"], r["far"], r["time"]]

func _shapes() -> void:
	for f in ["unbound", "concord"]:
		var uid := "ub_rifleman" if f == "unbound" else "cc_android"
		for own in [true, false]:
			_wall(_row(-6, 6), f if own else Data.other(f))
			var sq: RefCounted = game.spawn_squad(uid, f, Vector2(o) + Vector2(-5, 0))
			var r := _send(sq, Vector2(o) + Vector2(5, 0))
			check("%s go straight over a long line, %s" % [uid, "own" if own else "enemy"], r["over"].size() == sq.size() and r["on"] == 0 and r["far"] == 0 and r["most"] >= 2, _say(r))
	var shapes := {
		"diagonal": _row(-5, 5, Vector2i(1, 1)),
		"corner": _row(0, 5, Vector2i(1, 0)) + _row(1, 5) + _row(1, 5, Vector2i(-1, 0)),
		"zigzag": range(-6, 7).map(func(i: int) -> Vector2i: return Vector2i(posmod(i, 2), i)),
		"double": _row(-6, 6) + _row(-6, 6).map(func(c: Vector2i) -> Vector2i: return c + Vector2i(1, 0)),
		"ring": range(-3, 4).map(func(i: int) -> Vector2i: return Vector2i(i, -3)) + range(-3, 4).map(func(i: int) -> Vector2i: return Vector2i(i, 3)) + range(-2, 3).map(func(i: int) -> Vector2i: return Vector2i(-3, i)) + range(-2, 3).map(func(i: int) -> Vector2i: return Vector2i(3, i)),
	}
	for n in shapes:
		_wall(shapes[n])
		var from := Vector2(-4, 4) if n == "diagonal" else (Vector2(0, -4) if n == "corner" else Vector2(-5, 0))
		var to := Vector2(4, -4) if n == "diagonal" else (Vector2(2.5, 3) if n == "corner" else (Vector2.ZERO if n == "ring" else Vector2(5, 0)))
		var sq2: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(o) + from)
		var r2 := _send(sq2, Vector2(o) + to)
		check("over a line: %s" % n, r2["over"].size() >= sq2.size() - 1 and r2["on"] == 0 and r2["far"] == 0, _say(r2))
		var r3 := _send(sq2, Vector2(o) + from)
		check("and back: %s" % n, r3["over"].size() >= sq2.size() - 1 and r3["on"] == 0 and r3["far"] == 0, _say(r3))
	_wall([Vector2i.ZERO])
	var one: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(o) + Vector2(-4, 0))
	one.order_move(Vector2(o) + Vector2(4, 0))
	var up := [false]
	run(12, func() -> void: up[0] = up[0] or not one.climbing.is_empty())
	check("round a single piece", not up[0] and one.gpos.distance_to(Vector2(o) + Vector2(4, 0)) < 0.5)

## Two squads through each other at the same line.
func _both_sides() -> void:
	_wall(_row(-3, 3))
	var a: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(o) + Vector2(-4, 0))
	var b: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(o) + Vector2(4, 0))
	b.order_move(Vector2(o) + Vector2(-4, 0))
	var r := _send(a, Vector2(o) + Vector2(4, 0))
	var bad: int = b.alive().filter(func(u: Node) -> bool: return map.blocked.has(u.cell) or u.gpos.x > o.x).size()
	check("two squads cross each other", r["on"] == 0 and r["far"] == 0 and bad == 0, _say(r) + ", %d of the others not over" % bad)

func _everyone() -> void:
	for id in ["ub_shaman", "ub_hexer", "ub_mortar", "ub_worker", "cc_worker", "cc_commander"]:
		var f := "unbound" if id.begins_with("ub") else "concord"
		_wall(_row(-6, 6), Data.other(f))
		var u: Node = game.spawn_unit(id, f, Vector2(o) + Vector2(-3, 0))
		u.order_move(Vector2(o) + Vector2(3, 0))
		var up := [0.0]
		run(20, func() -> void: up[0] += 0.05 if Climb.on_top(u) else 0.0)
		check("%s climbs over" % id, u.gpos.distance_to(Vector2(o) + Vector2(3, 0)) < 0.6 and up[0] > 0.8, "%.2f s on the wall" % up[0])

func _vehicles() -> void:
	for id in ["ub_technical", "cc_sentinel"]:
		var f := "unbound" if id.begins_with("ub") else "concord"
		_wall(_row(-4, 4), f)
		var u: Node = game.spawn_unit(id, f, Vector2(o) + Vector2(-3, 0))
		u.order_move(Vector2(o) + Vector2(3, 0))
		var wide := [0.0]
		var on := [0]
		run(40, func() -> void:
			wide[0] = maxf(wide[0], absf(u.gpos.y - o.y))
			on[0] += 1 if map.blocked.has(u.cell) else 0)
		check("%s goes round" % id, wide[0] > 4.0 and on[0] == 0 and u.gpos.distance_to(Vector2(o) + Vector2(3, 0)) < 1.0, "%.1f cells to the side" % wide[0])

## Nobody crosses for a target or a place of his own choice; an attack order leads over.
func _own_will() -> void:
	_wall(_row(-5, 5))
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(o) + Vector2(-2, 0))
	sq.order_move(Vector2(o) + Vector2(-1, 0), true)
	run(5)
	var foe: Node = game.spawn_unit("cc_android", "concord", Vector2(o) + Vector2(6, 0))
	foe.weapon = null
	foe.max_hp = 90000.0
	foe.hp = 90000.0
	var n := [0]
	run(15, func() -> void: n[0] += sq.alive().filter(func(u: Node) -> bool: return u.gpos.x > o.x).size())
	check("nobody goes over by himself", n[0] == 0)
	foe.gpos = Vector2(o) + Vector2(8.5, 0)
	foe.sync_pos()
	var eyes: Node = game.spawn_unit("ub_worker", "unbound", Vector2(o) + Vector2(7.5, 4))      # somebody has to see him
	eyes.max_hp = 9000.0
	eyes.hp = 9000.0
	run(1)
	sq.order_attack(foe)
	run(15)
	var over: int = sq.alive().filter(func(u: Node) -> bool: return u.gpos.x > o.x).size()
	check("an attack order leads over the line", over >= 4, "%d over, enemy at %.1f" % [over, foe.gpos.x - o.x])

## Orders in the middle of a climb: he finishes it and stands on open ground.
func _stop() -> void:
	_wall(_row(-5, 5))
	var on := 0
	var top_cover := true
	for k in 6:
		var u: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(o) + Vector2(-2, k - 3))
		u.order_move(Vector2(o) + Vector2(2, k - 3))
		for i in 200:
			run(0.05)
			if Climb.on_top(u):
				break
		run(0.1 * k)
		if Climb.on_top(u):
			top_cover = top_cover and load("res://scripts/units/cover.gd").hit_mult(map, u.gpos + Vector2(5, 0), u) == 1.0
		match k % 3:
			0: u.order_stop()
			1: u.order_move(Vector2(o) + Vector2(-3, 0))
			2: u.order_dig()
		run(8)
		on += int(map.blocked.has(u.cell) or not u.climbing.is_empty() or map.blocked.has(map.cell_of(u.anchor)))
	check("orders on top: nobody stays there", on == 0, "%d" % on)
	check("no cover on top", top_cover)
	var w: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(o) + Vector2(-2, 0))
	w.order_move(Vector2(o) + Vector2(2, 0))
	while not Climb.on_top(w):
		run(0.05)
	for b in walls:
		b.take_damage(99999, null, {})
	w.max_hp = 9000.0
	run(5)
	check("the wall falls under him: he goes on", not w.alive or w.gpos.distance_to(Vector2(o) + Vector2(2, 0)) < 0.5)

## Walling in the own HQ is refused for the vehicles' sake only.
func _seal() -> void:
	_clear()
	for f in ["unbound", "concord"]:
		var hq: Vector2i = game.fac(f).hq.cell
		var why := ""
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				if maxi(absi(dx), absi(dy)) == 4:
					var e: String = game.place(f, game.works.barricade_of(f), hq + Vector2i(dx, dy))
					if e.contains("wall off"):
						why = e
		var cls := "wheeled" if f == "unbound" else "tracked"
		var ways: int = map.crossings.filter(func(c: Vector2i) -> bool:
			var p: Array = map.find_path(cls, map.nearest_passable(cls, hq + Vector2i(2, 2)), map.nearest_passable(cls, c))
			return not p.is_empty() and p[-1].distance_to(Vector2(c)) < 2.0).size()
		check("%s: the last gap for vehicles is refused" % f, why != "" and ways > 0, "%s, %d crossings reached" % [why, ways])

func _cost() -> void:
	_wall(_row(-6, 6))
	var u: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(o) + Vector2(-4, 0))
	var t0 := Time.get_ticks_usec()
	for i in 200:
		u.set_path(Vector2(o) + Vector2(4, 0))
	var a := (Time.get_ticks_usec() - t0) / 200.0
	t0 = Time.get_ticks_usec()
	for i in 200:
		u.set_path(Vector2(o) + Vector2(-8, 0))
	check("planning a way over is cheap", a < 1500.0, "%.0f us, without a line on the way %.0f us" % [a, (Time.get_ticks_usec() - t0) / 200.0])
