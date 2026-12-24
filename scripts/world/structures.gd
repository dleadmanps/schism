extends Node3D
## Buildings, ruins, bridge, barricades and trench furniture (owner: world). Models: tools/blender/world_structures.py

const DIR := "res://assets/env/struct/"
const TEXD := "res://assets/env/tex/"
const NodeScript := preload("res://scripts/world/structure_node.gd")
const StrongholdScript := preload("res://scripts/world/stronghold_node.gd")
const TurretScript := preload("res://scripts/world/turret_node.gd")
const BuildingMotion := preload("res://scripts/art/building_motion.gd")
# slot name -> [texture set, tint, roughness scale, metallic, two-sided]
const MATS := {
	"planks": ["Planks021", Color(0.62, 0.54, 0.45), 1.0, 0.0, false],
	"planks_dark": ["Planks037A", Color(0.85, 0.8, 0.75), 1.0, 0.0, false],
	"rust": ["Metal022", Color(0.9, 0.82, 0.75), 1.0, 0.3, false],
	"roof": ["CorrugatedSteel005", Color(0.72, 0.56, 0.47), 1.0, 0.25, true],
	"panel": ["Metal055B", Color(0.56, 0.59, 0.58), 1.0, 0.15, false],
	"steel": ["Metal055B", Color(0.36, 0.38, 0.4), 1.0, 0.5, false],
	"concrete": ["Concrete034", Color(0.72, 0.71, 0.69), 1.0, 0.0, false],
	"brick": ["Bricks097", Color(0.88, 0.82, 0.78), 1.0, 0.0, false],
	"sandbag": ["Fabric030", Color(0.39, 0.325, 0.235), 1.0, 0.0, false],
	"moss": ["Ground106", Color(0.36, 0.37, 0.24), 1.0, 0.0, false],
	"oldconc": ["Concrete034", Color(0.50, 0.485, 0.445), 1.0, 0.0, false],     # stronghold and barrier: weathered, stains are in the vertex colours
	"banner": ["Fabric030", Color(1.0, 0.22, 0.12), 1.0, 0.0, true],
	"canvas": ["Fabric030", Color(0.62, 0.66, 0.40), 1.0, 0.0, true],
	"rock": ["Rock030", Color(1.0, 1.0, 1.0), 1.0, 0.0, false],
	"bark": ["Bark014", Color(0.75, 0.68, 0.6), 1.0, 0.0, false],
	"dirt": ["Ground106", Color(0.9, 0.82, 0.72), 1.0, 0.0, false],
	# Concord land: dark, metallic
	"dmetal": ["Metal022", Color(0.40, 0.40, 0.43), 1.0, 0.6, false],
	"dplate": ["Metal055B", Color(0.40, 0.44, 0.48), 0.9, 0.5, false],
	"bconc": ["Concrete034", Color(0.36, 0.37, 0.40), 1.0, 0.0, false],
	"slag": ["Rock030", Color(0.30, 0.29, 0.31), 0.9, 0.0, false],
	"solar": ["SolarPanel003", Color(1, 1, 1), 0.5, 0.6, false],
	"char": ["Planks037A", Color(0.13, 0.12, 0.11), 1.0, 0.0, false],
}

var world: Node
var _mats := {}
var _scenes := {}
var _by_cell := {}           # cell index -> roadside pieces, swapped when the cell changes land
var rng := RandomNumberGenerator.new()

func build(w: Node) -> void:
	world = w
	rng.seed = int(w.map.get("seed", 99)) + 5
	_ruins()
	_bridges()
	_features()
	_roadside()

# ------------------------------------------------------------------ public

func make(id: String) -> Node3D:
	var n: Node3D
	id = {"ub_barricade": "barricade_ub", "cc_barricade": "barricade_cc"}.get(id, id)
	var path := DIR + id + ".glb"
	if not _scenes.has(id):
		_scenes[id] = load(path) if ResourceLoader.exists(path) else null
	if _scenes[id] != null:
		n = _scenes[id].instantiate()
	else:
		n = Node3D.new()
		var mi := MeshInstance3D.new()
		var b := BoxMesh.new(); b.size = Vector3(3, 2.5, 3)
		mi.mesh = b; mi.position.y = 1.25; mi.name = "main"
		n.add_child(mi)
	n.set_script(StrongholdScript if id == "stronghold" and _scenes[id] != null else (TurretScript if id in ["ub_turret", "cc_turret", "ub_gun", "cc_gun"] else NodeScript))
	n.id = id
	n.name = id
	var glows: Array = []
	var parts: Array = n.find_children("*", "MeshInstance3D", true, false)
	n.parts = parts
	for c in parts:
		if c.mesh != null:
			for s in c.mesh.get_surface_count():
				var m: Material = c.mesh.surface_get_material(s)
				var nm := str(m.resource_name) if m != null else ""
				if nm == "char" and id.begins_with("barr"): nm = "planks_dark" if id.begins_with("barr_ub") else "bconc"      # shot down, not burnt
				if nm == "concrete" and id.begins_with("cc_"): nm = "oldconc"      # grey yards like the barriers; plain concrete glares white on the dark land
				if nm in ["dplate", "panel"] and (id.begins_with("wall_cc") or n is TurretScript): nm = "armour"
				var mat := material(nm)
				if nm == "glow" or nm == "crystal" or nm == "lamp":
					mat = mat.duplicate()
					glows.append([mat, mat.emission_energy_multiplier, "concord" if nm == "glow" else "unbound"])
				c.set_surface_override_material(s, mat)
			if "glow" in str(c.name) and (id.begins_with("wall_") or n is TurretScript): c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if (id == "bridge" or id == "duckboard") and world != null and is_instance_valid(world.stains):
				c.material_overlay = world.stains.overlay
	n._glow_mats = glows
	if n.has_method("ready_parts"): n.ready_parts()
	n.set_state("idle")
	if id == "ub_farm" or id == "cc_datacenter":
		BuildingMotion.attach(n)         # turning parts, lights, crops, smoke (units builder)
	return n

func material(slot: String) -> Material:
	if _mats.has(slot):
		return _mats[slot]
	if slot == "flag":
		var fl := ShaderMaterial.new()
		fl.shader = load("res://scripts/world/flag.gdshader")
		fl.set_shader_parameter("weave", _t("Fabric030_nrm.jpg"))
		_mats[slot] = fl
		return fl
	if slot == "armour":              # dark plate, but dull: long sloped tops would throw the sun into the camera
		var am: StandardMaterial3D = material("dplate").duplicate()
		am.albedo_color = Color(0.30, 0.34, 0.40); am.metallic = 0.6; am.roughness_texture = null; am.roughness = 0.72
		_mats[slot] = am
		return am
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = not (slot in ["glow", "crystal", "hot", "lamp"])     # per-board brightness and grime baked in Blender
	if slot == "glow":
		m.albedo_color = Color(0.1, 0.5, 0.55)
		m.emission_enabled = true; m.emission = Color(0.25, 0.95, 1.0); m.emission_energy_multiplier = 4.0
	elif slot == "crystal":
		m.albedo_color = Color(0.35, 0.85, 0.75)
		m.roughness = 0.08; m.metallic = 0.1
		m.emission_enabled = true; m.emission = Color(0.3, 1.0, 0.8); m.emission_energy_multiplier = 1.6
		m.rim_enabled = true; m.rim = 0.8
	elif slot == "hot":
		m.albedo_color = Color(0.5, 0.12, 0.03)
		m.emission_enabled = true; m.emission = Color(1.0, 0.32, 0.08); m.emission_energy_multiplier = 3.0
	elif slot == "lamp":
		m.albedo_color = Color(0.6, 0.4, 0.2)
		m.emission_enabled = true; m.emission = Color(1.0, 0.62, 0.25); m.emission_energy_multiplier = 7.0
	elif slot == "cable":
		m.albedo_color = Color(0.05, 0.05, 0.055); m.roughness = 0.6
	elif slot == "dark":
		m.albedo_color = Color(0.02, 0.02, 0.02); m.roughness = 1.0
	elif MATS.has(slot):
		var d: Array = MATS[slot]
		var set_name: String = d[0]
		m.albedo_texture = _t(set_name + "_col.jpg")
		m.albedo_color = d[1]
		m.normal_enabled = true
		m.normal_texture = _t(set_name + "_nrm.jpg")
		m.normal_scale = 1.3
		m.roughness_texture = _t(set_name + "_rgh.jpg")
		m.roughness = d[2]
		m.metallic = d[3]
		var mt := _t(set_name + "_mtl.jpg")
		if mt != null and d[3] > 0.0:
			m.metallic_texture = mt; m.metallic = 1.0
		var ao := _t(set_name + "_ao.jpg")
		if ao != null:
			m.ao_enabled = true; m.ao_texture = ao; m.ao_light_affect = 0.3
		var hg := _t(set_name + "_hgt.jpg")
		if hg != null and slot in ["brick", "planks", "planks_dark", "rock", "concrete"]:
			# parallax occlusion: depth on bricks, planks and rock
			m.heightmap_enabled = true; m.heightmap_texture = hg
			m.heightmap_deep_parallax = true; m.heightmap_scale = 2.5
			m.heightmap_min_layers = 6; m.heightmap_max_layers = 16
		if slot == "sandbag":            # the cloth's colour map sparkles at this distance: weave only, colour from the bag
			m.albedo_texture = null; m.roughness_texture = null; m.ao_enabled = false; m.normal_scale = 0.2
		if d[4]:
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	else:
		m.albedo_color = Color(0.5, 0.5, 0.5)
	_mats[slot] = m
	return m

## The one mesh of a small model, for a MultiMesh.
func mesh_of(id: String) -> Mesh:
	if not _meshes.has(id):
		var n := make(id)
		_meshes[id] = n.parts[0].mesh
		n.free()
	return _meshes[id]

# ---- ruins and heaps: they lie there until the match ends or something new is built on the spot
var _meshes := {}
var _fallen: Array = []      # [node, position, radius (m)]
var _unseen: Array = []      # [node, game, cell]: fell where nobody looked, shown when the cell is seen
var _watch: Timer

func keep_fallen(n: Node3D, pos: Vector3, radius: float) -> void:
	_fallen.append([n, pos, radius])

func clear_fallen(pos: Vector3, radius: float) -> void:
	for i in range(_fallen.size() - 1, -1, -1):
		var f: Array = _fallen[i]
		if not is_instance_valid(f[0]):
			_fallen.remove_at(i)
		elif Vector2(f[1].x - pos.x, f[1].z - pos.z).length() < f[2] + radius:
			f[0].queue_free()
			_fallen.remove_at(i)

func show_when_seen(n: Node3D, game: Node, c: Vector2i) -> void:
	n.visible = false
	_unseen.append([n, game, c])
	if _watch == null:
		_watch = Timer.new()
		_watch.wait_time = 0.4
		_watch.timeout.connect(_look_for_unseen)
		add_child(_watch)
	_watch.start()

func _look_for_unseen() -> void:
	for i in range(_unseen.size() - 1, -1, -1):
		var q: Array = _unseen[i]
		if not is_instance_valid(q[0]) or not is_instance_valid(q[1]):
			_unseen.remove_at(i)
		elif q[1].view_faction == "" or q[1].factions[q[1].view_faction].vis[q[1].map.idx(q[2])] != 0:
			q[0].visible = true
			_unseen.remove_at(i)
	if _unseen.is_empty(): _watch.stop()

## Places a structure on the ground at a world position (y is taken from the terrain).
func place(id: String, pos: Vector3, yaw := 0.0, y_off := 0.0) -> Node3D:
	var n := make(id)
	pos.y = world.ground_at(pos) + y_off
	n.position = pos
	n.rotation.y = yaw
	add_child(n)
	return n

# ------------------------------------------------------------------ build

func _t(n: String) -> Texture2D:
	return load(TEXD + n) if ResourceLoader.exists(TEXD + n) else null

func place_prop(q: Dictionary) -> Node3D:
	if not ResourceLoader.exists(DIR + str(q.model) + ".glb"):
		return null
	var g := Vector2(q.pos[0], q.pos[1]) if q.pos is Array else Vector2(q.pos)
	var at: Vector3 = world.cell_pos(g)
	var n := place(str(q.model), at, float(q.yaw), -0.05 if q.kind == "ruin" else 0.0)
	n.scale = Vector3.ONE * float(q.scale)
	if q.kind == "ruin" and world.veg != null: world.veg.clear_area(at, 4.0, false)
	world.biome.register(q, n)
	return n

func take_cell(i: int) -> Array:
	var out: Array = _by_cell.get(i, [])
	_by_cell.erase(i)
	return out

func _ruins() -> void:
	if world.map.has("props"):
		# the simulation uses the same list for cover: place exactly what it says
		for q in world.map.props:
			if not world.veg.meshes.has(str(q.model)):
				place_prop(q)
		return
	var names := ["ruin_a", "ruin_b", "ruin_c"]
	var taken := {}
	for cz in world.map_h:
		for cx in world.map_w:
			if world.kind_cell(cx, cz) != world.K.RUINS or taken.has(Vector2i(cx, cz)):
				continue
			# one ruin per 2x2 block of ruin cells
			if world.kind_cell(cx + 1, cz) == world.K.RUINS and world.kind_cell(cx, cz + 1) == world.K.RUINS and rng.randf() < 0.75:
				for d in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
					taken[Vector2i(cx, cz) + d] = true
				var p := Vector3((cx + 1) * world.cell, 0, (cz + 1) * world.cell)
				place(names[rng.randi() % 3], p, (rng.randi() % 4) * PI * 0.5 + rng.randf_range(-0.08, 0.08), -0.05)
				if world.veg != null: world.veg.clear_area(p, 4.0, false)
			elif rng.randf() < 0.18:
				place("hedgehog" if rng.randf() < 0.5 else "supplies", world.cell_pos(Vector2(cx, cz)), rng.randf() * TAU)

## One straight bridge per group of bridge cells, from bank to bank in line with the road, wide enough to cover the
## cells even where the road crosses diagonally in steps.
func _bridges() -> void:
	var done := {}
	for cz in world.map_h:
		for cx in world.map_w:
			var first := Vector2i(cx, cz)
			if done.has(first) or world.kind_cell(cx, cz) != world.K.BRIDGE:
				continue
			var cells: Array = [first]
			done[first] = true
			var banks: Array = []
			var i := 0
			while i < cells.size():
				for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var c: Vector2i = cells[i] + d
					var k: int = world.kind_cell(c.x, c.y)
					if k == world.K.BRIDGE and not done.has(c):
						done[c] = true
						cells.append(c)
					elif k == world.K.ROAD and not banks.has(c):
						banks.append(c)
				i += 1
			if banks.size() < 2:
				continue
			var ea: Vector2i = banks[0]; var eb: Vector2i = banks[1]
			for p in banks:
				for q in banks:
					if Vector2(p - q).length() > Vector2(ea - eb).length(): ea = p; eb = q
			var a := _bank_point(ea, cells); var b := _bank_point(eb, cells)
			var dir := (b - a).normalized()
			a += dir * 0.35; b -= dir * 0.35
			var length: float = a.distance_to(b) * world.cell
			var y := maxf(maxf(world.ground_at(world.cell_pos(a - Vector2(0.5, 0.5))), world.ground_at(world.cell_pos(b - Vector2(0.5, 0.5)))), world.water_y + 0.9) + 0.08
			var spans := maxi(1, roundi(length / 4.0))
			for s in spans:
				var g: Vector2 = a.lerp(b, (s + 0.5) / spans) * world.cell
				var n := make("bridge")
				n.position = Vector3(g.x, y, g.y)
				n.rotation.y = -dir.angle()
				n.scale = Vector3(length / spans / 4.0 * 1.01, 1, 1.35)
				add_child(n)
			for c in cells: world._decks[c] = y + 0.05

## Where the road meets the bridge, in cells: between the bank cell and the next road cell, on the middle of a stepped road.
func _bank_point(c: Vector2i, bridge: Array) -> Vector2:
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = c + d
		if world.kind_cell(n.x, n.y) == world.K.ROAD and not bridge.has(n):
			return Vector2(c + n) * 0.5 + Vector2(0.5, 0.5)
	return Vector2(c) + Vector2(0.5, 0.5)

func _features() -> void:
	for f in world.map.get("features", []):
		var typ := str(f.get("type", f.get("kind", "")))
		if typ == "barricade" and not world.map.has("barricades"):
			var c = f.get("cell", Vector2i.ZERO)
			var fac := str(f.get("faction", "ub"))
			var yaw := float(f.get("yaw", 0.0))
			if not f.has("yaw"):
				# stand across the road if there is one
				var road_x: bool = world.kind_cell(c.x - 1, c.y) == world.K.ROAD or world.kind_cell(c.x + 1, c.y) == world.K.ROAD
				yaw = PI * 0.5 if road_x else 0.0
			place("barricade_cc" if fac.begins_with("cc") or fac.begins_with("con") else "barricade_ub", world.cell_pos(Vector2(c.x, c.y)), yaw)
		elif typ == "trench" and f.has("_path"):
			_furnish_trench(f["_path"])
		elif typ == "foxhole":
			_furnish_cell(Vector2i(f.get("cell", Vector2i.ZERO)))

var _furn := {}              # foxhole cell -> its bags and boards
var _trench_bits: Array = []        # [node, position, least distance to a centre line it can stand at]

## Called when a foxhole has been dug: furnishes it and its neighbours again, and clears what now stands in an opening.
func furnish_foxhole(c: Vector2i) -> void:
	clear_fallen((Vector3(c.x, 0, c.y) + Vector3(0.5, 0, 0.5)) * float(world.cell), 0.5)
	for i in range(_trench_bits.size() - 1, -1, -1):
		var b: Array = _trench_bits[i]
		if not is_instance_valid(b[0]):
			_trench_bits.remove_at(i)
		elif world.dug_dist(b[1]) < b[2]:
			b[0].queue_free()
			_trench_bits.remove_at(i)
	_furnish_cell(c)
	for d in world.DIRS8:
		if world._dug.get(c + d, 0) == 1: _furnish_cell(c + d)

func _furnish_cell(c: Vector2i) -> void:
	for n in _furn.get(c, []):
		if is_instance_valid(n): n.queue_free()
	var made: Array = []
	var r := RandomNumberGenerator.new()
	r.seed = hash([c.x, c.y, "fox"])
	var p := (Vector2(c) + Vector2(0.5, 0.5)) * float(world.cell)
	var links: Array = world.dug_links(c)
	var spots: Array = []            # [ground point, yaw]
	if links.is_empty():
		for i in 2:
			var a := r.randf() * TAU
			spots.append([p + Vector2(cos(a), sin(a)) * 1.75, -a + PI * 0.5])
	for l in links:
		var dir := Vector2(world.DIRS8[l])
		var reach: float = dir.length() * world.cell * 0.5
		dir = dir.normalized()
		var side := Vector2(-dir.y, dir.x)
		var yaw := -dir.angle()
		var m := p + dir * reach * 0.55
		for s in [-1.0, 1.0]:
			if r.randf() < 0.8: spots.append([m + side * s * 1.55, yaw + (0.0 if s > 0 else PI)])
		var b := _bit("duckboard", m, yaw + r.randf_range(-0.05, 0.05), 0.0)
		if b != null: made.append(b)
	if links.size() == 1:          # rounded head of the line
		var back := -Vector2(world.DIRS8[links[0]]).normalized()
		spots.append([p + back * 1.6, -back.angle() + PI * 0.5])
	for q in spots:
		if world.dug_dist(Vector3(q[0].x, 0, q[0].y)) > world.TRENCH_HALF + 0.55:      # not in an opening
			var n := _bit("sandbag_row", q[0], q[1] + r.randf_range(-0.07, 0.07), -0.06)
			if n != null: made.append(n)
	_furn[c] = made

func _bit(id: String, g: Vector2, yaw: float, dy: float) -> Node3D:
	if not ResourceLoader.exists(DIR + id + ".glb"):
		return null
	var at := Vector3(g.x, 0, g.y)
	at.y = world.ground_at(at)
	return place(id, at, yaw, dy)

func _furnish_trench(path: Array) -> void:
	var acc := 0.0
	var next := 1.0
	var k := 0
	var half: float = world.TRENCH_HALF
	var length := 0.0
	for i in path.size() - 1:
		length += (path[i + 1] - path[i]).length()
	for i in path.size() - 1:
		var a: Vector2 = path[i]; var b: Vector2 = path[i + 1]
		var seg := (b - a).length()
		if seg < 0.001:
			continue
		var t := (b - a) / seg
		while next <= acc + seg:
			var p2 := a + t * (next - acc)
			var n := Vector2(-t.y, t.x)
			var yaw := atan2(-t.y, t.x)
			var centre := Vector3(p2.x, 0, p2.y)
			var floor_y: float = world.ground_at(centre)
			for side in [-1.0, 1.0]:
				var wp: Vector3 = centre + Vector3(n.x, 0, n.y) * side * (half + 0.05)
				if (k + (0 if side < 0 else 2)) % 5 != 4:      # a gap here and there: bare earth shows through
					_put("trench_revet", Vector3(wp.x, floor_y - 0.02, wp.z), yaw + (0.0 if side > 0 else PI), half * 0.85)
				if (k + (0 if side < 0 else 3)) % 4 != 3:
					var sp: Vector3 = centre + Vector3(n.x, 0, n.y) * side * (half + 0.72)
					var r := place("sandbag_row", sp, yaw + (0.0 if side > 0 else PI) + rng.randf_range(-0.06, 0.06), -0.06)
					r.name = "bags"
					_trench_bits.append([r, sp, half + 0.45])
			_put("duckboard", Vector3(centre.x, floor_y + 0.0, centre.z), yaw + rng.randf_range(-0.05, 0.05))
			if k % 6 == 3 and next > 2.5 and next < length - 2.5:
				_put("trench_roof", Vector3(centre.x, floor_y, centre.z), yaw)
			elif k % 3 == 1:
				_put("trench_beam", Vector3(centre.x, floor_y, centre.z), yaw)
			if k % 5 == 2:
				place("supplies", centre + Vector3(n.x, 0, n.y) * (half + 2.0) * (1.0 if k % 2 else -1.0), rng.randf() * TAU)
			next += 2.0
			k += 1
		acc += seg

func _put(id: String, pos: Vector3, yaw: float, room := -1.0) -> void:
	if not ResourceLoader.exists(DIR + id + ".glb"):
		return
	var n := make(id)
	n.position = pos
	n.rotation.y = yaw
	add_child(n)
	if room >= 0.0: _trench_bits.append([n, pos, room])

func _roadside() -> void:
	for cz in world.map_h:
		for cx in world.map_w:
			dress_cell(cx, cz)

## Low technical litter on Concord ground, no cover and no collision: half-buried pipe runs, small vents and masts.
func _tech_litter(cx: int, cz: int) -> Array:
	if world.veg.by_stronghold(cx, cz) or not world.biome.concord_cell(cx, cz) or not world.kind_cell(cx, cz) in [world.K.GRASS, world.K.MUD, world.K.RUINS]:
		return []
	var r := RandomNumberGenerator.new()
	r.seed = hash([cx, cz, int(world.map.get("seed", 7)), "litter"])
	var roll := r.randf()
	if roll > 0.075:
		return []
	var id := "ct_conduit" if roll < 0.04 else ("ct_vent" if roll < 0.06 else "ct_mast")
	var p: Vector3 = world.cell_pos(Vector2(cx + r.randf_range(-0.3, 0.3), cz + r.randf_range(-0.3, 0.3)))
	if not ResourceLoader.exists(DIR + id + ".glb") or world.normal_at(p).y < 0.9:
		return []
	var n := place(id, p, (r.randi() % 4) * PI * 0.5 + 0.2, -0.12 if id != "ct_mast" else 0.0)
	n.scale = Vector3.ONE * (r.randf_range(0.42, 0.55) if id != "ct_mast" else r.randf_range(0.6, 0.85))
	_by_cell[cz * world.map_w + cx] = [n]
	return [n]

## Roadside pieces of one cell: telegraph poles and fences on Unbound land, antenna masts on Concord land.
func dress_cell(cx: int, cz: int) -> Array:
	if world.kind_cell(cx, cz) != world.K.ROAD:
		return _tech_litter(cx, cz)
	var dark: bool = world.biome.concord_cell(cx, cz)
	var made: Array = []
	var along_x: bool = world.kind_cell(cx + 1, cz) == world.K.ROAD
	var mid := Vector3((cx + 0.5) * world.cell, 0, (cz + 0.5) * world.cell)
	var yaw := 0.0 if along_x else PI * 0.5
	if (cx + cz * 3) % 7 == 0:
		var p: Vector3 = mid + (Vector3(0, 0, -0.75) if along_x else Vector3(-0.75, 0, 0)) * world.cell
		if world.kind_at(p) != world.K.ROAD and world.kind_at(p) != world.K.WATER:
			made.append(place("ct_mast" if dark and ResourceLoader.exists(DIR + "ct_mast.glb") else "pole", p, yaw))
	elif (cx * 5 + cz) % 23 == 0 and not dark:
		var p2: Vector3 = mid + (Vector3(0, 0, 0.8) if along_x else Vector3(0.8, 0, 0)) * world.cell
		if world.kind_at(p2) == world.K.GRASS:
			made.append(place("fence", p2, yaw))
	if not made.is_empty(): _by_cell[cz * world.map_w + cx] = made
	return made
