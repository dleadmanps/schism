extends Node3D
## Iso map: terrain, elevation, cover features, pathfinding, line of sight.
## Logical positions are "gpos" (fractional grid coords; cell c has its centre at gpos == c).

const FxP = preload("res://scripts/core/fxp.gd")

const SIZE := 64
const F_NONE := 0
const F_FOXHOLE := 1
const F_TRENCH := 2
const F_CRATER := 3                   # old shell crater: natural cover on Concord land
const MOUNTAIN_LEVEL := 3

var terr_names: Array = []
var terrain := PackedByteArray()      # index into terr_names
var level := PackedByteArray()        # 0..2, mountain = 3
var feature := PackedByteArray()
var slope := PackedByteArray()
var biome := PackedByteArray()        # whose land: 0 neutral (water, fords, bridges, mountain), 1 unbound, 2 concord
var _native := PackedByteArray()      # terrain as generated (converted forest grows back)
var _generated := false
var crossings: Array[Vector2i] = []   # bridge and ford cells
var broken := {}                      # cells where a barricade was destroyed, until something is built there
## N, NE, E, SE, S, SW, W, NW, as World.DIRS8.
const DIRS8: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1)]
var _grown: Array = []                # props added by the cell being converted
var occupied := Callable()            # (gpos, radius) -> bool, set by Game: something stands there
var blocked := {}                     # Vector2i -> barricade entity
var solid := {}                       # Vector2i -> number of building footprints on the cell
var obstacles := {}                   # Vector2i -> [[gpos, radius]] tree trunks (local avoidance only)
var props: Array = []                 # cover objects: {kind, model, pos, scale, yaw, radius} (see _gen_props)
var _cover := {}                      # Vector2i -> [prop]
var burning := {}                     # Vector2i -> seconds left
var main_road: Array[Vector2i] = []
var road_cells: Array[Vector2i] = []
var hq_cells := {"unbound": Vector2i(8, 55), "concord": Vector2i(55, 8)}
var premade_barricades: Array[Vector2i] = []
# neutral strongholds on the line between the two lands: top, middle and bottom of the screen (footprint 3 x 3 cells)
var stronghold_cells: Array[Vector2i] = [Vector2i(10, 6), Vector2i(36, 33), Vector2i(59, 55)]

const CELL := 4.0                     # metres per cell
var level_h := 3.0                    # metres per elevation level
var mountain_h := 14.0
var map_seed := 0
var roads: Array = []                 # [{kind, cells}]
var river_pts: Array = []             # river centre line (gpos)
var ruin_spots: Array = []            # [{center, radius}]
var world: Node = null                # the World autoload once it has built the terrain
var feature_root: Node3D = null
var astar := {}
var _speed := {}
var _vis_cache := {}
var _t_idx := {}
var _art_mode := false

func idx(c: Vector2i) -> int:
	return c.y * SIZE + c.x

func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < SIZE and c.y < SIZE

func terr(c: Vector2i) -> String:
	return terr_names[terrain[idx(c)]]

func lvl(c: Vector2i) -> int:
	if not in_bounds(c):
		return 0
	return level[idx(c)]

func cell_of(g: Vector2) -> Vector2i:
	return Vector2i(clampi(roundi(g.x), 0, SIZE - 1), clampi(roundi(g.y), 0, SIZE - 1))

# ---------------------------------------------------------------- coordinates
## World space: cell (x, y) spans [x * CELL, (x + 1) * CELL]; its centre (gpos == (x, y)) is at
## ((x + 0.5) * CELL, height, (y + 0.5) * CELL). +X = grid x, +Z = grid y. Same as World.cell_pos().
func gxz(g: Vector2) -> Vector3:
	return Vector3((g.x + 0.5) * CELL, 0.0, (g.y + 0.5) * CELL)

func p2g(p: Vector3) -> Vector2:
	return Vector2(p.x / CELL - 0.5, p.z / CELL - 0.5)

func _cell_h(x: int, y: int) -> float:
	var i := clampi(y, 0, SIZE - 1) * SIZE + clampi(x, 0, SIZE - 1)
	var h := level[i] * level_h
	var t: String = terr_names[terrain[i]]
	if level[i] >= MOUNTAIN_LEVEL:
		h = mountain_h
	elif t == "water":
		h -= 1.0
	elif t == "ford":
		h -= 0.35
	return h

## Fallback height (metres) from the elevation levels, bilinear between cell centres.
func elev(g: Vector2) -> float:
	var x0 := floori(g.x)
	var y0 := floori(g.y)
	var fx := clampf(g.x - x0, 0.0, 1.0)
	var fy := clampf(g.y - y0, 0.0, 1.0)
	var a := lerpf(_cell_h(x0, y0), _cell_h(x0 + 1, y0), fx)
	var b := lerpf(_cell_h(x0, y0 + 1), _cell_h(x0 + 1, y0 + 1), fx)
	return lerpf(a, b, fy)

## Terrain height at a grid position: World.height_at when the World autoload built the terrain.
func height(g: Vector2) -> float:
	if world != null:
		var h: float = world.height_at(gxz(g))
		if not is_nan(h):
			return h
	return elev(g)

## World position of a ground point.
func g2s(g: Vector2) -> Vector3:
	return Vector3((g.x + 0.5) * CELL, height(g), (g.y + 0.5) * CELL)

## Ray (camera) -> ground hit as gpos, by marching the ray against the height field.
func pick_ray(from: Vector3, dir: Vector3) -> Vector2:
	if dir.y >= -0.001:
		return p2g(from)
	var top := mountain_h + 4.0
	var t := maxf(0.0, (from.y - top) / -dir.y)
	var p := from + dir * t
	var prev := p
	for i in 400:
		if p.y <= height(p2g(p)):
			var lo := prev
			var hi := p
			for k in 6:
				var mid := (lo + hi) * 0.5
				if mid.y <= height(p2g(mid)):
					hi = mid
				else:
					lo = mid
			p = hi
			break
		prev = p
		p += dir * 0.75
		if p.y < -20.0:
			break
	var g := p2g(p)
	return Vector2(clampf(g.x, 0, SIZE - 1), clampf(g.y, 0, SIZE - 1))

# ---------------------------------------------------------------- generation
func generate(seed_value: int) -> void:
	terr_names = Data.terrain["order"]
	for i in terr_names.size():
		_t_idx[terr_names[i]] = i
	level_h = float(Data.rules["height"]["level_m"])
	mountain_h = float(Data.rules["height"]["mountain_m"])
	map_seed = seed_value
	var n := SIZE * SIZE
	terrain.resize(n); level.resize(n); feature.resize(n); slope.resize(n)
	terrain.fill(0); level.fill(0); feature.fill(0); slope.fill(0)
	var hn := FastNoiseLite.new()
	hn.seed = seed_value; hn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH; hn.frequency = 0.05
	var fn := FastNoiseLite.new()
	fn.seed = seed_value + 7; fn.noise_type = FastNoiseLite.TYPE_SIMPLEX; fn.frequency = 0.085
	var mn := FastNoiseLite.new()
	mn.seed = seed_value + 19; mn.noise_type = FastNoiseLite.TYPE_SIMPLEX; mn.frequency = 0.11
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			var h := hn.get_noise_2d(x, y)
			if _side(Vector2(x, y)) > 0.0:
				_concord_cell(Vector2i(x, y), h, fn.get_noise_2d(x, y), mn.get_noise_2d(x, y), hn)
				continue
			level[i] = 0 if h < -0.12 else (1 if h < 0.3 else 2)
			if mn.get_noise_2d(x, y) > 0.42:
				terrain[i] = _t_idx["mud"]
	# ridge on the Concord side of the centre
	_line_cells(Vector2i(37, 15), Vector2i(46, 25), func(c: Vector2i) -> void:
		for d in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1)]:
			if in_bounds(c + d):
				level[idx(c + d)] = 2)
	# hill overlooking the town from the Unbound side
	for y in range(36, 41):
		for x in range(27, 31):
			level[idx(Vector2i(x, y))] = 2
	# river along the long diagonal
	for i in range(-3, SIZE + 3):
		var off := 3.0 * sin(i * 0.33)
		var ctr := Vector2(i + off, i - off)
		river_pts.append(ctr)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var c := Vector2i(roundi(ctr.x) + dx, roundi(ctr.y) + dy)
				if in_bounds(c) and Vector2(c).distance_to(ctr) <= 1.25:
					terrain[idx(c)] = _t_idx["water"]
					level[idx(c)] = 0
	# the river ends at the outer strongholds: dry ground there, so that nobody has to wade to reach them
	for sc in stronghold_cells:
		for y in range(sc.y - 5, sc.y + 6):
			for x in range(sc.x - 5, sc.x + 6):
				var c := Vector2i(x, y)
				if _is_end_site(sc) and in_bounds(c) and terr(c) == "water" and Vector2(c).distance_to(Vector2(sc)) < 5.0:
					terrain[idx(c)] = _t_idx["grass"]
	# mountain block
	for y in range(33, 46):
		for x in range(9, 22):
			var d := Vector2(x, y).distance_to(Vector2(15.5, 39.5)) + mn.get_noise_2d(x * 3, y * 3) * 1.5
			if d < 3.6:
				terrain[idx(Vector2i(x, y))] = _t_idx["mountain"]
				level[idx(Vector2i(x, y))] = MOUNTAIN_LEVEL
			elif d < 5.0:
				level[idx(Vector2i(x, y))] = 2
	# bases: flat clearings
	for f in hq_cells:
		var hc: Vector2i = hq_cells[f]
		for y in range(hc.y - 6, hc.y + 7):
			for x in range(hc.x - 6, hc.x + 7):
				var c := Vector2i(x, y)
				if in_bounds(c) and Vector2(c).distance_to(Vector2(hc)) < 6.2:
					terrain[idx(c)] = _t_idx["grass"]
					level[idx(c)] = 1
	# no high ground for whoever attacks the Concord HQ: the defenders look down on them, as at the other HQ
	var ch: Vector2i = hq_cells["concord"]
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			var d := Vector2(c).distance_to(Vector2(ch))
			if d >= 6.2 and d < 14.5 and terr(c) != "mountain" and Vector2(c - ch).dot(Vector2(hq_cells["unbound"] - ch)) > 0.0:
				level[idx(c)] = 0 if hn.get_noise_2d(c.x * 4.0 + 77.0, c.y * 4.0) < -0.15 else 1
	# roads
	main_road = _road([Vector2i(8, 55), Vector2i(14, 49), Vector2i(22, 41), Vector2i(31, 32), Vector2i(41, 22), Vector2i(49, 14), Vector2i(55, 8)], "bridge")
	var west := _road([Vector2i(8, 55), Vector2i(7, 40), Vector2i(8, 26), Vector2i(11, 13), Vector2i(24, 8), Vector2i(40, 7), Vector2i(55, 8)], "ford")
	var south := _road([Vector2i(8, 55), Vector2i(22, 56), Vector2i(38, 55), Vector2i(51, 51), Vector2i(56, 38), Vector2i(56, 22), Vector2i(55, 8)], "ford")
	# tracks from the roads to the outer strongholds, one from each land
	var site_tracks: Array = SITE_TRACKS.map(func(pts: Array) -> Array[Vector2i]: return _road(pts, "ford"))
	# extra fords without roads
	for i in [20, 43]:
		var off2 := 3.0 * sin(i * 0.33)
		var ctr2 := Vector2(i + off2, i - off2)
		for k in range(-4, 5):
			for w in 2:
				var c2 := Vector2i(roundi(ctr2.x + k * 0.7) + w, roundi(ctr2.y - k * 0.7))
				if in_bounds(c2) and terr(c2) == "water":
					terrain[idx(c2)] = _t_idx["ford"]
	# ruined town at the centre + two hamlets
	for spot in [[Vector2(31, 32), 5.5], [Vector2(12, 14), 2.6], [Vector2(51, 49), 2.6]]:
		var p: Vector2 = spot[0]
		var r: float = spot[1]
		ruin_spots.append({"center": p, "radius": r})
		for y in range(int(p.y - r), int(p.y + r) + 1):
			for x in range(int(p.x - r), int(p.x + r) + 1):
				var c3 := Vector2i(x, y)
				if not in_bounds(c3) or Vector2(c3).distance_to(p) > r:
					continue
				var t := terr(c3)
				if (t == "grass" or t == "forest" or t == "mud") and fn.get_noise_2d(x * 4, y * 4) > -0.25:
					terrain[idx(c3)] = _t_idx["ruins"]
	# equal ways to the river for wheels: the Concord roads are cut level through the hills, and on the Unbound side
	# the tracks to the two fords without a road (compare with tools/checks/halves_check.tscn)
	for way in [west, south]:
		_grade(way.filter(func(c: Vector2i) -> bool: return _side(Vector2(c)) > 0.0), 6)
	for pts in [[Vector2i(22, 41), Vector2i(20, 36), Vector2i(22, 30), Vector2i(22, 24), Vector2i(21, 21)],
			[Vector2i(18, 56), Vector2i(43, 55), Vector2i(43, 43)]]:
		var track: Array[Vector2i] = []
		for i in pts.size() - 1:
			_line_cells(pts[i], pts[i + 1], func(c: Vector2i) -> void: track.append(c))
		_grade(track, 60)
		for c in track:
			for d in [Vector2i.ZERO] + DIRS8:
				if in_bounds(c + d) and terr(c + d) == "mud":
					terrain[idx(c + d)] = _t_idx["grass"]
	for way in site_tracks:
		for c in way:
			for d in [Vector2i.ZERO] + DIRS8:
				if not ["mountain", "water", "ford", "bridge"].has(terr(c + d)):
					level[idx(c + d)] = 1
	_clear_sites()
	_smooth_levels()
	# pre-placed cover: trench lines across the main road either side of town, barricades, foxholes
	var mid := main_road.size() / 2
	for k in [-9, 9]:
		var p2: Vector2i = main_road[clampi(mid + k, 0, main_road.size() - 1)]
		for j in [-4, -3, -2, 2, 3, 4]:
			_set_feature_if_ok(p2 + Vector2i(j, j), F_TRENCH)
	for k in [-4, 4]:
		var p3: Vector2i = main_road[clampi(mid + k, 0, main_road.size() - 1)]
		for j in [-2, 2]:
			var c4 := p3 + Vector2i(j, j)
			if in_bounds(c4) and _ground_ok(c4):
				premade_barricades.append(c4)
	for c5 in [Vector2i(10, 22), Vector2i(12, 20), Vector2i(26, 10), Vector2i(53, 42), Vector2i(50, 44), Vector2i(40, 53), Vector2i(20, 44), Vector2i(44, 20), Vector2i(34, 36), Vector2i(29, 28)]:
		_set_feature_if_ok(c5, F_FOXHOLE)
	for sc in stronghold_cells:
		for d in [Vector2i(-3, 1), Vector2i(-1, 3), Vector2i(3, -1), Vector2i(1, -3)]:
			_set_feature_if_ok(sc + d, F_FOXHOLE)
	_gen_woods()
	_native = terrain.duplicate()
	_gen_biome()
	_gen_craters()
	_compute_slopes()
	_build_astar()
	_close_pockets()
	_gen_props()
	_generated = true

const SITE_TRACKS := [
	[Vector2i(8, 17), Vector2i(7, 12), Vector2i(8, 7)], [Vector2i(15, 13), Vector2i(12, 10), Vector2i(12, 6)],
	[Vector2i(48, 52), Vector2i(49, 59), Vector2i(57, 58)], [Vector2i(56, 38), Vector2i(58, 46), Vector2i(59, 53)]]

func _is_end_site(sc: Vector2i) -> bool:
	return absi(sc.x + sc.y - SIZE) > 24

## Level open ground for the strongholds; roads, water and the bridge stay as they are.
func _clear_sites() -> void:
	for sc in stronghold_cells:
		for y in range(sc.y - 4, sc.y + 5):
			for x in range(sc.x - 4, sc.x + 5):
				var c := Vector2i(x, y)
				if not in_bounds(c) or ["water", "ford", "bridge"].has(terr(c)):
					continue
				var d := Vector2(c).distance_to(Vector2(sc))
				if d < 3.7:
					if terr(c) == "mountain":
						terrain[idx(c)] = _t_idx["grass"]
					level[idx(c)] = 1 if _is_end_site(sc) else 0
				if d < 2.3 and terr(c) != "road":
					terrain[idx(c)] = _t_idx["grass"]

## The Unbound land is open country with few woods (user), each where it matters: [centre, radius in cells].
const WOODS := [
	[Vector2(28, 46), 2.2],          # flank of the main way, below it on screen
	[Vector2(20.8, 32.5), 2.0],        # above the main way, looks over the bridge to the middle stronghold
	[Vector2(16.5, 24.5), 2.1],      # beside the ford at (20, 20)
	[Vector2(39, 48.5), 1.75],        # beside the ford at (43, 43)
	[Vector2(3, 46.5), 1.7],         # covers the side of the HQ and the west road
	[Vector2(3, 11.5), 1.9],         # before the top stronghold
	[Vector2(45, 61), 1.7]]          # before the bottom stronghold
## Single trees: at the hamlet, by the west road, by the south road, in the fields.
const LONE_TREES := [Vector2(13.2, 18.6), Vector2(4.6, 30.3), Vector2(22.3, 52.6), Vector2(35.6, 51.8), Vector2(12.4, 30.2)]
## Low cover in the open, which hides nothing from the camera: tumbled field walls, felled logs.
const WALL_GAP := 4.0                 # cells between two of them; closer where people fight, [at the top, middle and bottom stronghold, before the HQ]
const WALL_GAP_NEAR := [3.3, 4.2, 3.0, 2.9]

func _gen_woods() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed + 404
	for w in WOODS:
		var at: Vector2 = w[0]
		for y in range(int(at.y) - 4, int(at.y) + 5):
			for x in range(int(at.x) - 4, int(at.x) + 5):
				var c := Vector2i(x, y)
				if in_bounds(c) and terr(c) == "grass" and feature[idx(c)] == F_NONE and Vector2(c).distance_to(at) < float(w[1]) + rng.randf_range(-0.35, 0.35) and not _hides(c):
					terrain[idx(c)] = _t_idx["forest"]

## A tree here would stand on screen in front of a road, a crossing, an HQ or a stronghold: it covers what lies up the
## screen (towards -x, -y), about three cells.
func _hides(c: Vector2i) -> bool:
	for k in range(0, 4):
		for side in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1)]:
			var q: Vector2i = c - Vector2i(k, k) + side
			if not in_bounds(q):
				continue
			if ["road", "ford", "bridge"].has(terr(q)):
				return true
			for h in hq_cells.values() + stronghold_cells:
				if Vector2(q).distance_to(Vector2(h)) < 5.0:
					return true
	return false

func _wall_gap(g: Vector2) -> float:
	for i in stronghold_cells.size():
		if g.distance_to(Vector2(stronghold_cells[i])) < 10.0:
			return WALL_GAP_NEAR[i]
	return WALL_GAP_NEAR[3] if g.distance_to(Vector2(hq_cells["unbound"])) < 15.0 else WALL_GAP

## Rows of field stones and logs over the open Unbound ground, most of them across the line of attack.
func _field_walls(rng: RandomNumberGenerator) -> void:
	var at: Array = []
	for i in 2600:
		var g := Vector2(rng.randf() * SIZE, rng.randf() * SIZE)
		var c := cell_of(g)
		if not in_bounds(c) or biome[idx(c)] != 1 or terr(c) != "grass" or at.any(func(o: Vector2) -> bool: return o.distance_to(g) < _wall_gap(g)):
			continue
		if Vector2(c).distance_to(Vector2(hq_cells["unbound"])) < 4.0:
			continue
		at.append(g)
		var dir := Vector2.from_angle(PI * 0.25 + rng.randf_range(-0.45, 0.45) + (PI * 0.5 if rng.randf() < 0.25 else 0.0))
		if rng.randf() < 0.3:
			_low(g, "log_a", rng.randf_range(0.95, 1.2), -dir.angle())
			_low(g + dir * 0.95, "log_a", rng.randf_range(0.8, 1.05), -dir.angle() + rng.randf_range(-0.3, 0.3))
			continue
		var n := rng.randi_range(7, 11)
		for k in n:
			if k > 1 and rng.randf() < 0.12:
				continue        # a gap
			_low(g + dir * (k - n * 0.5) * 0.29 + Vector2(rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05)), "rock_a" if rng.randf() < 0.7 else "rock_b", rng.randf_range(0.75, 1.05), rng.randf() * TAU)

func _low(g: Vector2, model: String, sc: float, yaw: float) -> void:
	var c := cell_of(g)
	if Rect2(1.2, 1.2, SIZE - 2.4, SIZE - 2.4).has_point(g) and biome[idx(c)] == 1 and terr(c) == "grass" and not _prop_blocked(c, 0):
		_add_prop("rock", model, g, sc, yaw)

## Which side of the river a point is on: > 0 Concord, < 0 Unbound (0 on the centre line). The river runs
## along u = (x + y) / 2 and swings by 3 sin(0.33 u) across it.
func _side(g: Vector2) -> float:
	return (g.x - g.y) * 0.5 - 3.0 * sin((g.x + g.y) * 0.5 * 0.33)

## Concord land: steeper and rockier. Peaks stand where the other half has the hearts of its forests, slag
## ("mud") where it has their edges; hills are smaller and more frequent.
func _concord_cell(c: Vector2i, h: float, f: float, m: float, hn: FastNoiseLite) -> void:
	var i := idx(c)
	var hills := h * 0.6 + hn.get_noise_2d(c.x * 1.8 + 200.0, c.y * 1.8) * 0.5
	level[i] = 0 if hills < -0.12 else (1 if hills < 0.07 else 2)
	if f > 0.42 and _side(Vector2(c)) > 2.5:
		terrain[i] = _t_idx["mountain"]
		level[i] = MOUNTAIN_LEVEL
	elif f > 0.33 or m > 0.46:
		terrain[i] = _t_idx["mud"]

func _gen_biome() -> void:
	biome.resize(SIZE * SIZE)
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			if terr(c) == "bridge" or terr(c) == "ford":
				crossings.append(c)
			biome[idx(c)] = 0 if _no_land(c) else (2 if _side(Vector2(c)) > 0.0 else 1)

func _no_land(c: Vector2i) -> bool:
	return ["water", "ford", "bridge", "mountain"].has(terr(c))

## Craters on Concord ground, thickest on the slag.
func _gen_craters() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed + 303
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			var roll := rng.randf()
			if biome[idx(c)] == 2 and _crater_ok(c) and roll < _crater_chance(c):
				feature[idx(c)] = F_CRATER

func _crater_chance(c: Vector2i) -> float:
	return 0.22 if terr(c) == "mud" else 0.07

func _crater_ok(c: Vector2i) -> bool:
	if feature[idx(c)] != F_NONE or not (terr(c) == "grass" or terr(c) == "mud") or premade_barricades.has(c):
		return false
	for f in hq_cells:
		if Vector2(c).distance_to(Vector2(hq_cells[f])) < 4.0:
			return false
	return true

## Ground nobody can walk to becomes part of the mountain around it.
func _close_pockets() -> void:
	var seen := {}
	var todo: Array = [hq_cells["unbound"]]
	seen[hq_cells["unbound"]] = true
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if passable("foot", n) and not seen.has(n):
				seen[n] = true
				todo.append(n)
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			if passable("foot", c) and not seen.has(c):
				terrain[idx(c)] = _t_idx["mountain"]
				_native[idx(c)] = _t_idx["mountain"]
				level[idx(c)] = MOUNTAIN_LEVEL
				biome[idx(c)] = 0
				feature[idx(c)] = F_NONE
				for cls in astar:
					_refresh_cell(cls, c)
	_compute_slopes()

func _ground_ok(c: Vector2i) -> bool:
	var t := terr(c)
	return t == "grass" or t == "mud" or t == "ruins" or t == "forest"

func _set_feature_if_ok(c: Vector2i, f: int) -> void:
	if in_bounds(c) and _ground_ok(c):
		feature[idx(c)] = f

func _line_cells(a: Vector2i, b: Vector2i, fn: Callable) -> void:
	var c := a
	fn.call(c)
	while c != b:
		var d := b - c
		if absi(d.x) >= absi(d.y):
			c.x += signi(d.x)
		else:
			c.y += signi(d.y)
		fn.call(c)

func _road(pts: Array, crossing: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for i in pts.size() - 1:
		_line_cells(pts[i], pts[i + 1], func(c: Vector2i) -> void:
			var t := terr(c)
			if t == "water" or t == "ford" or t == "bridge":
				terrain[idx(c)] = _t_idx[crossing] if t != "bridge" else _t_idx["bridge"]
			elif t == "mountain":
				terrain[idx(c)] = _t_idx["road"]
				level[idx(c)] = 2
			else:
				terrain[idx(c)] = _t_idx["road"]
			if out.is_empty() or out[-1] != c:
				out.append(c)
			if not road_cells.has(c):
				road_cells.append(c))
	roads.append({"kind": "main" if crossing == "bridge" else "track", "cells": out})
	return out

## Levels a strip three cells wide along `way`: each stretch takes the commonest height of the `reach` cells before and
## after it, so that slopes are few and short. Slopes are what wheels lose their time on.
func _grade(way: Array, reach: int) -> void:
	var out: Array[int] = []
	for i in way.size():
		var n := [0, 0, 0]
		for k in range(maxi(0, i - reach), mini(way.size(), i + reach + 1)):
			n[mini(level[idx(way[k])], 2)] += 1
		out.append(n.find(n.max()))
	for i in way.size():
		for d in [Vector2i.ZERO] + DIRS8:
			var c: Vector2i = way[i] + d
			if in_bounds(c) and not ["mountain", "water", "ford", "bridge"].has(terr(c)):
				level[idx(c)] = out[i]

func _smooth_levels() -> void:
	# passable neighbours never differ by more than one level (no cliffs except the mountain)
	var changed := true
	var guard := 0
	while changed and guard < 12:
		changed = false
		guard += 1
		for y in SIZE:
			for x in SIZE:
				var i := y * SIZE + x
				if level[i] >= MOUNTAIN_LEVEL:
					continue
				for d in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
					var c: Vector2i = Vector2i(x, y) + d
					if not in_bounds(c):
						continue
					var j := idx(c)
					if level[j] >= MOUNTAIN_LEVEL:
						continue
					if level[i] > level[j] + 1:
						level[i] = level[j] + 1
						changed = true

func _compute_slopes() -> void:
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			slope[i] = 0
			for d in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
				var c: Vector2i = Vector2i(x, y) + d
				if in_bounds(c) and level[idx(c)] != level[i] and level[idx(c)] < MOUNTAIN_LEVEL:
					slope[i] = 1
					break

func _build_astar() -> void:
	_speed = Data.terrain["speed"]
	for cls in _speed.keys() + ["walk"]:      # "walk": on foot without climbing over barricades
		var a := AStarGrid2D.new()
		a.region = Rect2i(0, 0, SIZE, SIZE)
		a.cell_size = Vector2.ONE
		a.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		a.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		a.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		a.update()
		astar[cls] = a
		for y in SIZE:
			for x in SIZE:
				_refresh_cell(cls, Vector2i(x, y))

func _refresh_cell(cls: String, c: Vector2i) -> void:
	var a: AStarGrid2D = astar[cls]
	var m := speed_mult(cls, c)
	var climbs := cls == "foot"
	if m <= 0.0 or (cls != "boat" and ((blocked.has(c) and not climbs) or solid.has(c))):
		a.set_point_solid(c, true)
	else:
		a.set_point_solid(c, false)
		a.set_point_weight_scale(c, 1.0 / m + (_climb_cost(c) if climbs and not blocked.is_empty() else 0.0))

## People on foot can cross a barricade (climb.gd), for the price of some seconds of walking. In the inner corner between two pieces that
## join diagonally each side pays half, so that stepping through the join costs the same.
func _climb_cost(c: Vector2i) -> float:
	var k := 0.0
	if blocked.has(c):
		k = 1.0
	else:
		for d in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			if blocked.has(c + Vector2i(d.x, 0)) and blocked.has(c + Vector2i(0, d.y)):
				k = 0.5
	return k * float(Data.rules["barricade"]["climb_cost"]) * 2.2

func set_block(c: Vector2i, ent: Variant) -> void:
	if ent == null:
		blocked.erase(c)
	else:
		blocked[c] = ent
		broken.erase(c)
	for cls in astar:
		_refresh_cell(cls, c)
	for d in DIRS8:
		if in_bounds(c + d):
			_refresh_cell("foot", c + d)
	relink(c)

# ---------------------------------------------------------------- joined field works
func is_dug(c: Vector2i) -> bool:
	return feature[idx(c)] == F_FOXHOLE or feature[idx(c)] == F_TRENCH

## Shows the joins of the barricade on `c` and of its neighbours again (the look is the world builder's).
func relink(c: Vector2i) -> void:
	_show_links(c)
	for d in DIRS8:
		_show_links(c + d)

func relink_all() -> void:
	for c in blocked:
		_show_links(c)

func _show_links(c: Vector2i) -> void:
	if not blocked.has(c):
		return
	var b: Node = blocked[c]
	if b.get("model") == null or not b.model.has_method("set_links"):
		return
	var mask := 0
	var gone := 0
	var rim := 0
	for i in 8:
		var n := c + DIRS8[i]
		if not in_bounds(n):
			continue
		if blocked.has(n) and blocked[n].faction == b.faction:
			mask |= 1 << i
		elif broken.has(n):
			gone |= 1 << i
		elif is_dug(n):
			rim |= 1 << i
	b.model.call("set_links", mask, gone, rim)

## Building footprints: cells no ground unit may enter or path through.
func set_solid(c: Vector2i, r: int, on: bool) -> void:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var n := c + Vector2i(dx, dy)
			if not in_bounds(n):
				continue
			var k: int = int(solid.get(n, 0)) + (1 if on else -1)
			if k > 0:
				solid[n] = k
			else:
				solid.erase(n)
			for cls in astar:
				_refresh_cell(cls, n)

# ---------------------------------------------------------------- cover objects
const PROP_RADIUS := {"rock_a": 0.2, "rock_b": 0.14, "rock_c": 0.4, "log_a": 0.35, "stump_a": 0.13, "hedgehog": 0.2, "supplies": 0.22,
	"ruin_a": 0.9, "ruin_b": 0.75, "ruin_c": 0.8,
	"ct_bunker_a": 0.85, "ct_bunker_b": 0.85, "ct_conduit": 0.35, "ct_tank": 0.32, "ct_vent": 0.3, "ct_wreck_a": 0.45,
	"ct_wreck_b": 0.35, "ct_pylon": 0.24, "ct_mast": 0.14, "slag_a": 0.22, "slag_b": 0.14, "slag_c": 0.4}
## Concord counterparts (models by the world builder, see docs/NOTES.md).
const CC_BLOCKS := ["ct_bunker_a", "ct_bunker_b"]          # slab bunkers and wrecked machinery on ruin ground
const CC_METAL := ["ct_conduit", "ct_tank", "ct_vent", "ct_vent", "ct_wreck_a", "ct_wreck_b"]
const CC_SLAG := ["slag_a", "slag_a", "slag_c", "rock_c"]

## Trees, rocks, logs and ruins, from the map seed alone: the simulation, the headless runs and the visible
## world (World.build reads them from describe()["props"]) all use this one list.
func _gen_props() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed + 101
	props.clear()
	_cover.clear()
	obstacles.clear()
	var taken := {}
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			if terr(c) != "ruins" or taken.has(c) or _prop_blocked(c, 0):
				continue
			var block: Array = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
			var whole := true
			for q in block:
				whole = whole and in_bounds(q) and terr(q) == "ruins" and not taken.has(q) and not _prop_blocked(q, 0)
			if whole and rng.randf() < 0.75:
				for q in block:
					taken[q] = true
				_add_prop("ruin", CC_BLOCKS[rng.randi() % CC_BLOCKS.size()] if biome[idx(c)] == 2 else ["ruin_a", "ruin_b", "ruin_c"][rng.randi() % 3], Vector2(x + 0.5, y + 0.5), 1.0, (rng.randi() % 4) * PI * 0.5 + rng.randf_range(-0.08, 0.08))
			elif rng.randf() < 0.18:
				taken[c] = true
				_add_prop("metal" if biome[idx(c)] == 2 else "debris", "hedgehog" if rng.randf() < 0.5 else "supplies", Vector2(c), 1.0, rng.randf() * TAU)
	# something to fight behind in front of the Concord HQ, as much as the other one has
	for o in [Vector2(-5.2, 1.6), Vector2(-1.6, 5.2)]:
		var g: Vector2 = Vector2(hq_cells["concord"]) + o
		if _ground_ok(cell_of(g)) and _free(g, 0.5) and _gap_ok(g, "metal"):
			_add_prop("metal", "ct_vent" if o.x < -3.5 else "ct_tank", g, 1.0, 0.0)
	_pylons()
	var frng := RandomNumberGenerator.new()
	frng.seed = map_seed + 505
	_field_walls(frng)
	for g in LONE_TREES:
		if not _hides(cell_of(g)) and terr(cell_of(g)) == "grass":
			_add_prop("tree", ["oak_a", "oak_b", "oak_c", "birch_a"][frng.randi() % 4], g, frng.randf_range(0.95, 1.2), frng.randf() * TAU)
	for y in SIZE:
		for x in SIZE:
			var c := Vector2i(x, y)
			if taken.has(c) or _prop_blocked(c, 1):
				continue
			_dress_cell(rng, c)

## Kinds a soldier walks around and hides behind like a trunk (they are listed in `obstacles`).
const SOLID := ["tree", "boulder", "metal"]
const SOLID_MAX := 0.26                 # largest collision radius; `radius` in the prop is its cover size
const SOLID_GAP := 0.98                 # least distance between a boulder or metal prop and another solid one

## Loose props of one cell, by land and terrain.
func _dress_cell(rng: RandomNumberGenerator, c: Vector2i) -> void:
	if biome[idx(c)] == 2:
		match terr(c):
			"mud":
				for i in 2:
					if rng.randf() < 0.42:
						_scatter_prop(rng, c, "boulder", CC_SLAG, 1.0, 1.6)
				if rng.randf() < 0.3:
					_machine(rng, c)
			"grass":
				if rng.randf() < 0.05:
					_scatter_prop(rng, c, "boulder", CC_SLAG, 0.9, 1.5)
				if rng.randf() < 0.11:
					_machine(rng, c)
				if rng.randf() < 0.012:
					_scatter_prop(rng, c, "tree", ["dead_a", "dead_b"], 0.7, 1.1)
				if rng.randf() < 0.015:
					_scatter_prop(rng, c, "debris", ["ct_mast"], 0.9, 1.1)
			"ruins":
				if rng.randf() < 0.25:
					_machine(rng, c)
		return
	match terr(c):
		"forest":
			for i in 2:
				if rng.randf() < 0.62:
					_scatter_prop(rng, c, "tree", ["birch_a", "birch_b"] if rng.randf() < 0.28 else ["oak_a", "oak_b", "oak_c"], 0.75, 1.2)
			if rng.randf() < 0.06:
				_scatter_prop(rng, c, "rock", ["log_a"], 0.8, 1.2)
			if rng.randf() < 0.05:
				_scatter_prop(rng, c, "rock", ["stump_a"], 0.8, 1.3)
		"grass":
			# no trees outside the woods; land won in a match gets low cover, as the rest of it has
			if rng.randf() < (0.09 if _generated else 0.02):
				_scatter_prop(rng, c, "rock", ["rock_a", "rock_b", "log_a"] if _generated else ["rock_a", "rock_b"], 0.7, 1.2)
		"mud":
			if rng.randf() < 0.1:
				_scatter_prop(rng, c, "rock", ["rock_b", "rock_c"], 0.7, 1.0)

## A piece of Concord machinery; tanks and vents often have a conduit running up to them.
func _machine(rng: RandomNumberGenerator, c: Vector2i) -> void:
	var before := props.size()
	_scatter_prop(rng, c, "metal", CC_METAL, 0.9, 1.3)
	var lead := rng.randf() < 0.5
	var to := Vector2.RIGHT.rotated(rng.randf() * TAU) * rng.randf_range(1.5, 2.0)
	if not lead or props.size() == before or not ["ct_tank", "ct_vent"].has(str(props[-1]["model"])):
		return
	var g: Vector2 = props[-1]["pos"] + to
	var q := cell_of(g)
	if in_bounds(q) and biome[idx(q)] == 2 and _ground_ok(q) and not _prop_blocked(q, 1) and _free(g, 0.5) and _gap_ok(g, "metal"):
		_add_prop("metal", "ct_conduit", g, 1.0, -to.angle())

## Power lines: masts every 7 cells in straight rows across the Concord half.
func _pylons() -> void:
	for row in [[Vector2(34, 6), Vector2(58, 30)], [Vector2(45, 4), Vector2(61, 20)]]:
		var d: Vector2 = (row[1] - row[0]).normalized()
		for k in int(row[0].distance_to(row[1]) / 7.0) + 1:
			var g: Vector2 = row[0] + d * 7.0 * k
			var c := cell_of(g)
			if biome[idx(c)] == 2 and _ground_ok(c) and not _prop_blocked(c, 1) and _free(g, 0.5) and _gap_ok(g, "metal"):
				_add_prop("metal", "ct_pylon", g, 1.0, -d.angle())

## The 3 x 3 cells of a stronghold, one cell around, and three behind it on screen (towards -x, -y), where it would hide things.
func stronghold_ground(c: Vector2i) -> bool:
	for sc in stronghold_cells:
		var d: Vector2i = c - sc
		if maxi(absi(d.x), absi(d.y)) <= 2:
			return true
		for k in range(1, 4):
			if maxi(absi(d.x + k), absi(d.y + k)) <= 1:
				return true
	return false

## Keeps props off trenches, foxholes, barricades and the HQ buildings.
func _prop_blocked(c: Vector2i, m: int) -> bool:
	for f in hq_cells:
		if Vector2(c).distance_to(Vector2(hq_cells[f])) < 3.0:
			return true
	for sc in stronghold_cells:
		if Vector2(c).distance_to(Vector2(sc)) < 2.6:
			return true
	for dy in range(-m, m + 1):
		for dx in range(-m, m + 1):
			var n := c + Vector2i(dx, dy)
			if in_bounds(n) and feature[idx(n)] != F_NONE:
				return true
	return premade_barricades.has(c)

func _scatter_prop(rng: RandomNumberGenerator, c: Vector2i, kind: String, models: Array, s0: float, s1: float) -> void:
	var m: String = models[rng.randi() % models.size()]
	var g := Vector2(c) + Vector2(rng.randf_range(-0.48, 0.48), rng.randf_range(-0.48, 0.48))
	var sc := rng.randf_range(s0, s1)
	var yaw := rng.randf() * TAU
	if _free(g, 0.5) and _gap_ok(g, kind):
		_add_prop(kind, m, g, sc, yaw)

## Boulders and metal keep a walkable gap to every solid thing: a man must fit between any two of them.
func _gap_ok(g: Vector2, kind: String) -> bool:
	if not SOLID.has(kind):
		return true
	var c := cell_of(g)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			for o in obstacles.get(c + Vector2i(dx, dy), []):
				if (kind != "tree" or o[2] != "tree") and g.distance_to(o[0]) < SOLID_GAP:
					return false
	return true

func _add_prop(kind: String, model: String, g: Vector2, sc: float, yaw: float) -> void:
	if stronghold_ground(cell_of(g)):
		return
	var r := float(Data.rules["separation"]["tree_radius"]) if kind == "tree" else float(PROP_RADIUS[model]) * sc
	var p := {"kind": kind, "model": model, "pos": g, "scale": sc, "yaw": yaw, "radius": r, "native": not _generated}
	props.append(p)
	_grown.append(p)
	_index_prop(p)
	if SOLID.has(kind):
		var c := cell_of(g)
		if not obstacles.has(c):
			obstacles[c] = []
		obstacles[c].append([g, minf(r, SOLID_MAX), kind])

func _index_prop(ob: Dictionary) -> void:
	var c := cell_of(ob["pos"])
	if not _cover.has(c):
		_cover[c] = []
	_cover[c].append(ob)

## Blasts and new buildings remove the trees inside a radius (cells). Ruins, rocks and debris stay.
func clear_trees(g: Vector2, r: float) -> void:
	var n := int(ceil(r))
	var c0 := cell_of(g)
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var c := c0 + Vector2i(dx, dy)
			if not obstacles.has(c):
				continue
			obstacles[c] = obstacles[c].filter(func(o: Array) -> bool: return o[2] != "tree" or g.distance_to(o[0]) >= r)
			if _cover.has(c):
				_cover[c] = _cover[c].filter(func(o: Dictionary) -> bool: return o["kind"] != "tree" or g.distance_to(o["pos"]) >= r)

## What a building or foxhole changes in the picture, once the viewer sees the place: trees vanishing in the fog would give it away.
var unseen := Callable()              # (cell) -> bool, set by Game
var _late: Array = []                 # [cell, what to do]

func when_seen(c: Vector2i, what: Callable) -> void:
	if unseen.is_valid() and unseen.call(c):
		_late.append([c, what])
	else:
		what.call()

func show_late() -> void:
	for l in _late.duplicate():
		if not unseen.call(l[0]):
			_late.erase(l)
			l[1].call()

## Something is built on `c` (`fr` = its footprint): the trees within `r` cells go, and woodland under it is open ground from now on,
## for cover, ways and land that changes hands. Rocks and walls stay.
func clear_ground(c: Vector2i, fr: int, r: float) -> void:
	clear_trees(Vector2(c), r)
	var veg: Variant = world.get("veg") if world != null else null
	for dy in range(-fr, fr + 1):
		for dx in range(-fr, fr + 1):
			var q := c + Vector2i(dx, dy)
			if not in_bounds(q) or terr(q) != "forest":
				continue
			var kind := "mud" if biome[idx(q)] == 2 else "grass"
			terrain[idx(q)] = _t_idx[kind]
			_native[idx(q)] = _t_idx[kind]
			for cls in astar:
				_refresh_cell(cls, q)
			if veg != null:
				world._kind[idx(q)] = world.KINDS.find(kind)      # so that no bushes grow there either
	if veg == null:
		return
	when_seen(c, _fell.bind(veg, g2s(Vector2(c)), r))

func _fell(veg: Object, at: Vector3, r: float) -> void:
	for i in range(veg.trees.size() - 1, -1, -1):
		var t: Array = veg.trees[i]       # [node, position, size]: below 1 it is a rock or a log
		if t[2] >= 1.0 and Vector2(t[1].x - at.x, t[1].z - at.z).length() < r * CELL:
			if is_instance_valid(t[0]):
				t[0].queue_free()
			veg.trees.remove_at(i)

# ---------------------------------------------------------------- conquest
## Turns cells into a faction's land: look (`biome`), terrain kind, craters, props, cover and path weights.
## Elevation never changes. The same cell always grows the same props for the same owner.
## Returns {added: [prop], removed: [prop], craters: [cell]}.
func convert_cells(cells: Array, faction: String) -> Dictionary:
	var to := 1 if faction == "unbound" else 2
	var added: Array = []
	var removed: Array = []
	var craters: Array = []
	for c: Vector2i in cells:
		var i := idx(c)
		if not in_bounds(c) or _no_land(c) or biome[i] == to:
			continue
		biome[i] = to
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([map_seed, c.x, c.y, to])
		# everything goes but the rocks that were always there; ruins and bunkers change shape in place
		_grown = []
		for p in _cover.get(c, []).duplicate():
			if p["native"] and p["kind"] in ["rock", "boulder"]:
				continue
			_drop_prop(p)
			removed.append(p)
			if p["kind"] == "ruin":
				var set_: Array = CC_BLOCKS if to == 2 else ["ruin_a", "ruin_b", "ruin_c"]
				_add_prop("ruin", set_[rng.randi() % set_.size()], p["pos"], 1.0, p["yaw"])
		# native woods burn down to slag and grow back; other ground keeps its kind
		if _native[i] == _t_idx["forest"]:
			terrain[i] = _t_idx["mud"] if to == 2 else _t_idx["forest"]
			for cls in astar:
				_refresh_cell(cls, c)
		if not _prop_blocked(c, 0) and terr(c) != "road" and not blocked.has(c) and not solid.has(c):
			if to == 2 and rng.randf() < _crater_chance(c) and _crater_ok(c) and _free(Vector2(c), 0.5):
				feature[i] = F_CRATER
				craters.append(c)
			else:
				_dress_cell(rng, c)
		added.append_array(_grown)
	return {"added": added, "removed": removed, "craters": craters}

func _free(g: Vector2, r: float) -> bool:
	return not occupied.is_valid() or not occupied.call(g, r)

func _drop_prop(p: Dictionary) -> void:
	props.erase(p)
	var c := cell_of(p["pos"])
	if _cover.has(c):
		_cover[c].erase(p)
	if obstacles.has(c):
		obstacles[c] = obstacles[c].filter(func(o: Array) -> bool: return o[0] != p["pos"])

## Props (tree, rock, debris, ruin) with their edge within `r` cells of `g`, nearest edge first:
## {kind, pos, radius, ...}. What protects whom is decided in scripts/units/cover.gd.
func cover_near(g: Vector2, r: float) -> Array:
	var out: Array = []
	var n := int(ceil(r)) + 1
	var c0 := cell_of(g)
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			for ob in _cover.get(c0 + Vector2i(dx, dy), []):
				_near_add(out, ob, g, r)
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
	return out.map(func(e: Array) -> Dictionary: return e[2])

func _near_add(out: Array, ob: Dictionary, g: Vector2, r: float) -> void:
	var dd: float = maxf(0.0, g.distance_to(ob["pos"]) - float(ob["radius"]))
	if dd <= r:
		out.append([dd, out.size(), ob])

func set_feature(c: Vector2i, f: int) -> void:
	feature[idx(c)] = f
	if f == F_FOXHOLE:
		clear_ground(c, 0, 0.55)
	else:
		clear_trees(Vector2(c), 0.36)
	broken.erase(c)
	when_seen(c, _show_feature.bind(c, f))

func _show_feature(c: Vector2i, f: int) -> void:
	if f == F_FOXHOLE and world != null and world.has_method("link_foxhole"):
		world.call("link_foxhole", c)         # joins its neighbours by itself
	elif world != null and world.has_method("carve"):
		world.call("carve", g2s(Vector2(c)), 1.3, 0.9)
	else:
		_fallback_feature(c)
	relink(c)

# ---------------------------------------------------------------- queries
func speed_mult(cls: String, c: Vector2i) -> float:
	if cls == "air":
		return 1.0
	if cls == "walk":
		cls = "foot"
	var i := idx(c)
	var m: float = _speed[cls][terr_names[terrain[i]]]
	if slope[i] != 0:
		m *= float(Data.terrain["slope_speed"][cls])
	if feature[i] == F_TRENCH and cls != "boat":
		m *= float(Data.terrain["trench_speed"])
	return m

## Can one stand there? A barricade's cell is never a place, although the ways of people on foot may lead over it.
func passable(cls: String, c: Vector2i) -> bool:
	if cls == "air":
		return in_bounds(c)
	return in_bounds(c) and not astar[cls].is_point_solid(c) and not (cls == "foot" and blocked.has(c))

func nearest_passable(cls: String, c: Vector2i, max_r: int = 12) -> Vector2i:
	c = Vector2i(clampi(c.x, 0, SIZE - 1), clampi(c.y, 0, SIZE - 1))
	if passable(cls, c):
		return c
	for r in range(1, max_r + 1):
		var best := Vector2i(-1, -1)
		var bd := 1e9
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var n := c + Vector2i(dx, dy)
				if passable(cls, n):
					var d := float(dx * dx + dy * dy)
					if d < bd:
						bd = d
						best = n
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)

func find_path(cls: String, from: Vector2i, to: Vector2i) -> Array:
	var out: Array = []
	if cls == "air":
		out.append(Vector2(to))
		return out
	var a := nearest_passable(cls, from, 3)
	var b := nearest_passable(cls, to)
	if a.x < 0 or b.x < 0:
		return out
	var ids: Array[Vector2i] = astar[cls].get_id_path(a, b, true)
	for k in range(1, ids.size()):
		out.append(Vector2(ids[k]))
	if ids.size() == 1:
		out.append(Vector2(ids[0]))
	return out

func buildable(c: Vector2i) -> bool:
	if not in_bounds(c) or blocked.has(c) or solid.has(c):
		return false
	return Data.terrain["buildable"].has(terr(c)) and level[idx(c)] < MOUNTAIN_LEVEL

## Ground line of sight: blocked by any cell in between that is higher than the eye level.
func los(a: Vector2i, b: Vector2i, eye: int) -> bool:
	var d := b - a
	var n := maxi(absi(d.x), absi(d.y))
	if n <= 1:
		return true
	for i in range(1, n):
		var c := Vector2i(roundi(a.x + d.x * float(i) / n), roundi(a.y + d.y * float(i) / n))
		if level[c.y * SIZE + c.x] > eye:
			return false
	return true

## Cell indices visible from `c` with sight `r` (cached). Ground viewers gain range with height
## and are blocked by higher terrain; air viewers see everything in the circle.
func vis_cells(c: Vector2i, r: float, air: bool) -> PackedInt32Array:
	var eye := lvl(c)
	var rr := r if air else r + eye * float(Data.rules["height"]["sight_per_level"])
	var ri := int(ceil(rr))
	var key := (idx(c) * 64 + ri) * 2 + (1 if air else 0)
	if _vis_cache.has(key):
		return _vis_cache[key]
	var out := PackedInt32Array()
	var r2 := rr * rr
	for dy in range(-ri, ri + 1):
		for dx in range(-ri, ri + 1):
			if dx * dx + dy * dy > r2:
				continue
			var t := c + Vector2i(dx, dy)
			if not in_bounds(t):
				continue
			if air or los(c, t, eye):
				out.append(idx(t))
	_vis_cache[key] = out
	return out

func nearest_water(c: Vector2i, max_r: int) -> Vector2i:
	for r in range(0, max_r + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var n := c + Vector2i(dx, dy)
				if in_bounds(n) and terr(n) == "water":
					return n
	return Vector2i(-1, -1)

# ---------------------------------------------------------------- map description / visuals
## The description the World agent builds the terrain from (shape documented in docs/NOTES.md).
func describe() -> Dictionary:
	var roads_out: Array = []
	for r in roads:
		roads_out.append({"kind": r["kind"], "cells": r["cells"]})
	var foxholes: Array = []
	var trenches: Array = []
	var craters: Array = []
	for y in SIZE:
		for x in SIZE:
			var f := feature[y * SIZE + x]
			if f == F_FOXHOLE:
				foxholes.append(Vector2i(x, y))
			elif f == F_TRENCH:
				trenches.append(Vector2i(x, y))
			elif f == F_CRATER:
				craters.append(Vector2i(x, y))
	return {
		"version": 1, "seed": map_seed, "size": SIZE, "cell_size": CELL, "level_height": level_h, "mountain_height": mountain_h,
		"terrain_kinds": terr_names, "terrain": terrain, "level": level, "feature": feature,
		# aliases read by scripts/world/world.gd
		"w": SIZE, "h": SIZE, "cell": CELL, "level_h": level_h, "kind": terrain,
		"roads": roads_out, "river": river_pts, "river_half_width": 1.25,
		"hq": hq_cells, "strongholds": stronghold_cells, "barricades": premade_barricades, "foxholes": foxholes, "trenches": trenches, "ruins": ruin_spots, "props": props, "biome": biome, "craters": craters,
	}

func describe_json() -> String:
	var dsc := describe()
	for k in ["terrain", "level", "feature", "kind", "biome"]:
		dsc[k] = Array(dsc[k])
	for k in ["barricades", "foxholes", "trenches", "craters"]:
		dsc[k] = dsc[k].map(func(c: Vector2i) -> Array: return [c.x, c.y])
	dsc["props"] = dsc["props"].map(func(p: Dictionary) -> Dictionary:
		var q := p.duplicate()
		q["pos"] = [p["pos"].x, p["pos"].y]
		return q)
	dsc["river"] = dsc["river"].map(func(c: Vector2) -> Array: return [c.x, c.y])
	for r in dsc["roads"]:
		r["cells"] = r["cells"].map(func(c: Vector2i) -> Array: return [c.x, c.y])
	var hq := {}
	for f in hq_cells:
		hq[f] = [hq_cells[f].x, hq_cells[f].y]
	dsc["hq"] = hq
	dsc["strongholds"] = dsc["strongholds"].map(func(c: Vector2i) -> Array: return [c.x, c.y])
	dsc["ruins"] = dsc["ruins"].map(func(r: Dictionary) -> Dictionary: return {"center": [r["center"].x, r["center"].y], "radius": r["radius"]})
	return JSON.stringify(dsc)

## Builds the visible world under `parent`: World.build(...) when the World autoload exists, else a
## flat-shaded fallback terrain with its own sun so the game always runs.
func build_visuals(parent: Node3D) -> void:
	var w: Node = Engine.get_main_loop().root.get_node_or_null("World")
	if w != null and w.has_method("build") and w.has_method("height_at"):
		w.call("build", describe(), parent)
		world = w
		return
	_fallback_world(parent)

func _fallback_world(parent: Node3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := {}
	for n in terr_names:
		cols[n] = Color(str(Data.terrain["colors"][n]))
	for y in SIZE:
		for x in SIZE:
			var col: Color = cols[terr_names[terrain[y * SIZE + x]]]
			var j := float((x * 7 + y * 13) % 5) * 0.012
			col = Color(col.r + j, col.g + j, col.b + j)
			var g := [Vector2(x - 0.5, y - 0.5), Vector2(x + 0.5, y - 0.5), Vector2(x + 0.5, y + 0.5), Vector2(x - 0.5, y + 0.5)]
			var v: Array = []
			for k in 4:
				v.append(gxz(g[k]) + Vector3(0, elev(g[k]), 0))
			for tri in [[0, 1, 2], [0, 2, 3]]:
				for k in tri:
					st.set_color(col)
					st.add_vertex(v[k])
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mi.material_override = mat
	mi.name = "FallbackTerrain"
	parent.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -110, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	parent.add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.04, 0.045, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.7)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	parent.add_child(we)
	feature_root = Node3D.new()
	parent.add_child(feature_root)
	for y in SIZE:
		for x in SIZE:
			if feature[y * SIZE + x] != 0:
				_fallback_feature(Vector2i(x, y))

func _fallback_feature(c: Vector2i) -> void:
	if feature_root == null:
		return
	var m := MeshInstance3D.new()
	var cy := CylinderMesh.new()
	var f := feature[idx(c)]
	cy.top_radius = 1.0 if f == F_FOXHOLE else 1.9
	cy.bottom_radius = cy.top_radius
	cy.height = 0.12
	m.mesh = cy
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.12, 0.08)
	m.material_override = mat
	m.position = g2s(Vector2(c)) + Vector3(0, 0.05, 0)
	feature_root.add_child(m)
