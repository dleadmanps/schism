extends Node
## World autoload (owner: world). Terrain3D map build, water, lighting, vegetation, structures, carving.
## Register in project.godot as autoload "World" (res://scripts/world/world.gd). No class_name on purpose.
##
## Axes: +X east, +Z south, Y up. The fixed game camera sits to the south-east and looks north-west,
## so the south (+Z) and east (+X) faces of everything are the visible ones.

const KINDS := ["grass", "mud", "forest", "water", "road", "ruins", "ford", "bridge", "mountain"]
enum K { GRASS, MUD, FOREST, WATER, ROAD, RUINS, FORD, BRIDGE, MOUNTAIN }
# Terrain texture slots (assets/terrain/tex/<name>_alb_h.png + _nrm_r.png)
const TEX := ["grass", "meadow", "mud", "forest", "road", "rock", "rubble", "gravel", "straw"]
enum T { GRASS, MEADOW, MUD, FOREST, ROAD, ROCK, RUBBLE, GRAVEL, STRAW }
const TEX_UV := [0.34, 0.24, 0.3, 0.3, 0.3, 0.12, 0.3, 0.4, 0.3]
const TEX_DISP := [0.05, 0.05, 0.06, 0.05, 0.03, 0.0, 0.05, 0.0, 0.05]
# per kind: primary texture, secondary texture, how much secondary mixes in (0..1)
const KIND_TEX := [
	[T.GRASS, T.MEADOW, 0.55], [T.MUD, T.MEADOW, 0.3], [T.FOREST, T.GRASS, 0.3], [T.GRAVEL, T.MUD, 0.5],
	[T.ROAD, T.GRAVEL, 0.25], [T.RUBBLE, T.ROAD, 0.35], [T.GRAVEL, T.ROAD, 0.3], [T.GRAVEL, T.MUD, 0.5],
	[T.ROCK, T.MEADOW, 0.35]]

const TRENCH_HALF := 1.15   # half width of the trench floor (m): wide enough that the iso camera sees the duckboards
const TRENCH_DEPTH := 1.4
# extra tint per terrain texture (TEX order): late-summer olive and gold fields, not pale green
const TEX_TINT := [Color(0.92, 0.84, 0.64), Color(0.94, 0.83, 0.64), Color(0.95, 0.9, 0.82), Color(0.9, 0.86, 0.76), Color(1, 1, 1), Color(1, 1, 1), Color(1, 1, 1), Color(1, 1, 1), Color(0.96, 0.82, 0.55)]

const CAM_PITCH := 35.264 # true isometric
const CAM_YAW := 45.0
const CAM_DIST := 140.0

var cell := 4.0            # metres per map cell
var level_h := 2.5         # metres per elevation level
var vs := 0.25             # terrain vertex spacing (m)
var map_w := 64
var map_h := 64
var water_y := -1.0
## Quality switches (set before build). tess: Terrain3D tessellation level; grass: density multiplier.
var opts := {"tess": 2, "grass": 1.0, "trees": true, "ssil": true, "ssao": true, "ssr": true, "shadow": 4096, "mesh_size": 48, "lods": 7}
var render_scale := 1.0    # internal 3D resolution (setting)

var terrain: Node3D        # Terrain3D
var data: Object           # Terrain3DData
var root: Node3D           # everything built lives under this
var sun: DirectionalLight3D
var env: WorldEnvironment
var map: Dictionary
var biome: Node            # scripts/world/biome.gd instance (the two lands)
var veg: Node              # scripts/world/vegetation.gd instance
var stains: Node             # scripts/fx/stains.gd instance: blood, oil and soot of this match
var structures: Node       # scripts/world/structures.gd instance

var _n := 1024             # heightmap pixels per side
var _H: PackedFloat32Array
var _decks := {}            # bridge cells -> deck height
var _color_wait := 0.0     # seconds until the colour map may be uploaded again
var _dirty := 0            # bitmask of map types to re-upload
var _edits: Array = []     # queued carve / scorch jobs, see flush_edits()
const DIRS8 := [Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1)]
const FOX_SCALE := 0.8       # width of a joined foxhole line against a trench
var _dug := {}               # cells with a foxhole (1) or a trench (2)
var _dig_dist: PackedFloat32Array      # per height pixel: distance to the nearest dug centre line, 99 where nothing is dug
const EDIT_BUDGET_US := 2000
var _lvl: PackedInt32Array
var _kind: PackedInt32Array

var _n1: FastNoiseLite
var _n2: FastNoiseLite
var _n3: FastNoiseLite
const DRY_LO := -0.05
const DRY_HI := 0.45

signal built

# ---------------------------------------------------------------------------------------------- public

## Builds terrain, water, lighting, vegetation and static structures under `parent`.
## map_data: see docs/WORLD.md ("Map dictionary"). Missing keys fall back to sane defaults.
func build(map_data: Dictionary, parent: Node3D) -> void:
	var t0 := Time.get_ticks_msec()
	clear()
	map = map_data
	map_w = int(map.get("w", map.get("width", 64)))
	map_h = int(map.get("h", map.get("height", 64)))
	cell = float(map.get("cell", map.get("cell_size", 4.0)))
	level_h = float(map.get("level_h", 2.5))
	_lvl = _int_grid(map.get("level", map.get("levels", [])), 0)
	_kind = _kind_grid(map.get("kind", map.get("terrain", [])))
	_decks.clear()
	_import_features()
	root = Node3D.new()
	root.name = "WorldRoot"
	parent.add_child(root)
	make_environment(root)
	biome = load("res://scripts/world/biome.gd").new()
	biome.name = "Biome"
	root.add_child(biome)
	biome.setup(self)
	stains = load("res://scripts/fx/stains.gd").new()
	stains.name = "Stains"
	root.add_child(stains)
	stains.setup(self)
	_build_terrain()
	_build_water()
	veg = load("res://scripts/world/vegetation.gd").new()
	veg.name = "Vegetation"
	root.add_child(veg)
	veg.build(self)
	structures = load("res://scripts/world/structures.gd").new()
	structures.name = "Structures"
	root.add_child(structures)
	structures.build(self)
	print("World.build: %dx%d cells, %d ms" % [map_w, map_h, Time.get_ticks_msec() - t0])
	built.emit()

# systems' map lists trench and foxhole cells; turn them into the feature list the carver uses
func _import_features() -> void:
	var feats: Array = map.get("features", []).duplicate()
	for c in map.get("foxholes", []):
		feats.append({"type": "foxhole", "cell": Vector2i(int(c[0]), int(c[1])) if c is Array else Vector2i(c)})
	var cells := {}
	for c in map.get("trenches", []):
		cells[Vector2i(int(c[0]), int(c[1])) if c is Array else Vector2i(c)] = true
	var nb := func(c: Vector2i) -> Array:
		var out := []
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if (dx != 0 or dy != 0) and cells.has(c + Vector2i(dx, dy)): out.append(c + Vector2i(dx, dy))
		return out
	while not cells.is_empty():
		# start from an end of a chain if there is one
		var start: Vector2i = cells.keys()[0]
		for c in cells.keys():
			if nb.call(c).size() <= 1:
				start = c; break
		var chain: Array = [start]
		cells.erase(start)
		var cur := start
		while true:
			var n: Array = nb.call(cur)
			if n.is_empty():
				break
			# prefer the straightest continuation
			cur = n[0]
			chain.append(cur)
			cells.erase(cur)
		feats.append({"type": "trench", "cells": chain})
	map["features"] = feats

func clear() -> void:
	if is_instance_valid(root):
		root.queue_free()
	_edits.clear(); _dirty = 0
	root = null; terrain = null; data = null; veg = null; structures = null; biome = null; stains = null

## Animated change of land (docs/TERRITORY.md): `cells` turn into `faction`'s land; `added` / `removed` are props in the
## map_data["props"] format. Cheap: one tiny texture upload per frame while cells change, no terrain edits.
func set_biome(cells: Array, faction: String, added: Array = [], removed: Array = [], craters: Array = []) -> void:
	if is_instance_valid(biome) and veg != null and structures != null:
		biome.convert(cells, faction, added, removed, craters)

## Ground height (m) at a world position. Works before build (returns 0).
func height_at(pos: Vector3) -> float:
	if pos.y < -75.0:
		return -150.0          # the floor of the underground (scripts/underground/level.gd)
	if data == null:
		return 0.0
	var h: float = data.get_height(pos)
	if not _decks.is_empty():
		var ci := Vector2i(int(floor(pos.x / cell)), int(floor(pos.z / cell)))
		if _decks.has(ci):
			return _decks[ci]
	return h       # NAN outside the terrain (the game falls back to its own value)

## Like height_at but never NAN and ignoring bridge decks (for placing things on the ground).
func ground_at(pos: Vector3) -> float:
	if data == null:
		return 0.0
	var h: float = data.get_height(pos)
	return 0.0 if is_nan(h) else h

func normal_at(pos: Vector3) -> Vector3:
	if data == null:
		return Vector3.UP
	var n: Vector3 = data.get_normal(pos)
	return Vector3.UP if is_nan(n.x) else n

func _make_noise() -> void:
	_n1 = FastNoiseLite.new(); _n1.seed = 3; _n1.frequency = 0.012; _n1.fractal_octaves = 4
	_n2 = FastNoiseLite.new(); _n2.seed = 11; _n2.frequency = 0.09; _n2.fractal_octaves = 3
	_n3 = FastNoiseLite.new(); _n3.seed = 19; _n3.frequency = 0.035; _n3.fractal_octaves = 2

## 0 = lush green grass, 1 = sun-dried straw, at a world position (matches the terrain splat).
func dryness(x: float, z: float) -> float:
	if _n1 == null: _make_noise()
	return smoothstep(DRY_LO, DRY_HI, _n1.get_noise_2d(x, z) + _n3.get_noise_2d(x + 300.0, z) * 0.45 + _n2.get_noise_2d(x, z) * 0.15)

## Terrain kind index (see KINDS) of the map cell containing a world position; -1 outside.
func kind_at(pos: Vector3) -> int:
	var cx := int(floor(pos.x / cell)); var cz := int(floor(pos.z / cell))
	if cx < 0 or cz < 0 or cx >= map_w or cz >= map_h or _kind.is_empty():
		return -1
	return _kind[cz * map_w + cx]

func kind_cell(cx: int, cz: int) -> int:
	if cx < 0 or cz < 0 or cx >= map_w or cz >= map_h or _kind.is_empty():
		return -1
	return _kind[cz * map_w + cx]

## World position of the centre of a map cell, on the ground.
func cell_pos(c: Vector2) -> Vector3:
	var p := Vector3((c.x + 0.5) * cell, 0, (c.y + 0.5) * cell)
	p.y = ground_at(p)
	return p

func world_size() -> Vector2:
	return Vector2(map_w * cell, map_h * cell)

## Returns a building/structure model. Node has set_state("idle"|"damaged"|"destroyed"|...).
func building(id: String) -> Node3D:
	if structures == null:
		structures = load("res://scripts/world/structures.gd").new()
		structures.name = "Structures"
		structures.world = self
		(root if is_instance_valid(root) else self).add_child(structures)
	return structures.make(id)

## Digs a bowl (crater / foxhole) into the terrain. depth > 0 digs down; a small rim is raised.
## burn 0..1 darkens the ground (scorch). Queued: the terrain edit is spread over the next few frames
## (EDIT_BUDGET_US per frame), so a salvo never stalls the game. Plants go at once.
func carve(pos: Vector3, radius: float, depth: float, burn := 0.0) -> void:
	if data == null:
		return
	_edits.append({"carve": true, "pos": pos, "radius": radius, "depth": depth, "k": burn, "steps": int(ceil(radius * 1.45 / vs)), "row": -int(ceil(radius * 1.45 / vs))})
	if veg != null:
		veg.clear_area(pos, radius * 1.1)
	if is_instance_valid(stains): stains.erase(pos, radius)

## Darkens the ground (scorch mark) without changing the height. Queued like carve().
func scorch(pos: Vector3, radius: float, strength := 0.8) -> void:
	if data == null:
		return
	_edits.append({"carve": false, "pos": pos, "radius": radius, "depth": 0.0, "k": strength, "steps": int(ceil(radius / vs)), "row": -int(ceil(radius / vs))})

## Runs queued terrain edits. budget_us <= 0: all of them now.
func flush_edits(budget_us := 0) -> void:
	var t0 := Time.get_ticks_usec()
	while not _edits.is_empty():
		var e: Dictionary = _edits[0]
		if e.has("dig"):
			if _dig_rows(e, t0, budget_us):
				return
			_edits.pop_front()
			continue
		while e.row <= e.steps:
			if e.carve: _carve_row(e)
			else: _scorch_row(e)
			e.row += 1
			if budget_us > 0 and Time.get_ticks_usec() - t0 > budget_us:
				return
		_dirty |= 7 if e.carve else 4
		_edits.pop_front()

func _carve_row(e: Dictionary) -> void:
	var pos: Vector3 = e.pos
	var radius: float = e.radius
	var depth: float = e.depth
	var burn: float = e.k
	var z: float = snappedf(pos.z, vs) + e.row * vs
	var cx := snappedf(pos.x, vs)
	var dz: float = z - pos.z
	for ix in range(-e.steps, e.steps + 1):
		var p := Vector3(cx + ix * vs, 0, z)
		var d := sqrt((p.x - pos.x) * (p.x - pos.x) + dz * dz) / radius
		if d > 1.45:
			continue
		var h: float = data.get_height(p)
		if is_nan(h):
			continue
		var j := 0.85 + 0.3 * _hash2(p.x * 3.1, p.z * 3.7)
		var dh := depth * 0.22 * exp(-pow((d - 1.05) / 0.22, 2.0)) * j
		if d < 1.0:
			dh -= depth * (1.0 - d * d) * j
		data.set_height(p, h + dh)
		if d < 1.25:
			var k := clampf(1.25 - d, 0.0, 1.0)
			var c: Color = data.get_color(p)
			var tgt := Color(0.62, 0.52, 0.42).lerp(Color(0.30, 0.26, 0.23), burn * clampf(1.4 - d, 0, 1))
			data.set_color(p, Color(lerpf(c.r, tgt.r, k), lerpf(c.g, tgt.g, k), lerpf(c.b, tgt.b, k), c.a))
			if d < 1.0:
				data.set_control_base_id(p, T.MUD)
				data.set_control_blend(p, 0.0)

func _scorch_row(e: Dictionary) -> void:
	var pos: Vector3 = e.pos
	var z: float = snappedf(pos.z, vs) + e.row * vs
	var cx := snappedf(pos.x, vs)
	var dz: float = z - pos.z
	for ix in range(-e.steps, e.steps + 1):
		var p := Vector3(cx + ix * vs, 0, z)
		var d: float = sqrt((p.x - pos.x) * (p.x - pos.x) + dz * dz) / e.radius
		d += (_hash2(p.x * 2.3, p.z * 2.9) - 0.5) * 0.35
		if d > 1.0:
			continue
		var c: Color = data.get_color(p)
		if is_nan(c.r):
			continue
		var k: float = e.k * smoothstep(1.0, 0.35, d)
		data.set_color(p, Color(lerpf(c.r, minf(c.r, 0.27), k), lerpf(c.g, minf(c.g, 0.24), k), lerpf(c.b, minf(c.b, 0.21), k), c.a))

## Sun + sky + post environment. Called by build(); can be used alone for model viewers.
func make_environment(parent: Node) -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	parent.add_child(sun)
	# Shadows fall to screen right and slightly down: long, crisp, like a painted map.
	var dir := Vector3(1.0, -0.62, -0.38).normalized()
	sun.look_at_from_position(-dir * 100.0, Vector3.ZERO, Vector3.UP)
	sun.light_color = Color(1.0, 0.93, 0.80)
	sun.light_energy = 2.6
	sun.light_angular_distance = 0.0      # PCSS cost 2-4 ms at 1080p for a blur that is not visible at this scale
	sun.shadow_enabled = true
	sun.shadow_opacity = 0.80             # soldiers must stay visible under trees
	# one split: the ortho view is a tight box, so 4096 texels already match the screen's pixel density
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = CAM_DIST + 110.0
	sun.directional_shadow_fade_start = 1.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 0.8
	sun.light_bake_mode = Light3D.BAKE_DISABLED
	RenderingServer.directional_shadow_atlas_set_size(int(opts.shadow), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)

	var e := Environment.new()
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.30, 0.47, 0.78)
	sm.sky_horizon_color = Color(0.72, 0.80, 0.90)
	sm.ground_bottom_color = Color(0.32, 0.30, 0.26)
	sm.ground_horizon_color = Color(0.72, 0.80, 0.90)
	sky.sky_material = sm
	# plain dark behind the map: the fog pass is not fully opaque, so a bright sky shone through past the map edge.
	# The sky itself stays, only for reflections.
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.012, 0.013, 0.016)
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.68, 0.86)   # cool sky fill makes the shadows read blue
	e.ambient_light_energy = 0.85
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.tonemap_exposure = 1.3
	e.tonemap_white = 5.0
	e.ssao_enabled = bool(opts.ssao)
	e.ssao_radius = 1.6
	e.ssao_intensity = 2.4
	e.ssao_power = 1.6
	e.ssil_enabled = bool(opts.ssil)
	e.ssil_radius = 4.0
	e.ssil_intensity = 0.8
	e.ssr_enabled = bool(opts.ssr)
	e.ssr_max_steps = 48
	e.ssr_fade_in = 0.2
	e.ssr_fade_out = 2.0
	e.ssr_depth_tolerance = 0.6
	e.glow_enabled = true
	e.glow_intensity = 0.7
	e.glow_bloom = 0.04
	e.glow_hdr_threshold = 1.3
	e.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	e.adjustment_enabled = true
	e.adjustment_contrast = 1.1
	e.adjustment_saturation = 0.92
	env = WorldEnvironment.new()
	env.name = "Env"
	env.environment = e
	parent.add_child(env)

## Places an orthographic camera at the fixed game angle looking at `focus` (ground point).
## size = visible height in metres. Near/far are kept tight so sun shadows stay crisp.
func setup_camera(cam: Camera3D, focus: Vector3, size := 38.0) -> void:
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = size
	cam.rotation_degrees = Vector3(-CAM_PITCH, CAM_YAW, 0)
	cam.position = focus + cam.transform.basis.z * CAM_DIST
	cam.near = maxf(1.0, CAM_DIST - 24.0 - size * 0.75)
	cam.far = CAM_DIST + 22.0 + size * 0.75
	if sun != null:
		sun.directional_shadow_max_distance = cam.far
	if terrain != null:
		_focus_node().global_position = focus
	var vp := cam.get_viewport()
	if vp != null:
		vp.msaa_3d = Viewport.MSAA_2X
		vp.use_debanding = true

## A deterministic test map in the dictionary shape World.build expects.
func test_map(w := 64, h := 64) -> Dictionary:
	var lv := PackedInt32Array(); lv.resize(w * h)
	var kd := PackedInt32Array(); kd.resize(w * h)
	var nz := FastNoiseLite.new(); nz.seed = 7; nz.frequency = 0.035
	var nf := FastNoiseLite.new(); nf.seed = 21; nf.frequency = 0.07
	for y in h:
		for x in w:
			var i := y * w + x
			var e := nz.get_noise_2d(x, y) * 1.6 + 0.75
			var l := clampi(int(round(e)), 0, 2)
			var k := K.GRASS
			if nf.get_noise_2d(x + 90, y) > 0.22: k = K.FOREST
			elif nf.get_noise_2d(x, y + 50) > 0.38: k = K.MUD
			# mountain block top-right
			if Vector2(x - 52, y - 10).length() < 6.5 + nf.get_noise_2d(x * 2, y * 2) * 2.0:
				l = 3; k = K.MOUNTAIN
			# river: wavy band from top-left to bottom-right
			var rx := 30.0 + sin(y * 0.16) * 6.0 + (y - 32) * 0.12
			if absf(x - rx) < 1.6:
				k = K.WATER; l = 0
			elif absf(x - rx) < 3.0:
				l = mini(l, 0 if absf(x - rx) < 2.3 else 1)
			# road: horizontal at y=34, plus a spur
			if y == 34 or y == 35:
				if k == K.WATER: k = K.BRIDGE
				elif k != K.MOUNTAIN: k = K.ROAD
			if x == 44 and y > 35 and y < 56 and k != K.WATER: k = K.ROAD
			if k == K.WATER and y >= 50 and y <= 51: k = K.FORD
			# ruined town
			if x > 38 and x < 50 and y > 37 and y < 47 and k != K.ROAD and k != K.WATER:
				k = K.RUINS if nf.get_noise_2d(x * 3, y * 3) > -0.25 else K.GRASS
			lv[i] = l; kd[i] = k
	var feats := [
		{"type": "trench", "cells": [Vector2i(14, 26), Vector2i(15, 28), Vector2i(17, 30), Vector2i(17, 33), Vector2i(19, 36), Vector2i(22, 37)]},
		{"type": "trench", "cells": [Vector2i(17, 30), Vector2i(20, 29), Vector2i(22, 30)]},
		{"type": "foxhole", "cell": Vector2i(20, 33)}, {"type": "foxhole", "cell": Vector2i(22, 34)},
		{"type": "foxhole", "cell": Vector2i(12, 31)},
		{"type": "barricade", "cell": Vector2i(24, 34), "faction": "ub"},
		{"type": "barricade", "cell": Vector2i(24, 35), "faction": "ub"},
		{"type": "barricade", "cell": Vector2i(36, 36), "faction": "cc"},
	]
	return {"w": w, "h": h, "cell": 4.0, "level_h": 2.5, "level": lv, "kind": kd, "features": feats}

# ---------------------------------------------------------------------------------------------- terrain

## Sends one changed map to the graphics card per frame: height first, then the ground types, then the colours (at most five times
## a second, they need new mipmaps). Terrain3D only uploads regions marked as edited, and set_height() and friends do not mark them.
func _upload_map() -> void:
	var t := 0 if _dirty & 1 else (1 if _dirty & 2 else 2)
	if t == 2 and _color_wait > 0.0:
		return
	var regions: Array = data.get_regions_active()
	for r in regions: r.set_edited(true)
	data.update_maps(t, false, t == 2)
	for r in regions: r.set_edited(false)
	_dirty &= ~(1 << t)
	if t == 2: _color_wait = 0.2

func _process(_dt: float) -> void:
	if not _edits.is_empty() and data != null:
		flush_edits(EDIT_BUDGET_US)
	_color_wait -= _dt
	if _dirty != 0 and data != null:
		_upload_map()

func _focus_node() -> Node3D:
	var f: Node3D = root.get_node_or_null("Focus")
	if f == null:
		f = Node3D.new(); f.name = "Focus"; root.add_child(f)
		terrain.set_clipmap_target(f)
		terrain.set_collision_target(f)
	return f

func _int_grid(src, def: int) -> PackedInt32Array:
	var out := PackedInt32Array(); out.resize(map_w * map_h); out.fill(def)
	if src is PackedInt32Array or src is Array or src is PackedByteArray:
		if src.size() == map_w * map_h:
			for i in src.size(): out[i] = int(src[i])
		elif src.size() == map_h and src.size() > 0 and (src[0] is Array or src[0] is PackedInt32Array):
			for y in map_h:
				for x in map_w: out[y * map_w + x] = int(src[y][x])
	return out

func _kind_grid(src) -> PackedInt32Array:
	var out := PackedInt32Array(); out.resize(map_w * map_h); out.fill(0)
	var flat := []
	if src is PackedInt32Array or src is PackedByteArray:
		flat = Array(src)
	elif src is PackedStringArray:
		flat = Array(src)
	elif src is Array:
		if src.size() == map_h and src.size() > 0 and (src[0] is Array or src[0] is PackedInt32Array or src[0] is PackedStringArray):
			for row in src: flat.append_array(Array(row))
		else:
			flat = src
	if flat.size() == map_w * map_h:
		for i in flat.size():
			var v = flat[i]
			out[i] = maxi(0, KINDS.find(v)) if (v is String or v is StringName) else clampi(int(v), 0, KINDS.size() - 1)
	return out

func _hash2(x: float, y: float) -> float:
	return fposmod(sin(x * 12.9898 + y * 78.233) * 43758.5453, 1.0)

func _blur_grid(g: PackedFloat32Array) -> PackedFloat32Array:
	# soften level steps so slopes span about two cells; cell centres keep most of their level
	var out := PackedFloat32Array(); out.resize(g.size())
	for y in map_h:
		for x in map_w:
			var s := 0.0; var wsum := 0.0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var xx := clampi(x + dx, 0, map_w - 1); var yy := clampi(y + dy, 0, map_h - 1)
					var wgt := 4.0 if (dx == 0 and dy == 0) else (1.5 if (dx == 0 or dy == 0) else 0.6)
					s += g[yy * map_w + xx] * wgt; wsum += wgt
			out[y * map_w + x] = s / wsum
	return out

func _upsample(grid: PackedFloat32Array, interp: int) -> PackedFloat32Array:
	var img := Image.create_from_data(map_w, map_h, false, Image.FORMAT_RF, grid.to_byte_array())
	img.resize(_n, _n, interp)
	return img.get_data().to_float32_array()

func _build_terrain() -> void:
	if not ClassDB.class_exists("Terrain3D"):
		push_warning("World: Terrain3D missing, flat fallback")
		return
	var world_m := maxf(map_w, map_h) * cell
	_n = 1024
	vs = world_m / _n
	if vs < 0.2:
		_n = 2048; vs = world_m / _n
	var N := _n
	var ppc := float(N) / maxf(map_w, map_h)     # pixels per cell

	# --- cell-resolution fields, upsampled smooth
	var gh := PackedFloat32Array(); gh.resize(map_w * map_h)
	var masks := []
	for k in KINDS.size():
		var m := PackedFloat32Array(); m.resize(map_w * map_h); masks.append(m)
	var has_water := false
	for i in map_w * map_h:
		var l := _lvl[i]
		gh[i] = l * level_h + (maxf(0.0, float(map.get("mountain_height", l * level_h + 5.0)) - l * level_h - 5.0) if l >= 3 else 0.0)
		masks[_kind[i]][i] = 1.0
		if _kind[i] == K.WATER or _kind[i] == K.FORD or _kind[i] == K.BRIDGE:
			has_water = true
	gh = _blur_grid(gh)
	var H := _upsample(gh, Image.INTERPOLATE_CUBIC)
	var M := []
	for k in KINDS.size():
		M.append(_upsample(masks[k], Image.INTERPOLATE_BILINEAR))
	water_y = -0.55

	_make_noise()
	var n1 := _n1; var n2 := _n2; var n3 := _n3
	var n4 := FastNoiseLite.new(); n4.seed = 41; n4.frequency = 0.45; n4.fractal_octaves = 2
	var nr := FastNoiseLite.new(); nr.seed = 5; nr.frequency = 0.03; nr.fractal_type = FastNoiseLite.FRACTAL_RIDGED; nr.fractal_octaves = 4

	var ctrl := PackedByteArray(); ctrl.resize(N * N * 4)
	var col := PackedByteArray(); col.resize(N * N * 4)
	var w := PackedFloat32Array(); w.resize(TEX.size())
	var nk := KINDS.size()
	for pz in N:
		var wz := pz * vs
		for px in N:
			var i := pz * N + px
			var wx := px * vs
			var a := n1.get_noise_2d(wx, wz)            # broad
			var b := n2.get_noise_2d(wx, wz)            # fine
			var c := n3.get_noise_2d(wx + 300.0, wz)    # medium
			var edge := b * 0.3 + c * 0.2 + n4.get_noise_2d(wx, wz) * 0.3
			for t in TEX.size(): w[t] = 0.0
			var m_water := 0.0; var m_road := 0.0; var m_mtn := 0.0; var m_forest := 0.0; var m_grass := 0.0
			var m_ruins := 0.0
			for k in nk:
				var m: float = M[k][i]
				if m <= 0.004:
					continue
				m = smoothstep(0.2, 0.8, m + edge * (0.4 if k == K.ROAD else 1.3) * minf(1.0, (1.0 - m) * 4.0)) if m < 0.996 else 1.0
				if m <= 0.0:
					continue
				var kt: Array = KIND_TEX[k]
				var mix: float = clampf(0.5 + (c * 1.6 + b * 0.8), 0.0, 1.0) * kt[2]
				if k == K.GRASS:
					var dryk := smoothstep(DRY_LO, DRY_HI, a + c * 0.45 + b * 0.15)
					w[T.STRAW] += m * dryk
					w[T.GRASS] += m * (1.0 - dryk) * (1.0 - mix * 0.5)
					w[T.MEADOW] += m * (1.0 - dryk) * mix * 0.5
				else:
					w[kt[0]] += m * (1.0 - mix)
					w[kt[1]] += m * mix
				var ms: float = smoothstep(0.25, 0.75, M[k][i] + c * 0.12)   # smooth version for the height
				match k:
					K.WATER, K.BRIDGE: m_water += ms
					K.FORD: m_water += ms * 0.45
					K.ROAD: m_road += ms
					K.MOUNTAIN: m_mtn += ms
					K.FOREST: m_forest += m
					K.GRASS: m_grass += m
					K.RUINS: m_ruins += m
			# height
			var h := H[i]
			var rough := 1.0 - clampf(m_road * 0.85 + m_water, 0.0, 1.0)
			h += (a * 0.9 + c * 0.28 + b * 0.05) * rough
			h += m_mtn * (absf(nr.get_noise_2d(wx, wz)) * 5.5 + c * 1.2)
			h += m_ruins * b * 0.12
			h -= m_water * 1.9
			h -= m_road * 0.08
			H[i] = h
			# top two textures
			var t1 := 0; var t2 := 0; var w1 := -1.0; var w2 := -1.0
			for t in TEX.size():
				var v := w[t]
				if v > w1:
					w2 = w1; t2 = t1; w1 = v; t1 = t
				elif v > w2:
					w2 = v; t2 = t
			var blend := 0
			if w2 > 0.0:
				blend = int(clampf(w2 / (w1 + w2) + n4.get_noise_2d(wx + 50.0, wz) * 0.12, 0.0, 0.5) * 255.0)
			else:
				t2 = t1
			var rot := int(_hash2(floorf(wx * 0.11), floorf(wz * 0.11)) * 16.0) & 15
			ctrl.encode_u32(i * 4, (t1 << 27) | (t2 << 22) | (blend << 14) | (rot << 10))
			# colour tint (multiplied over the photo textures)
			var r := 1.0; var g := 1.0; var bl := 1.0
			var macro := 1.0 + a * 0.22 + c * 0.10
			r *= macro; g *= macro; bl *= macro
			if m_forest > 0.0:
				var s := 1.0 - 0.22 * m_forest
				r *= s; g *= s; bl *= s
			if m_road > 0.0:
				# wheel ruts: darker streaks
				var rut := smoothstep(0.1, 0.5, b) * m_road
				r *= 1.0 - 0.18 * rut; g *= 1.0 - 0.18 * rut; bl *= 1.0 - 0.16 * rut
			var wet := smoothstep(0.02, 0.6, m_water)
			if wet > 0.0:
				var s2 := 1.0 - 0.45 * wet
				r *= s2; g *= s2 * 0.98; bl *= s2 * 0.92
			col[i * 4] = int(clampf(r * 0.5, 0.0, 1.0) * 255.0)
			col[i * 4 + 1] = int(clampf(g * 0.5, 0.0, 1.0) * 255.0)
			col[i * 4 + 2] = int(clampf(bl * 0.5, 0.0, 1.0) * 255.0)
			col[i * 4 + 3] = int(clampf(0.5 - wet * 0.3, 0.0, 1.0) * 255.0)
	_H = H
	_concord_ground()
	_carve_features(ctrl, col)

	terrain = ClassDB.instantiate("Terrain3D")
	terrain.name = "Terrain3D"
	terrain.set("region_size", N if N <= 2048 else 2048)
	terrain.set("vertex_spacing", vs)
	terrain.set("mesh_size", int(opts.mesh_size))
	terrain.set("tessellation_level", int(opts.tess))
	terrain.set("displacement_scale", 1.0)
	terrain.set("mesh_lods", int(opts.lods))
	terrain.set("collision_mode", 0)
	terrain.set("free_editor_textures", false)
	var mat = ClassDB.instantiate("Terrain3DMaterial")
	mat.set("world_background", 0)
	mat.set("auto_shader_enabled", false)
	mat.set("dual_scaling_enabled", false)
	mat.set("texture_filtering", 0)
	mat.set_shader_param(&"blend_sharpness", 0.92)
	terrain.set("material", mat)
	terrain.set("assets", _make_assets())
	root.add_child(terrain)
	biome.patch_terrain(mat)
	data = terrain.get("data")
	var himg := Image.create_from_data(N, N, false, Image.FORMAT_RF, _H.to_byte_array())
	var cimg := Image.create_from_data(N, N, false, Image.FORMAT_RF, ctrl)
	# colour map stores tint*0.5 so values above 1 survive; the terrain texture albedo_color doubles it back
	var kimg := Image.create_from_data(N, N, false, Image.FORMAT_RGBA8, col)
	data.import_images([himg, cimg, kimg], Vector3.ZERO, 0.0, 1.0)
	data.calc_height_range(true)
	_focus_node().global_position = Vector3(map_w * cell * 0.5, 0, map_h * cell * 0.5)
	_H = PackedFloat32Array()

## Height change of the trench profile at distance d from the centre line: floor, wall, spoil bank.
func _dig_profile(d: float, px: int, pz: int) -> float:
	if d > 6.0:
		return 0.0
	var dh := 0.0
	if d < TRENCH_HALF: dh = -TRENCH_DEPTH
	elif d < TRENCH_HALF + 0.3: dh = lerpf(-TRENCH_DEPTH, 0.0, (d - TRENCH_HALF) / 0.3)
	return dh + 0.42 * exp(-pow((d - TRENCH_HALF - 1.0) / 0.55, 2.0)) * (0.8 + 0.4 * _hash2(px * 0.37, pz * 0.41))

func dug_dist(pos: Vector3) -> float:
	var px := int(round(pos.x / vs)); var pz := int(round(pos.z / vs))
	return _dig_dist[pz * _n + px] if px >= 0 and pz >= 0 and px < _n and pz < _n and not _dig_dist.is_empty() else 99.0

## Links of a cell: direct neighbours always, diagonal ones only where no direct neighbour already makes the connection.
func link_dirs(mask: int) -> Array:
	var out: Array = []
	for i in 8:
		if mask & (1 << i) and (i % 2 == 0 or not (mask & (1 << ((i + 1) % 8)) or mask & (1 << ((i + 7) % 8)))): out.append(i)
	return out

func link_mask(c: Vector2i, test: Callable) -> int:
	var m := 0
	for i in 8:
		if test.call(c + DIRS8[i]): m |= 1 << i
	return m

func dug_links(c: Vector2i) -> Array:
	return link_dirs(link_mask(c, func(q: Vector2i) -> bool: return _dug.has(q)))

## A foxhole has been dug on `c`: joins every foxhole and trench next to it into one line. Works like the trenches of the map
## build: the ground only ever takes the nearest centre line, so lips and banks between joined cells disappear by themselves.
func link_foxhole(c: Vector2i) -> void:
	if data == null or _dug.has(c):
		return
	_dug[c] = 1
	var p := (Vector2(c) + Vector2(0.5, 0.5)) * cell
	var segs: Array = []
	for i in dug_links(c): segs.append([p, p + Vector2(DIRS8[i]) * cell, FOX_SCALE])
	if segs.is_empty(): segs.append([p - Vector2(0.35, 0.2), p + Vector2(0.35, 0.2), 0.5])
	var dist := {}
	for s in segs: _seg_dist(dist, s[0], s[1], 3.8, s[2])
	var keys: Array = []; var to := PackedFloat32Array(); var from := PackedFloat32Array(); var ds := PackedFloat32Array()
	for i in dist:
		var d: float = dist[i]
		var old: float = _dig_dist[i]
		if d >= old:
			continue
		_dig_dist[i] = d
		keys.append(i); ds.append(d)
		from.append(_dig_profile(old, i % _n, i / _n)); to.append(_dig_profile(d, i % _n, i / _n))
	_edits.append({"dig": true, "cell": c, "keys": keys, "from": from, "to": to, "d": ds, "at": 0, "pass": 0, "done": 0.0})
	if is_instance_valid(stains):
		for s in segs:
			for k in 4:
				var q: Vector2 = s[0].lerp(s[1], k / 3.0)
				stains.erase(Vector3(q.x, 0, q.y), TRENCH_HALF + 0.3)
	if veg != null:
		for s in segs: veg.clear_area(Vector3((s[0].x + s[1].x) * 0.5, 0, (s[0].y + s[1].y) * 0.5), 2.2)

const DIG_PASSES := [0.35, 0.7, 1.0]

## One slice of a dig; true when the time is up. The ground sinks in three steps, each shown only once it is complete.
func _dig_rows(e: Dictionary, t0: int, budget_us: int) -> bool:
	while e.pass < DIG_PASSES.size():
		var k: float = DIG_PASSES[e.pass]
		while e.at < e.keys.size():
			var j: int = e.at
			var i: int = e.keys[j]
			var p := Vector3((i % _n) * vs, 0, (i / _n) * vs)
			data.set_height(p, data.get_height(p) + (e.to[j] - e.from[j]) * (k - e.done))
			var d: float = e.d[j]
			if e.pass == 0 and d < 3.4:
				var w := smoothstep(3.4, 2.0, d)
				if w > 0.55:
					data.set_control_base_id(p, T.MUD); data.set_control_blend(p, 0.0)
				var c: Color = data.get_color(p)
				var dry := lerpf(1.0, 1.18, w) * (1.0 - 0.45 * smoothstep(1.6, 0.9, d))
				data.set_color(p, Color(lerpf(c.r, 0.5 * dry, w), lerpf(c.g, 0.46 * dry, w), lerpf(c.b, 0.40 * dry, w), c.a))
			e.at += 1
			if budget_us > 0 and j % 32 == 0 and Time.get_ticks_usec() - t0 > budget_us:
				return true
		_dirty |= 7 if e.pass == 0 else 1
		e.done = k; e.at = 0; e.pass += 1
		if budget_us > 0 and e.pass < DIG_PASSES.size():
			return true
	if structures != null: structures.furnish_foxhole(e.cell)
	return false

func _make_assets() -> Object:
	var assets = ClassDB.instantiate("Terrain3DAssets")
	var list := []
	for i in TEX.size():
		var ta = ClassDB.instantiate("Terrain3DTextureAsset")
		ta.set("name", TEX[i])
		ta.set("id", i)
		ta.set("albedo_texture", _tex("res://assets/terrain/tex/%s_alb_h.png" % TEX[i]))
		ta.set("normal_texture", _tex("res://assets/terrain/tex/%s_nrm_r.png" % TEX[i]))
		ta.set("uv_scale", TEX_UV[i])
		ta.set("albedo_color", Color(2, 2, 2) * TEX_TINT[i])
		ta.set("detiling_rotation", 0.12)
		ta.set("detiling_shift", 0.25)
		ta.set("normal_depth", 1.6)
		ta.set("displacement_scale", TEX_DISP[i])
		list.append(ta)
	assets.set("texture_list", list)
	return assets

func _tex(path: String) -> Texture2D:
	var t: Texture2D = load(path)
	var img := t.get_image()
	if img.has_mipmaps():
		return t          # imported VRAM-compressed with mipmaps (see tools/blender/world_import_settings.py)
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# Craters of the map description (Concord land): real shallow bowls at build time. Those that appear during a match
# are drawn by the terrain shader only, so heights never change under the game.
func _concord_ground() -> void:
	var N := _n
	for c in map.get("craters", []):
		var cx := int(c[0]) if c is Array else int(c.x); var cz := int(c[1]) if c is Array else int(c.y)
		var px := (cx + 0.5) * cell; var pz := (cz + 0.5) * cell
		var rad := 1.9; var depth := 0.45
		for iz in range(maxi(0, int((pz - 3.2) / vs)), mini(N, int((pz + 3.2) / vs) + 1)):
			for ix in range(maxi(0, int((px - 3.2) / vs)), mini(N, int((px + 3.2) / vs) + 1)):
				var d := Vector2(ix * vs - px, iz * vs - pz).length() / rad + _n2.get_noise_2d(ix * vs * 2.0, iz * vs * 2.0) * 0.18
				var dh := 0.32 * depth * exp(-pow((d - 1.08) / 0.24, 2.0))
				if d < 1.0: dh -= depth * (1.0 - d * d)
				_H[iz * N + ix] += dh

# trenches, foxholes: carved into the height array before upload
func _carve_features(ctrl: PackedByteArray, col: PackedByteArray) -> void:
	var feats: Array = map.get("features", [])
	var N := _n
	var dist := {}   # pixel index -> min distance (m) to a trench centre line
	_dug.clear()
	for f in feats:
		var ft := str(f.get("type", f.get("kind", "")))
		if ft == "trench":
			for c in f.get("cells", []): _dug[Vector2i(c)] = 2
		elif ft == "foxhole": _dug[Vector2i(f.get("cell", Vector2i.ZERO))] = 1
	for f in feats:
		var typ := str(f.get("type", f.get("kind", "")))
		if typ == "trench":
			var cells: Array = f.get("cells", [])
			if cells.is_empty() and f.has("cell"):
				cells = [f["cell"]]
			var pts := []
			for c in cells:
				pts.append(Vector2((c.x + 0.5) * cell, (c.y + 0.5) * cell))
			if pts.size() == 1:
				pts.append(pts[0] + Vector2(cell * 0.45, 0)); pts[0] -= Vector2(cell * 0.45, 0)
			# run a little past the last cell centres
			pts[0] += (pts[0] - pts[1]).normalized() * 1.6
			pts[-1] += (pts[-1] - pts[-2]).normalized() * 1.6
			pts = _smooth_path(pts)
			f["_path"] = pts
			for s in pts.size() - 1:
				_seg_dist(dist, pts[s], pts[s + 1], 3.8)
		elif typ == "foxhole":
			var c := Vector2i(f.get("cell", Vector2i.ZERO))
			var p := Vector2((c.x + 0.5) * cell, (c.y + 0.5) * cell)
			var links := dug_links(c)
			for l in links: _seg_dist(dist, p, p + Vector2(DIRS8[l]) * cell, 3.8, FOX_SCALE)
			if links.is_empty(): _seg_dist(dist, p - Vector2(0.35, 0.2), p + Vector2(0.35, 0.2), 3.8, 0.5)
	_dig_dist = PackedFloat32Array(); _dig_dist.resize(N * N); _dig_dist.fill(99.0)
	for i in dist:
		var d: float = dist[i]
		var px: int = i % N
		var pz: int = i / N
		_dig_dist[i] = d
		var dh := _dig_profile(d, px, pz)
		_H[i] += dh
		if d < 3.4:
			var k := smoothstep(3.4, 2.0, d)
			var tid := T.MUD
			var u := ctrl.decode_u32(i * 4)
			var t1 := (u >> 27) & 31
			if k > 0.55:
				ctrl.encode_u32(i * 4, (tid << 27) | (t1 << 22) | (int((1.0 - k) * 120.0) << 14))
			else:
				ctrl.encode_u32(i * 4, (t1 << 27) | (tid << 22) | (int(k * 230.0) << 14))
			var sh := 1.0 - 0.45 * smoothstep(1.6, 0.9, d)
			var dry := lerpf(1.0, 1.18, k) * sh
			col[i * 4] = int(clampf(lerpf(col[i * 4] / 255.0, 0.5 * dry, k), 0, 1) * 255.0)
			col[i * 4 + 1] = int(clampf(lerpf(col[i * 4 + 1] / 255.0, 0.46 * dry, k), 0, 1) * 255.0)
			col[i * 4 + 2] = int(clampf(lerpf(col[i * 4 + 2] / 255.0, 0.40 * dry, k), 0, 1) * 255.0)

func _smooth_path(pts: Array) -> Array:
	# Chaikin corner cutting, twice: turns the cell polyline into a flowing trench line
	for _it in 2:
		var out := [pts[0]]
		for i in pts.size() - 1:
			var a: Vector2 = pts[i]; var b: Vector2 = pts[i + 1]
			out.append(a.lerp(b, 0.25)); out.append(a.lerp(b, 0.75))
		out.append(pts[-1])
		pts = out
	return pts

func _seg_dist(dist: Dictionary, a: Vector2, b: Vector2, reach: float, scale := 1.0) -> void:
	var N := _n
	var x0 := maxi(0, int((minf(a.x, b.x) - reach) / vs)); var x1 := mini(N - 1, int((maxf(a.x, b.x) + reach) / vs) + 1)
	var z0 := maxi(0, int((minf(a.y, b.y) - reach) / vs)); var z1 := mini(N - 1, int((maxf(a.y, b.y) + reach) / vs) + 1)
	var ab := b - a
	var l2 := maxf(ab.length_squared(), 0.0001)
	for pz in range(z0, z1 + 1):
		for px in range(x0, x1 + 1):
			var p := Vector2(px * vs, pz * vs)
			var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
			var d := (p - (a + ab * t)).length() / scale
			if d < reach:
				var i := pz * N + px
				if not dist.has(i) or d < dist[i]:
					dist[i] = d

# ---------------------------------------------------------------------------------------------- water

func _build_water() -> void:
	var any := false
	for k in _kind:
		if k == K.WATER or k == K.FORD or k == K.BRIDGE:
			any = true; break
	if not any:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for y in map_h:
		for x in map_w:
			var near := false
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var xx := clampi(x + dx, 0, map_w - 1); var yy := clampi(y + dy, 0, map_h - 1)
					var k: int = _kind[yy * map_w + xx]
					if k == K.WATER or k == K.FORD or k == K.BRIDGE: near = true
			if not near:
				continue
			var a := Vector3(x * cell, 0, y * cell); var b := Vector3((x + 1) * cell, 0, (y + 1) * cell)
			st.add_vertex(a); st.add_vertex(Vector3(b.x, 0, a.z)); st.add_vertex(b)
			st.add_vertex(a); st.add_vertex(b); st.add_vertex(Vector3(a.x, 0, b.z))
	var mi := MeshInstance3D.new()
	mi.name = "Water"
	mi.mesh = st.commit()
	mi.position = Vector3(0, water_y, 0)
	var sm := ShaderMaterial.new()
	sm.shader = load("res://scripts/world/water.gdshader")
	mi.material_override = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
