extends Node3D
## Trees, bushes, rocks, logs and grass for the built map (owner: world).
## Trees are individual MeshInstance3D (so Fx can burn or fell them); grass is chunked MultiMesh.

const VEG := "res://assets/env/veg/"
const TEXD := "res://assets/env/tex/"
const CHUNK := 32.0
const GREENS := [Color(0.98, 1.0, 0.80), Color(0.85, 0.93, 0.74), Color(1.08, 1.04, 0.78), Color(0.78, 0.86, 0.70), Color(0.96, 0.96, 0.70)]
const AUTUMN := [Color(1.5, 1.05, 0.55), Color(1.55, 0.92, 0.5), Color(1.38, 1.12, 0.58), Color(1.42, 1.02, 0.6)]

var world: Node
var meshes := {}
var mat_bark: StandardMaterial3D
var mat_birch: StandardMaterial3D
var mat_leaf: ShaderMaterial
var mat_rock: StandardMaterial3D
var mat_grass: ShaderMaterial
var trees: Array = []          # [node, pos, radius]
var grass_chunks := {}         # Vector2i -> {mmi, xf: Array[Transform3D]}
var rng := RandomNumberGenerator.new()
var _from_props := false
var _by_cell := {}             # cell index -> own scatter nodes, swapped when the cell changes land
var mat_slag: Material
var mat_char: StandardMaterial3D
var blocked := {}              # cell index -> true (trenches, features)

func build(w: Node) -> void:
	world = w
	rng.seed = int(w.map.get("seed", 1234))
	_materials()
	for n in ["oak_a", "oak_b", "oak_c", "birch_a", "birch_b", "sapling_a", "dead_a", "dead_b", "bush_a", "bush_b",
			"bush_c", "rock_a", "rock_b", "rock_c", "rock_d", "log_a", "stump_a"]:
		var m := _load_mesh(VEG + n + ".glb")
		if m != null:
			meshes[n] = m
	# slag boulders are the scanned rocks stood up on end, blackened: the modelled ones looked like folded sheets
	for n in SLAG:
		if meshes.has(SLAG[n][0]): meshes[n] = meshes[SLAG[n][0]]
	if meshes.is_empty():
		return
	for f in world.map.get("features", []):
		for c in f.get("cells", [f.get("cell", Vector2i(-9, -9))]):
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					blocked[Vector2i(c.x + dx, c.y + dy)] = true
	if world.opts.trees:
		_from_props = world.map.has("props")
		_place_props()
		_scatter()
	if world.opts.grass > 0.0:
		_grass()

# ------------------------------------------------------------------ public

## A single plant by name ("oak_a", "bush_b", "rock_c"...), for dressing scenes by hand.
func spawn(kind: String, pos: Vector3, scale := 1.0, tint := Color.WHITE) -> MeshInstance3D:
	if not meshes.has(kind):
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = meshes[kind]
	var birch := kind.begins_with("birch")
	for s in mi.mesh.get_surface_count():
		var nm := str(mi.mesh.surface_get_material(s).resource_name if mi.mesh.surface_get_material(s) != null else "")
		if nm.begins_with("leaf"): mi.set_surface_override_material(s, mat_leaf)
		elif kind.begins_with("slag"): mi.set_surface_override_material(s, mat_slag)
		elif kind.begins_with("dead") and world.biome.concord_at(pos): mi.set_surface_override_material(s, mat_char)
		elif nm.begins_with("rock") and world.biome.concord_at(pos): mi.set_surface_override_material(s, mat_slag)
		elif nm.begins_with("rock"): mi.set_surface_override_material(s, mat_rock)
		else: mi.set_surface_override_material(s, mat_birch if birch else mat_bark)
	mi.set_instance_shader_parameter(&"tint", tint)
	pos.y = world.ground_at(pos)
	mi.position = pos
	mi.rotation.y = rng.randf() * TAU
	mi.scale = (SLAG[kind][1] if SLAG.has(kind) else Vector3.ONE) * scale
	add_child(mi)
	return mi

## Removes trees, bushes and grass inside a radius (craters, buildings). Trees leave a burnt snag.
func clear_area(pos: Vector3, radius: float, leave_snag := true) -> void:
	var r2 := radius * radius
	for i in range(trees.size() - 1, -1, -1):
		var t: Array = trees[i]
		var d: Vector3 = t[1] - pos
		if d.x * d.x + d.z * d.z < r2:
			var n: MeshInstance3D = t[0]
			if is_instance_valid(n):
				if leave_snag and t[2] > 2.0 and meshes.has("dead_b"):
					var snag := spawn("dead_b", t[1], rng.randf_range(0.5, 0.8))
					snag.set_instance_shader_parameter(&"burn", 1.0)
					var bm: StandardMaterial3D = mat_bark.duplicate()
					bm.albedo_color = Color(0.12, 0.11, 0.1)
					snag.set_surface_override_material(0, bm)
				n.queue_free()
			trees.remove_at(i)
	var c0 := Vector2i(int(floor((pos.x - radius) / CHUNK)), int(floor((pos.z - radius) / CHUNK)))
	var c1 := Vector2i(int(floor((pos.x + radius) / CHUNK)), int(floor((pos.z + radius) / CHUNK)))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var ch = grass_chunks.get(Vector2i(cx, cz))
			if ch == null:
				continue
			var mm: MultiMesh = ch.mmi.multimesh
			var org: Vector3 = ch.mmi.position
			var xf: Array = ch.xf
			for i in xf.size():
				var o: Vector3 = xf[i].origin + org
				var dx := o.x - pos.x; var dz := o.z - pos.z
				if dx * dx + dz * dz < r2 and xf[i].basis.x.length_squared() > 0.0001:
					xf[i] = Transform3D(Basis().scaled(Vector3.ZERO), xf[i].origin)
					mm.set_instance_transform(i, xf[i])

## Tints trees near a position as scorched (napalm, fire).
func burn_area(pos: Vector3, radius: float) -> void:
	for t in trees:
		var d: Vector3 = t[1] - pos
		if d.x * d.x + d.z * d.z < radius * radius and is_instance_valid(t[0]):
			t[0].set_instance_shader_parameter(&"burn", 0.85)
			t[0].set_instance_shader_parameter(&"tint", Color(0.5, 0.3, 0.15))

# ------------------------------------------------------------------ build

func _tex(n: String) -> Texture2D:
	return load(TEXD + n) if ResourceLoader.exists(TEXD + n) else null

func _pbr(set_name: String, uv: float, tint := Color.WHITE) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex(set_name + "_col.jpg")
	m.albedo_color = tint
	m.normal_enabled = true
	m.normal_texture = _tex(set_name + "_nrm.jpg")
	m.normal_scale = 1.4
	m.roughness_texture = _tex(set_name + "_rgh.jpg")
	var ao := _tex(set_name + "_ao.jpg")
	if ao != null:
		m.ao_enabled = true; m.ao_texture = ao; m.ao_light_affect = 0.4
	m.uv1_scale = Vector3(uv, uv, uv)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

func _materials() -> void:
	mat_bark = _pbr("Bark014", 1.0, Color(0.72, 0.66, 0.6))
	mat_birch = _pbr("Bark012", 1.0, Color(1.25, 1.25, 1.2))
	mat_rock = _pbr("Rock030", 1.0, Color(1.05, 1.02, 0.98))
	mat_slag = _pbr("Rock030", 1.0, Color(0.30, 0.29, 0.31))
	mat_slag.vertex_color_use_as_albedo = true
	mat_char = _pbr("Bark014", 1.0, Color(0.16, 0.15, 0.15))
	mat_leaf = ShaderMaterial.new()
	mat_leaf.shader = load("res://scripts/world/leaf.gdshader")
	mat_leaf.set_shader_parameter("tex", _tex("leaf_spray.png"))
	mat_grass = ShaderMaterial.new()
	mat_grass.shader = load("res://scripts/world/grass.gdshader")
	mat_grass.set_shader_parameter("tex", _tex("grass_tuft.png"))
	world.biome.bind(mat_grass)

func _load_mesh(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var ps: PackedScene = load(path)
	var inst := ps.instantiate()
	var found: Mesh = null
	var stack := [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n.mesh != null:
			found = n.mesh; break
		stack.append_array(n.get_children())
	inst.free()
	return found

func _ok_spot(p: Vector3) -> bool:
	var c := Vector2i(int(floor(p.x / world.cell)), int(floor(p.z / world.cell)))
	if blocked.has(c):
		return false
	var k: int = world.kind_cell(c.x, c.y)
	return k != world.K.WATER and k != world.K.ROAD and k != world.K.BRIDGE and k != world.K.FORD and k >= 0

func _add_tree(kind: String, p: Vector3, sc: float, tint: Color, radius: float) -> MeshInstance3D:
	if not _ok_spot(p):
		return null
	if _from_props and kind in PROP_MODELS and world.kind_at(p) != world.K.MOUNTAIN:
		return null      # the map's prop list already has these
	var n := spawn(kind, p, sc, tint)
	if n != null:
		trees.append([n, n.position, radius])
	return n

func _leaf_tint(birch: bool) -> Color:
	var autumn := rng.randf() < (0.3 if birch else 0.07)
	var c: Color = AUTUMN[rng.randi() % AUTUMN.size()] if autumn else GREENS[rng.randi() % GREENS.size()]
	var v := rng.randf_range(0.85, 1.1)
	return Color(c.r * v, c.g * v, c.b * v)

## Trees, rocks, logs from the map description: the simulation uses the same list for cover, so these must
## stand exactly where it says. (Ruins and debris of the list are placed by structures.gd.)
func _place_props() -> void:
	for p in world.map.get("props", []):
		if meshes.has(str(p.model)):
			place_prop(p)

func place_prop(p: Dictionary) -> Node3D:
	var g := Vector2(p.pos[0], p.pos[1]) if p.pos is Array else Vector2(p.pos)
	var kind := str(p.model)
	var birch := kind.begins_with("birch")
	var leafy := birch or kind.begins_with("oak") or kind.begins_with("sapling")
	var n := spawn(kind, world.cell_pos(g), float(p.scale), _leaf_tint(birch) if leafy else Color.WHITE)
	if n != null:
		n.rotation.y = float(p.yaw)
		trees.append([n, n.position, 4.0 if p.kind == "tree" else 0.5])
		world.biome.register(p, n)
	return n

## Drops a plant from the crater list (it is being removed by a conversion).
func forget(n: Variant) -> void:
	for i in range(trees.size() - 1, -1, -1):
		if trees[i][0] == n:
			trees.remove_at(i)
			return

func take_cell(i: int) -> Array:
	var out: Array = _by_cell.get(i, [])
	_by_cell.erase(i)
	for n in out: forget(n)
	return out

const PROP_MODELS := ["oak_a", "oak_b", "oak_c", "birch_a", "birch_b", "dead_a", "dead_b", "rock_a", "rock_b", "rock_c", "log_a", "stump_a"]
const SLAG := {"slag_a": ["rock_a", Vector3(1.05, 3.0, 1.1)], "slag_b": ["rock_b", Vector3(1.1, 2.1, 0.95)], "slag_c": ["rock_c", Vector3(0.9, 2.9, 1.25)], "slag_d": ["rock_d", Vector3(1.2, 1.5, 1.2)]}
const OAKS := ["oak_a", "oak_b", "oak_c"]
const BUSHES := ["bush_a", "bush_b", "bush_c"]

func _scatter() -> void:
	for cz in world.map_h:
		for cx in world.map_w:
			scatter_cell(cx, cz)

## The same ground as GameMap.stronghold_ground: nothing stands in or right behind a stronghold.
func by_stronghold(cx: int, cz: int) -> bool:
	for sc in world.map.get("strongholds", []):
		var d: Vector2i = Vector2i(cx, cz) - Vector2i(sc)
		if maxi(absi(d.x), absi(d.y)) <= 2: return true
		for k in range(1, 4):
			if maxi(absi(d.x + k), absi(d.y + k)) <= 1: return true
	return false

## Plants and stones of one cell for the land it belongs to now. The same seed, cell and land always give the same result.
func scatter_cell(cx: int, cz: int) -> Array:
	var cs: float = world.cell
	var k: int = world.kind_cell(cx, cz)
	var dark: bool = world.biome.concord_cell(cx, cz)
	rng.seed = hash([int(world.map.get("seed", 1234)), cx, cz, dark])
	var made: Array = []
	var add := func(models: Array, s0: float, s1: float, tint: Color, radius: float) -> void:
		var p := Vector3((cx + rng.randf()) * cs, 0, (cz + rng.randf()) * cs)
		var n := _add_tree(models[rng.randi() % models.size()], p, rng.randf_range(s0, s1), tint, radius)
		if n != null: made.append(n)
	if by_stronghold(cx, cz):
		return made
	if dark:
		match k:
			world.K.MOUNTAIN:
				for i in 2:
					if rng.randf() < 0.55: add.call(["slag_a", "slag_c", "slag_c"], 0.8, 1.7, Color.WHITE, 0.5)
			world.K.GRASS, world.K.MUD, world.K.FOREST, world.K.RUINS:
				for i in 3:
					if rng.randf() < 0.10: add.call(["slag_d"], 0.6, 1.5, Color.WHITE, 0.4)
				if not _from_props:
					if rng.randf() < 0.05: add.call(["slag_a", "slag_b"], 0.7, 1.3, Color.WHITE, 0.5)
					if rng.randf() < 0.012: add.call(["dead_a", "dead_b"], 0.7, 1.0, Color.WHITE, 2.5)
	else:
		match k:
			world.K.FOREST:
				for i in 2:
					if rng.randf() < 0.62:
						if rng.randf() < 0.28: add.call(["birch_a", "birch_b"], 0.8, 1.2, _leaf_tint(true), 3.0)
						else: add.call(OAKS, 0.75, 1.2, _leaf_tint(false), 4.0)
				if rng.randf() < 0.5: add.call(BUSHES, 0.8, 1.4, _leaf_tint(false), 1.0)
				if rng.randf() < 0.25: add.call(["sapling_a"], 0.7, 1.2, _leaf_tint(false), 1.5)
				if rng.randf() < 0.06: add.call(["log_a"], 0.8, 1.2, Color.WHITE, 0.5)
				if rng.randf() < 0.05: add.call(["stump_a"], 0.8, 1.3, Color.WHITE, 0.5)
			world.K.GRASS:
				# open country (user): trees and bushes stand in the few woods
				if rng.randf() < (0.05 if _near(cx, cz, world.K.WATER, 2) else 0.004): add.call(BUSHES, 0.7, 1.3, _leaf_tint(false), 1.0)
				if rng.randf() < 0.03: add.call(["rock_a", "rock_b", "rock_d"], 0.6, 1.2, Color.WHITE, 0.5)
			world.K.MUD:
				if rng.randf() < 0.12: add.call(["rock_b", "rock_d"], 0.5, 1.0, Color.WHITE, 0.5)
				if rng.randf() < 0.02: add.call(["bush_c"], 0.6, 1.0, _leaf_tint(false), 1.0)
			world.K.MOUNTAIN:
				for i in 2:
					if rng.randf() < 0.5: add.call(["rock_a", "rock_b", "rock_c", "rock_c"], 0.7, 1.8, Color.WHITE, 0.5)
				if rng.randf() < 0.1: add.call(["bush_c"], 0.6, 1.0, _leaf_tint(false), 1.0)
			world.K.RUINS:
				if rng.randf() < 0.02: add.call(["bush_c"], 0.6, 1.1, _leaf_tint(false), 1.0)
	if not made.is_empty(): _by_cell[cz * world.map_w + cx] = made
	return made

func _near(cx: int, cz: int, kind: int, r: int) -> bool:
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if world.kind_cell(cx + dx, cz + dz) == kind:
				return true
	return false

func _tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for q in 3:
		var a := q * PI / 3.0 + 0.3
		var d := Vector3(cos(a), 0, sin(a)) * 0.42
		var n := Vector3(-sin(a), 0.4, cos(a)).normalized()
		var lean := Vector3(-sin(a), 0, cos(a)) * 0.16
		var cellv := q % 4
		var ox := (cellv % 2) * 0.5; var oy := (cellv / 2) * 0.5
		var v := [-d, d, d + Vector3(0, 0.62, 0) + lean, -d + Vector3(0, 0.62, 0) + lean]
		var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_normal(n)
			st.set_uv(Vector2(ox + uv[idx].x * 0.5, oy + uv[idx].y * 0.5))
			st.set_uv2(uv[idx])
			st.add_vertex(v[idx])
	var m := st.commit()
	m.surface_set_material(0, mat_grass)
	return m

## Tall grass grows where nobody mows or walks: beside trees, ruins and water. Open ground stays short, so soldiers' legs show.
func _grass_edge(cx: int, cz: int) -> bool:
	for k in [world.K.FOREST, world.K.WATER, world.K.RUINS, world.K.MOUNTAIN]:
		if _near(cx, cz, k, 1): return true
	return false

func _grass() -> void:
	var tuft := _tuft_mesh()
	var size: Vector2 = world.world_size()
	var nx := int(ceil(size.x / CHUNK)); var nz := int(ceil(size.y / CHUNK))
	var cs: float = world.cell
	for gz in nz:
		for gx in nx:
			var xf: Array = []
			var cols := PackedColorArray()
			var org := Vector3(gx * CHUNK, 0, gz * CHUNK)
			var c0x := int(org.x / cs); var c0z := int(org.z / cs)
			var ncell := int(CHUNK / cs)
			for cz in range(c0z, c0z + ncell):
				for cx in range(c0x, c0x + ncell):
					var k: int = world.kind_cell(cx, cz)
					var dens := 0.0
					match k:
						world.K.GRASS: dens = 6.5 if _grass_edge(cx, cz) else 3.2
						world.K.FOREST: dens = 3.0
						world.K.MUD: dens = 0.25
						world.K.RUINS: dens = 0.35
						world.K.MOUNTAIN: dens = 0.3
					if dens <= 0.0 or blocked.has(Vector2i(cx, cz)) and rng.randf() < 0.6:
						continue
					var count := int(dens * cs * cs * world.opts.grass)
					for i in count:
						var p := Vector3((cx + rng.randf()) * cs, 0, (cz + rng.randf()) * cs)
						var nrm: Vector3 = world.normal_at(p)
						if nrm.y < 0.82:
							continue
						p.y = world.ground_at(p) - 0.03
						var dry: float = world.dryness(p.x, p.z) if k == world.K.GRASS else 0.3
						var s := rng.randf_range(0.42, 0.75) * lerpf(0.9, 1.1, dry) * (0.8 if dens > 5.0 else (0.62 if k == world.K.FOREST else 0.72))
						var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.6, 0.95), s))
						xf.append(Transform3D(b, p - org))
						var g := Color(0.108, 0.104, 0.030).lerp(Color(0.195, 0.122, 0.037), dry)
						if k == world.K.FOREST: g = Color(0.088, 0.066, 0.036)      # dead grass on the forest floor
						var v := rng.randf_range(0.93, 1.07)
						cols.append(Color(g.r * v, g.g * v, g.b * v))
			if xf.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = tuft
			mm.instance_count = xf.size()
			for i in xf.size():
				mm.set_instance_transform(i, xf[i])
				mm.set_instance_custom_data(i, cols[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.position = org
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.custom_aabb = AABB(Vector3(0, -10, 0), Vector3(CHUNK, 40, CHUNK))
			add_child(mmi)
			grass_chunks[Vector2i(gx, gz)] = {"mmi": mmi, "xf": xf}
