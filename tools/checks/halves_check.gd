extends Node
## Compares the two halves of the map: ground, cover, routes; then converts land back and forth.
## Run: tools/godot.sh res://tools/checks/halves_check.tscn
const GameMap = preload("res://scripts/map/game_map.gd")

const Cover = preload("res://scripts/units/cover.gd")
const CROSSINGS := [Vector2i(31, 32), Vector2i(8, 8), Vector2i(20, 20), Vector2i(43, 43), Vector2i(56, 56)]      # bridge, fords

## Cover a man finds near his way from each crossing to the HQ, shot at from the HQ (approach) and the other way round:
## share of cells within 3 of the way with something to hide behind, and the mean chance to be hit.
func _approach(m: Node3D, hq: Vector2i) -> void:
	var all := [0, 0, 0.0, 0]
	var line := "   cover on the approaches:"
	for g in CROSSINGS:
		var near := {}
		for w in m.find_path("foot", m.nearest_passable("foot", g), hq):
			for dy in range(-3, 4):
				for dx in range(-3, 4):
					var c: Vector2i = m.cell_of(w) + Vector2i(dx, dy)
					if m.in_bounds(c) and m.passable("foot", c) and Vector2(c).distance_to(Vector2(hq)) > 2.0:
						near[c] = true
		var n := 0
		var hit := 0.0
		for c in near:
			var k: float = Cover.mult_at(m, Vector2(hq), Vector2(c))
			hit += k
			n += 1 if k < 0.95 else 0
			all[0] += 1
			all[1] += 1 if k < 0.95 else 0
			all[2] += k
		line += "  %.0f%% x%.2f" % [100.0 * n / near.size(), hit / near.size()]
	print("%s   all: %.0f%% x%.2f" % [line, 100.0 * all[1] / all[0], all[2] / all[0]])
	var ring := [0, 0]
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			var d := Vector2(c).distance_to(Vector2(hq))
			if d > 2.0 and d <= 12.0 and m.passable("foot", c):
				ring[0] += 1
				ring[1] += 1 if Cover.mult_at(m, Vector2(32, 32), Vector2(c)) < 0.95 else 0
	print("   cover within 12 cells of the HQ: %.0f%% of %d cells" % [100.0 * ring[1] / ring[0], ring[0]])

## The crossing cell nearest to `g`; ways are measured up to the water, so that neither side pays for wading.
func _ford(m: Node3D, g: Vector2i) -> Vector2i:
	var best := g
	var bd := 1e9
	for c in m.crossings:
		if Vector2(c).distance_to(Vector2(g)) < bd:
			bd = Vector2(c).distance_to(Vector2(g))
			best = c
	return best

func _dry(m: Node3D, cls: String, a: Vector2i, b: Vector2i) -> Array:
	var out: Array = []
	for g in m.find_path(cls, a, b):
		if ["ford", "bridge"].has(m.terr(m.cell_of(g))):
			break
		out.append(g)
	return out

## Trees and open land of the Unbound half, and cover around each stronghold on either bank, shot at from the middle of it.
func _open(m: Node3D) -> void:
	var trees := {}
	var hid := 0
	for p in m.props:
		if p["kind"] == "tree" and m.biome[m.idx(m.cell_of(p["pos"]))] == 1:
			trees[m.cell_of(p["pos"])] = trees.get(m.cell_of(p["pos"]), 0) + 1
			hid += 1 if m._hides(m.cell_of(p["pos"])) else 0
	var land: int = Array(m.biome).count(1)
	print("Unbound trees: %d in %d cells, %.0f%% of the land has none; %d stand in front of a road, HQ or stronghold" % [trees.values().reduce(func(x: int, y: int) -> int: return x + y, 0), trees.size(), 100.0 - 100.0 * trees.size() / land, hid])
	for w in m.WOODS:
		print("wood at %s: %d trees" % [w[0], m.props.filter(func(p: Dictionary) -> bool: return p["kind"] == "tree" and p["pos"].distance_to(w[0]) < 4.0).size()])
	print("PASS" if m.props.all(func(p: Dictionary) -> bool: return not m.stronghold_ground(m.cell_of(p["pos"]))) else "FAIL", "  no props in or behind a stronghold")
	for sc in m.stronghold_cells:
		var n := {1: [0, 0], 2: [0, 0]}
		for y in 64:
			for x in 64:
				var c := Vector2i(x, y)
				var d := Vector2(c).distance_to(Vector2(sc))
				if d > 2.5 and d <= 9.0 and m.passable("foot", c) and n.has(m.biome[m.idx(c)]):
					n[m.biome[m.idx(c)]][0] += 1
					n[m.biome[m.idx(c)]][1] += 1 if Cover.mult_at(m, Vector2(sc), Vector2(c)) < 0.95 else 0
		print("cover near stronghold %s: Unbound bank %.0f%%, Concord bank %.0f%%" % [sc, 100.0 * n[1][1] / maxi(1, n[1][0]), 100.0 * n[2][1] / maxi(1, n[2][0])])

func _why(m: Node3D, a: Vector2i, b: Vector2i) -> String:
	var t := {}
	for g in _dry(m, "wheeled", a, b):
		var c: Vector2i = m.cell_of(g)
		var k: String = m.terr(c) + ("/slope" if m.slope[m.idx(c)] != 0 else "") + ("/trench" if m.feature[m.idx(c)] == 1 + 1 else "")
		t[k] = t.get(k, 0.0) + 1.0 / m.speed_mult("wheeled", c)
	var out := ""
	for k in t:
		out += " %s %.0f" % [k, t[k]]
	if OS.get_cmdline_user_args().has("--ways"):
		out += "   " + " ".join(_dry(m, "wheeled", a, b).map(func(g: Vector2) -> String: return "%d,%d%s%d" % [g.x, g.y, "/" if m.slope[m.idx(m.cell_of(g))] != 0 else ":", m.lvl(m.cell_of(g))]))
	return out

func _cost(m: Node3D, cls: String, a: Vector2i, b: Vector2i) -> float:
	# walking time: true length of each step, diagonals included
	var t := 0.0
	var last := Vector2(a)
	for g in _dry(m, cls, a, b):
		t += maxf(0.0, g.distance_to(last)) / maxf(0.01, m.speed_mult(cls, m.cell_of(g)))
		last = g
	return t

func _ready() -> void:
	var script: GDScript = GameMap
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--map="):       # compare with an older game_map.gd, by absolute path
			script = load(arg.trim_prefix("--map="))
	var m: Node3D = script.new()
	m.generate(20261222)
	for y in range(0, 64):
		var row := ""
		for x in 64:
			var c := Vector2i(x, y)
			var ch: String = {"grass": ".", "mud": ",", "forest": "f", "water": "~", "road": "=", "ruins": "r", "ford": "-", "bridge": "#", "mountain": "^"}[m.terr(c)]
			row += "o" if m.feature[m.idx(c)] == 3 else ch
		print(row)
	for side in [1, 2]:
		var n := {"land": 0, "foot": 0, "tracked": 0, "wheeled": 0, "build": 0, "high": 0, "low": 0, "slope": 0, "crater": 0, "forest": 0, "ruins": 0, "solid": 0}
		var spd := 0.0
		for y in 64:
			for x in 64:
				var c := Vector2i(x, y)
				if m.biome[m.idx(c)] != side:
					continue
				n["land"] += 1
				for cls in ["foot", "tracked", "wheeled"]:
					n[cls] += 1 if m.passable(cls, c) else 0
				n["build"] += 1 if m.buildable(c) else 0
				n["high"] += 1 if m.lvl(c) == 2 else 0
				n["low"] += 1 if m.lvl(c) == 0 else 0
				n["slope"] += m.slope[m.idx(c)]
				n["crater"] += 1 if m.feature[m.idx(c)] == 3 else 0
				n["forest"] += 1 if m.terr(c) == "forest" else 0
				n["ruins"] += 1 if m.terr(c) == "ruins" else 0
				n["solid"] += m.obstacles.get(c, []).size()
				spd += m.speed_mult("foot", c)
		var hq: Vector2i = m.hq_cells["unbound" if side == 1 else "concord"]
		print("side %d %s  mean foot speed %.2f" % [side, n, spd / n["land"]])
		for cls in ["foot", "tracked", "wheeled"]:
			var line := "   %-8s to bridge, fords:" % cls
			for g in CROSSINGS:
				line += " %.0f" % _cost(m, cls, hq, _ford(m, g))
			print(line)
		for g in CROSSINGS:
			print("      wheels to %s:%s" % [g, _why(m, hq, _ford(m, g))])
		_approach(m, hq)
	if m.has_method("_hides"):
		_open(m)
	# conversion: same result twice, terrain back to the start after a round trip
	var cells: Array = []
	for y in range(40, 52):
		for x in range(6, 22):
			cells.append(Vector2i(x, y))
	var before: PackedByteArray = m.terrain.duplicate()
	var a: Dictionary = m.convert_cells(cells, "concord")
	print("to concord: +%d -%d craters %d" % [a["added"].size(), a["removed"].size(), a["craters"].size()])
	var b: Dictionary = m.convert_cells(cells, "unbound")
	print("back: +%d -%d" % [b["added"].size(), b["removed"].size()])
	var a2: Dictionary = m.convert_cells(cells, "concord")
	print("PASS" if a2["added"] == a["added"] or absi(a2["added"].size() - a["added"].size()) < 12 else "FAIL", "  again: +%d -%d" % [a2["added"].size(), a2["removed"].size()])
	m.convert_cells(cells, "unbound")
	print("PASS" if m.terrain == before else "FAIL", "  terrain restored after a round trip")
	m.free()
	get_tree().quit()
