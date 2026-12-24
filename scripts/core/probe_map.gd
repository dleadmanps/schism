extends Node
## Compares the two halves of the map (tools/godot.sh -- --probe=map): walkable ground, height and cover, and what an
## attacker and a defender each get around both HQs. Also
## the ways to the three strongholds, the only numbers with a PASS or FAIL.

const Cover = preload("res://scripts/units/cover.gd")

var game: Node

func _ready() -> void:
	await get_tree().process_frame
	for f in ["unbound", "concord"]:
		_half(f)
	for f in ["unbound", "concord"]:
		_hq(f)
	for c in game.map.stronghold_cells:
		_site(c)
	_woods()
	get_tree().quit()

## Trees never stop a building: a farm, a line of barricades, a tunnel mouth and a foxhole in the woods, and what is left of the trees.
func _woods() -> void:
	var map: Node3D = game.map
	var fs: RefCounted = game.fac("unbound")
	fs.supply = 5000.0
	fs.explored.fill(1)
	fs.vis.fill(1)
	var trees := func(at: Vector2, r0: float, r1: float) -> int:
		var n := 0
		for c in map.obstacles:
			for o in map.obstacles[c]:
				n += int(o[2] == "tree" and o[0].distance_to(at) >= r0 and o[0].distance_to(at) < r1)
		return n
	var spots: Array = []
	for y in range(3, 61):
		for x in range(3, 61):
			var c := Vector2i(x, y)
			var all: bool = game.owner_at(c) == "unbound"
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var q := c + Vector2i(dx, dy)
					all = all and map.terr(q) == "forest" and map.lvl(q) == map.lvl(c) and map.feature[map.idx(q)] == 0
			if all and trees.call(Vector2(c), 0.0, 1.9) >= 3 and trees.call(Vector2(c), 1.9, 4.0) >= 1:
				spots.append(c)
	var clear := func(c: Vector2i) -> bool: return trees.call(Vector2(c), 0.0, 0.5) == 0 and map.terr(c) == "grass" and Cover.area_mult(map, c) == (1.0 if map.feature[map.idx(c)] == 0 else float(Cover.rules()["foxhole_hit_mult"]))
	var farm := Vector2i(-1, -1)
	var said := ""
	for c: Vector2i in spots:
		var post := Vector2i(-1, -1)
		for d in [Vector2i(6, 0), Vector2i(-6, 0), Vector2i(0, 6), Vector2i(0, -6), Vector2i(5, 5), Vector2i(-5, -5)]:
			if post.x < 0 and map.buildable(c + d) and map.terr(c + d) != "road":
				post = c + d
		if post.x < 0:
			continue
		var p: Node = game.spawn_building("ub_post", "unbound", post, true)
		p.active = true
		said = game.can_place("unbound", "ub_farm", c)
		if said == "":
			farm = c
			break
		p.die("test")
	var before: int = trees.call(Vector2(farm), 0.0, 1.9)
	var beside: int = trees.call(Vector2(farm), 1.9, 5.0)
	if farm.x >= 0:
		said = game.place("unbound", "ub_farm", farm)
	print("MAP woods, farm: %s  at %s, trees under it %d -> %d, beside it %d -> %d %s" % ["PASS" if farm.x >= 0 and said == "" and before > 0 and trees.call(Vector2(farm), 0.0, 1.9) == 0 and trees.call(Vector2(farm), 1.9, 5.0) == beside and clear.call(farm + Vector2i(1, 1)) else "FAIL", farm, before, trees.call(Vector2(farm), 0.0, 1.9), beside, trees.call(Vector2(farm), 1.9, 5.0), said])
	map.convert_cells([farm + Vector2i(1, 1)], "concord")
	map.convert_cells([farm + Vector2i(1, 1)], "unbound")
	print("MAP woods, land lost and won again: %s" % ["PASS" if clear.call(farm + Vector2i(1, 1)) else "FAIL"])
	# the rest in another wood
	var at := Vector2i(-1, -1)
	for y in range(3, 61):
		for x in range(3, 61):
			var c := Vector2i(x, y)
			if at.x < 0 and Vector2(c).distance_to(Vector2(farm)) > 4.0 and game.owner_at(c) == "unbound" and trees.call(Vector2(c), 0.0, 1.5) >= 3 and [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)].all(
					func(d: Vector2i) -> bool: return map.terr(c + d) == "forest" and map.feature[map.idx(c + d)] == 0 and game.can_place("unbound", "ub_barricade", c + d) == ""):
				at = c
	var n: int = game.works.build("unbound", at + Vector2i(-1, -1), at + Vector2i(1, -1))
	print("MAP woods, barricades: %s  %d of 3 at %s" % ["PASS" if n == 3 and range(-1, 2).all(func(k: int) -> bool: return clear.call(at + Vector2i(k, -1))) else "FAIL", n, at])
	map.set_feature(at + Vector2i(1, 0), map.F_FOXHOLE)
	print("MAP woods, foxhole: %s" % ["PASS" if game.works.why_no_foxhole("unbound", at + Vector2i(0, 0)) == "" and clear.call(at + Vector2i(1, 0)) else "FAIL"])
	var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(map.nearest_passable("foot", at + Vector2i(-6, 6))))
	var err: String = game.tunnels.start_dig("unbound", men.alive(), at + Vector2i(0, 1))
	var mouth := func() -> bool: return game.tunnels.entrances.any(func(e: Node) -> bool: return e.cell == at + Vector2i(0, 1))
	for i in 4000:
		game.sim_step(0.05)
		if mouth.call():
			break
	print("MAP woods, tunnel mouth: %s  %s" % ["PASS" if err == "" and mouth.call() and clear.call(at + Vector2i(0, 1)) else "FAIL", err])

func _cost(cls: String, a: Vector2i, b: Vector2i) -> float:
	var way: Array = game.map.find_path(cls, a, b)
	if way.is_empty() or game.map.cell_of(way[-1]) != b:
		return 1e6
	var t := 0.0
	for g in way:
		t += 1.0 / maxf(0.01, game.map.speed_mult(cls, game.map.cell_of(g)))
	return t

## The cheapest way from each HQ to the ground around a stronghold: must be equal within 10 % for foot and wheels.
func _site(sc: Vector2i) -> void:
	var map: Node3D = game.map
	var free := 0
	var water := 0
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var c := sc + Vector2i(dx, dy)
			if Vector2(dx, dy).length() <= 4.0 and map.in_bounds(c):
				free += 1 if map.passable("foot", c) else 0
				water += 1 if ["water", "ford", "bridge"].has(map.terr(c)) else 0
	var line := "MAP stronghold %s: %d walkable cells and %d of water within 4" % [sc, free, water]
	for cls in ["foot", "wheeled"]:
		var v := {}
		for f in ["unbound", "concord"]:
			v[f] = 1e6
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var c := sc + Vector2i(dx, dy)
					if maxi(absi(dx), absi(dy)) == 2 and map.passable(cls, c):
						v[f] = minf(v[f], _cost(cls, map.hq_cells[f], c))
		var off: float = maxf(v["unbound"], v["concord"]) / minf(v["unbound"], v["concord"]) - 1.0
		line += "   %s Unbound %.0f Concord %.0f (%.0f %%, %s)" % [cls, v["unbound"], v["concord"], off * 100.0, "PASS" if off <= 0.10 and v["unbound"] < 1e5 else "FAIL"]
	print(line)

## Mean of [level, chance to be hit when shot at from `foe`] over walkable cells accepted by `pick`.
func _mean(pick: Callable, foe: Vector2) -> Dictionary:
	var map: Node3D = game.map
	var n := 0
	var lv := [0, 0, 0, 0]
	var hit := 0.0
	var good := 0
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if not map.passable("foot", c) or not pick.call(Vector2(c)):
				continue
			n += 1
			lv[clampi(map.lvl(c), 0, 3)] += 1
			var m: float = Cover.mult_at(map, foe, Vector2(c))
			hit += m
			if m < 0.95:
				good += 1
	return {"cells": n, "levels": lv, "level": (lv[1] + 2.0 * lv[2] + 3.0 * lv[3]) / maxf(1, n), "hit": hit / maxf(1, n), "covered": float(good) / maxf(1, n)}

func _show(what: String, d: Dictionary) -> void:
	print("MAP %-34s cells %4d  levels %s  mean level %.2f  covered %2.0f%%  hit x%.2f" % [what, d["cells"], d["levels"], d["level"], d["covered"] * 100.0, d["hit"]])

func _half(f: String) -> void:
	var own := Vector2(game.map.hq_cells[f])
	var foe := Vector2(game.map.hq_cells[Data.other(f)])
	_show(f + " half, facing the enemy", _mean(func(g: Vector2) -> bool: return g.distance_to(own) < g.distance_to(foe), foe))

func _hq(f: String) -> void:
	var own := Vector2(game.map.hq_cells[f])
	var foe := Vector2(game.map.hq_cells[Data.other(f)])
	var dir := (foe - own).normalized()
	var front := func(g: Vector2) -> bool: return (g - own).normalized().dot(dir) > 0.4
	_show(f + " HQ, defenders (2-7 cells)", _mean(func(g: Vector2) -> bool: return g.distance_to(own) <= 7.0 and front.call(g), foe))
	_show(f + " HQ, attackers (7-14 cells)", _mean(func(g: Vector2) -> bool: return g.distance_to(own) > 7.0 and g.distance_to(own) <= 14.0 and front.call(g), own))
	# room for farms / datacenters: cells where one may stand at the start, and how many fit side by side
	var fs: RefCounted = game.fac(f)
	fs.supply = 5000.0
	var ok_cells: Array = []
	var fit: Array = []
	var gap := float(Data.buildings[fs.economy_id]["min_spacing"])
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if game.map.buildable(c) and game.can_place(f, fs.economy_id, c) == "":
				ok_cells.append(c)
	ok_cells.sort_custom(func(p: Vector2i, q: Vector2i) -> bool: return Vector2(p).distance_to(foe) > Vector2(q).distance_to(foe))
	for c in ok_cells:
		if fit.all(func(o: Vector2i) -> bool: return Vector2(o).distance_to(Vector2(c)) >= gap):
			fit.append(c)
	print("MAP %s economy sites near the HQ: %d cells, %d fit side by side" % [f, ok_cells.size(), fit.size()])
	var way: Array = game.map.find_path("foot", game.map.cell_of(foe), game.map.cell_of(own))
	print("MAP way to the %s HQ: %d cells" % [f, way.size()])
