extends Node
## Formation, cover on order, answering longer range (tools/godot.sh -- --probe=formation), DESIGN 18, 19 and the reserved place of 24.

const March = preload("res://scripts/units/march.gd")
const Cover = preload("res://scripts/units/cover.gd")
var game: Node
var fails := 0
var g := Vector2.ZERO           # middle of open ground
var o := Vector2i.ZERO

func run(sec: float) -> void:
	for i in int(round(sec / 0.05)):
		if not game.over:
			game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _clean() -> void:
	for f in ["unbound", "concord"]:
		for u in game.fac(f).units.duplicate():
			u.alive = true
			u.die("test")
	run(0.3)

func _tough(sq: RefCounted) -> void:
	for u in sq.alive():
		u.max_hp = 9000.0
		u.hp = 9000.0

## Mean distance of the men from the places of an ideal block around their middle, facing `look`.
func _off(sq: RefCounted, look: Vector2) -> float:
	var ms: Array = sq.alive()
	var offs := March.share(sq, ms, look)
	var mid := Vector2.ZERO
	for o2 in offs:
		mid += o2 / offs.size()
	var s := 0.0
	for i in ms.size():
		s += ms[i].gpos.distance_to(March.at(sq.centre(), look, offs[i] - mid)) / ms.size()
	return s

func _open(half: int) -> bool:
	var map: Node3D = game.map
	for y in range(half + 1, 63 - half):
		for x in range(half + 1, 63 - half):
			var fine := true
			for dy in range(-3, 4):
				for dx in range(-half, half + 1):
					var c := Vector2i(x + dx, y + dy)
					if fine and (not map.passable("foot", c) or ["water", "ford", "bridge"].has(map.terr(c))):
						fine = false
			if fine and Vector2(x, y).distance_to(Vector2(map.hq_cells["unbound"])) > 11.0 and Vector2(x, y).distance_to(Vector2(map.hq_cells["concord"])) > 11.0:
				o = Vector2i(x, y)
				g = Vector2(o)
				for dy in range(-6, 7):
					for dx in range(-half - 2, half + 3):
						var n := o + Vector2i(dx, dy)
						if map.in_bounds(n):
							if map.feature[map.idx(n)] != 0:
								map.set_feature(n, 0)
							map._cover.erase(n)
							map.obstacles.erase(n)
				return true
	return false

func _ready() -> void:
	await get_tree().process_frame
	for f in ["unbound", "concord"]:
		game.fac(f).explored.fill(1)
		game.fac(f).hq.weapon = null
	for b in game.strongholds:
		b.weapon = null
	_clean()
	_clicks()
	check("found open ground", _open(7), str(o))
	if o == Vector2i.ZERO:
		get_tree().quit()
		return
	for uid in ["ub_rifleman", "cc_android", "ub_mortar"]:
		_walk(uid)
	_bridge()
	_cover()
	_wall()
	_answer()
	print("==== PROBE FORMATION %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

## Only structures are targets of the cover order: of random clicks on the ground hardly one may be taken for it.
func _clicks() -> void:
	var map: Node3D = game.map
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for f in ["unbound", "concord"]:
		var sq: RefCounted = game.spawn_squad("ub_rifleman" if f == "unbound" else "cc_android", f, Vector2(map.hq_cells[f]) + Vector2(0, 4))
		var n := 0
		var hit := 0
		while n < 3500:
			var p := Vector2(rng.randf_range(1, map.SIZE - 2), rng.randf_range(1, map.SIZE - 2))
			if map.passable("foot", map.cell_of(p)):
				n += 1
				hit += 1 if sq.cover_at(p) else 0
		check("%s: random clicks on the ground are moves" % f, hit < n * 0.03, "%.1f %% count as cover" % (100.0 * hit / n))
		var ruins: Array = map.props.filter(func(o2: Dictionary) -> bool: return o2["kind"] == "ruin")
		var walls: Array = map.props.filter(func(o2: Dictionary) -> bool: return o2["kind"] == "rock" and sq.is_structure(o2))
		var loose: Array = map.props.filter(func(o2: Dictionary) -> bool: return o2["kind"] == "rock" and not sq.is_structure(o2))
		check("%s: ruins and field walls are targets" % f, not ruins.is_empty() and not walls.is_empty() and (ruins + walls).all(func(o2: Dictionary) -> bool: return sq.cover_at(o2["pos"])), "%d ruins, %d stones in walls, %d loose" % [ruins.size(), walls.size(), loose.size()])
	_clean()

func _walk(uid: String) -> void:
	var sq: RefCounted = game.spawn_squad(uid, str(Data.units[uid]["faction"]), g + Vector2(-6, 0))
	run(0.2)
	game.map.set_feature(o + Vector2i(1, 2), game.map.F_FOXHOLE)
	game.map.set_feature(o + Vector2i(6, 1), game.map.F_FOXHOLE)
	sq.order_move(g + Vector2(5, 0))
	var worst := 0.0
	while sq.centre().x < g.x + 2.5 and game.time < 1e5:
		run(0.25)
		if sq.centre().x > g.x - 2.0:
			worst = maxf(worst, _off(sq, Vector2(1, 0)))
		if sq.alive().all(func(u: Node) -> bool: return u.state_name == "idle"):
			break
	run(8)
	var at_end := _off(sq, Vector2(1, 0))
	check("%s walks in formation" % uid, worst < 0.35, "worst mean distance from the ideal places %.2f" % worst)
	check("%s stands in formation, facing the way it came, holes nearby stay empty" % uid, at_end < 0.15 and sq.alive().all(func(u: Node) -> bool: return u.facing.x > 0.9) and not sq.in_cover, "%.2f" % at_end)
	if sq.size() > 3:
		var dead: Array = sq.alive().slice(0, 2)
		for u in dead:
			u.take_damage(99999, null, {})
		run(8)
		check("%s closes up after losses" % uid, _off(sq, sq.look) < 0.15, "%.2f" % _off(sq, sq.look))
	game.map.set_feature(o + Vector2i(1, 2), 0)
	game.map.set_feature(o + Vector2i(6, 1), 0)
	_clean()

func _bridge() -> void:
	var map: Node3D = game.map
	var br := Vector2.ZERO
	var n := 0
	for c in map.road_cells:
		if map.terr(c) == "bridge":
			br += Vector2(c)
			n += 1
	br /= maxf(1.0, n)
	var a := Vector2(map.hq_cells["unbound"])
	var b := Vector2(map.hq_cells["concord"])
	var d := (b - a).normalized()
	var from := Vector2(map.nearest_passable("foot", map.cell_of(br - d * 8.0)))
	var to := Vector2(map.nearest_passable("foot", map.cell_of(br + d * 8.0)))
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", from)
	run(1)
	var t0: float = game.time
	sq.order_move(to)
	while game.time < t0 + 60.0 and not sq.alive().all(func(u: Node) -> bool: return u.state_name == "idle"):
		run(0.25)
	var took: float = game.time - t0
	run(6)
	check("over the bridge, everybody arrives and stands in formation", sq.centre().distance_to(to) < 1.5 and _off(sq, sq.look) < 0.5, "%.0f s, off %.2f, %.1f from the goal" % [took, _off(sq, sq.look), sq.centre().distance_to(to)])
	_clean()

func _in_holes(sq: RefCounted) -> int:
	return sq.alive().filter(func(u: Node) -> bool: return game.map.is_dug(u.cell) and u.gpos.distance_to(Vector2(u.cell)) < 0.45).size()

func _cover() -> void:
	var map: Node3D = game.map
	for i in 4:
		map.set_feature(o + Vector2i(3, i - 2), map.F_FOXHOLE)
	var hole := Vector2(o + Vector2i(3, 0))
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-4, 0))
	run(3)
	var before := [sq.goal, sq.in_cover, sq.hold_point(), sq.alive().map(func(u: Node) -> Vector2: return u.gpos)]
	var plan: Array = sq.cover_plan(hole)
	check("the preview shows places and changes nothing", plan.size() >= 4 and plan[0].has_all(["g", "look", "low"]) and before == [sq.goal, sq.in_cover, sq.hold_point(), sq.alive().map(func(u: Node) -> Vector2: return u.gpos)], "%d places" % plan.size())
	check("no preview on open ground", sq.cover_plan(g + Vector2(-3, 2)).is_empty())
	check("ordered onto a foxhole", sq.order_cover(hole) and sq.in_cover)
	run(9)
	check("they take the holes", _in_holes(sq) == 4 and sq.in_cover, "%d of 4" % _in_holes(sq))
	sq.order_stop()
	run(3)
	check("stop leaves them in their cover", _in_holes(sq) == 4 and sq.in_cover)
	sq.order_move(g + Vector2(-3, 0))
	check("the next move order ends it", not sq.in_cover)
	run(10)
	check("and they stand in formation again", _in_holes(sq) == 0 and _off(sq, sq.look) < 0.15, "%.2f" % _off(sq, sq.look))
	# one place reserved, as for a gun
	var gun := hole + Vector2(1.0, 0.0)
	check("cover with a reserved place", sq.order_cover(hole, {"g": gun, "look": gun + Vector2(8, 0)}))
	run(9)
	var man: Variant = sq.kept_man()
	check("one man stands there, the others around", man != null and man.gpos.distance_to(gun) < 0.3 and sq.alive().all(func(u: Node) -> bool: return u == man or u.gpos.distance_to(gun) > 0.4) and _in_holes(sq) >= 3, "%d in holes" % _in_holes(sq))
	man.take_damage(99999, null, {})
	run(6)
	var next: Variant = sq.kept_man()
	check("when he falls the next one goes", next != null and next != man and next.gpos.distance_to(gun) < 0.3)
	sq.order_move(g)
	check("a move order gives the place up", sq.kept.is_empty() and sq.kept_man() == null)
	for i in 4:
		map.set_feature(o + Vector2i(3, i - 2), 0)
	_clean()

func _wall() -> void:
	var line: Array = []
	for i in range(-4, 5):
		line.append(game.spawn_building("ub_barricade", "", o + Vector2i(0, i), true))
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-5, 0))
	run(1)
	sq.order_move(g + Vector2(6, 0))
	run(16)
	check("over a barricade they close up again", sq.centre().distance_to(g + Vector2(6, 0)) < 0.8 and _off(sq, sq.look) < 0.25, "off %.2f, %.1f from the goal" % [_off(sq, sq.look), sq.centre().distance_to(g + Vector2(6, 0))])
	check("a barricade and the cell right behind it are targets, further away is not", sq.cover_at(g) and not sq.cover_at(g + Vector2(2, 0)) and not sq.cover_at(g + Vector2(-2, 0)) and [Vector2(1, 0), Vector2(-1, 0)].filter(func(d: Vector2) -> bool: return sq.cover_at(g + d)).size() <= 1)
	sq.order_cover(g)
	run(10)
	var low: int = sq.alive().filter(func(u: Node) -> bool: return u.post_low and u.at_post()).size()
	check("ordered onto the barricade they line up behind it", low >= 5, "%d of 6" % low)
	_clean()
	for b in line:
		if b.alive:
			b.take_damage(99999, null, {})
	run(0.5)

func _answer() -> void:
	for how in ["free", "cover", "hold", "building", "mortar"]:
		var sq: RefCounted = game.spawn_squad("ub_mortar" if how == "mortar" else "ub_rifleman", "unbound", g + Vector2(-5, 0))
		_tough(sq)
		run(1.5)
		if how == "cover":
			game.map.set_feature(o + Vector2i(-5, 0), game.map.F_FOXHOLE)
			sq.order_cover(g + Vector2(-5, 0))
		if how == "hold":
			sq.set_hold_fire(true)
		run(6)                           # until they stand in their places
		var c: Vector2 = sq.centre()
		# somebody with a long arm who shoots first and stays where he is
		var foe: Node = game.spawn_unit("cc_sentinel", "concord", c + Vector2(8.0, 0))
		foe.weapon = foe.weapon.duplicate()
		foe.weapon["range"] = 9.0
		foe.max_hp = 9000.0
		foe.hp = 9000.0
		if how == "building":
			foe.is_building = true
		run(0.1)
		var together := 0.0
		var advanced := false
		var out := 0.0
		for i in 24:
			run(0.5)
			advanced = advanced or sq.answering
			for u in sq.alive():
				out = maxf(out, u.gpos.distance_to(sq.hold_point()) - sq.area())
			if sq.answering:
				together = maxf(together, _off(sq, sq.look))
		var gone: float = sq.centre().distance_to(c)
		if how == "free":
			check("shot at from beyond their range they advance together until they reach him", gone > 1.0 and gone < 5.0 and foe.hp < foe.max_hp and together < 0.6, "%.1f cells, apart by %.2f" % [gone, together])
			foe.gpos += Vector2(3.0, 0)      # he falls back again and again
			for i in 10:
				run(3)
				foe.gpos = Vector2(minf(sq.centre().x + 8.0, 60.0), foe.gpos.y)
				foe.sync_pos()
			check("no endless chase", sq.centre().distance_to(c) < 13.5, "%.1f cells" % sq.centre().distance_to(c))
		elif how == "cover":             # there each man may still change his place inside the circle
			check("they stay: in cover", not advanced and sq.in_cover and out < 0.5, "at most %.1f cells outside their circle" % out)
		else:
			check("they stay: %s" % {"hold": "holding fire", "building": "against a building", "mortar": "a mortar team"}[how], gone < 1.0, "%.1f cells" % gone)
		foe.is_building = false
		game.map.set_feature(o + Vector2i(-5, 0), 0)
		_clean()
