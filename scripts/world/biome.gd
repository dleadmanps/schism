extends Node
## The two lands (owner: world): keeps the land mask the shaders read, places the props of both lands and
## animates conversions. A conversion costs one 64 x 64 texture upload per frame while cells are changing;
## the terrain's own maps are never touched.
const UNBOUND := 1
const CONCORD := 2
const CELL_SECS := 8.0       # one cell's ground change; plants and props take about as long

var world: Node
var w := 64
var h := 64
var land: PackedByteArray          # owner per cell as given: 0 neutral, 1 Unbound, 2 Concord
var look: PackedByteArray          # as drawn: neutral cells copy the nearest owned cell
var _near: PackedInt32Array        # neutral cell -> nearest owned cell index
var _followers := {}               # owned cell index -> neutral cells that copy it
var _img: Image
var _tex: ImageTexture
var _noise: ImageTexture
var _px: PackedByteArray
var _anims := {}                   # cell index -> [seconds, from, to]
var _props := {}                   # key -> node
var _moves: Array = []             # animated nodes: dictionaries, see _grow() / _wither()

func setup(wd: Node) -> void:
	world = wd
	w = world.map_w; h = world.map_h
	land = PackedByteArray(); land.resize(w * h); land.fill(UNBOUND)
	var src = world.map.get("biome", null)
	if src != null and src.size() == w * h:
		for i in w * h: land[i] = int(src[i])
	_fill_neutral()
	_px = PackedByteArray(); _px.resize(w * h * 4)
	for i in w * h:
		_px[i * 4] = 255 if look[i] == CONCORD else 0
		_px[i * 4 + 3] = 255
	for c in world.map.get("craters", []):
		var ci := _idx(int(c[0]), int(c[1])) if c is Array else _idx(int(c.x), int(c.y))
		if ci >= 0: _px[ci * 4 + 3] = 0
	_img = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, _px)
	_tex = ImageTexture.create_from_image(_img)
	var r := RandomNumberGenerator.new()
	r.seed = 90210
	var nb := PackedByteArray()
	nb.resize(256 * 256 * 4)
	for i in 256 * 64: nb.encode_u32(i * 16, r.randi()); nb.encode_u32(i * 16 + 4, r.randi()); nb.encode_u32(i * 16 + 8, r.randi()); nb.encode_u32(i * 16 + 12, r.randi())
	_noise = ImageTexture.create_from_image(Image.create_from_data(256, 256, false, Image.FORMAT_RGBA8, nb))

## Hands the mask to a ShaderMaterial (grass) or a Terrain3DMaterial.
func bind(mat: Object) -> void:
	var p: Vector2 = Vector2(w, h) * float(world.cell)
	mat.call("set_shader_parameter" if mat is ShaderMaterial else "set_shader_param", &"biome_tex", _tex)
	mat.call("set_shader_parameter" if mat is ShaderMaterial else "set_shader_param", &"biome_size", p)
	mat.call("set_shader_parameter" if mat is ShaderMaterial else "set_shader_param", &"biome_cell", float(world.cell))
	mat.call("set_shader_parameter" if mat is ShaderMaterial else "set_shader_param", &"bio_noise_tex", _noise)
	world.stains.bind(mat)

func concord_at(pos: Vector3) -> bool:
	var i := _idx(int(floor(pos.x / world.cell)), int(floor(pos.z / world.cell)))
	return i >= 0 and look[i] == CONCORD

func concord_cell(cx: int, cz: int) -> bool:
	var i := _idx(cx, cz)
	return i >= 0 and look[i] == CONCORD

func _idx(cx: int, cz: int) -> int:
	return cz * w + cx if cx >= 0 and cz >= 0 and cx < w and cz < h else -1

func _fill_neutral() -> void:
	look = land.duplicate()
	_near = PackedInt32Array(); _near.resize(w * h); _near.fill(-1)
	_followers.clear()
	var q: Array = []
	for i in w * h:
		if land[i] != 0:
			_near[i] = i; q.append(i)
	var head := 0
	while head < q.size():
		var i: int = q[head]; head += 1
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var j := _idx(i % w + d.x, i / w + d.y)
			if j >= 0 and _near[j] < 0:
				_near[j] = _near[i]; look[j] = land[_near[i]]; q.append(j)
				if not _followers.has(_near[i]): _followers[_near[i]] = []
				_followers[_near[i]].append(j)

## Patches the generated Terrain3D shader: the Concord ground is blended in at the end of fragment().
func patch_terrain(mat: Object) -> void:
	mat.set("shader_override_enabled", true)
	var sh: Shader = mat.get("shader_override")
	var code: String = sh.code if sh != null else ""
	var at := code.rfind("}")
	if at < 0 or not code.contains("void fragment()") or not code.contains("texture_ids"):
		push_warning("World: terrain shader not patched, Concord land keeps the default ground")
		mat.set("shader_override_enabled", false)
		return
	code = code.substr(0, at) + FileAccess.get_file_as_string("res://scripts/world/biome_terrain.txt") + "}\n"
	# the land is known before the material lookups: inside Concord land only one of the four corners is still sampled
	var cut := "	// 6 - 12 lookups, 6 - 18 if dual scale texture\n	if (bilerp) {"
	var head := "	// Struct to accumulate all texture data."
	if not code.contains(cut) or not code.contains(head):
		push_warning("World: Terrain3D shader changed, Concord ground not patched in")
		mat.set("shader_override_enabled", false)
		return
	code = code.replace(cut, "	if (bilerp && bk < 0.995) {").replace(head, """	vec2 bp = v_vertex.xz;
	vec3 bm = bio_raw(bp);
	bool bio_near = bm.r + bm.g > 0.002;
	float bv = bio_near ? bio_val(bm.r, bp) : 0.0;
	float bk = smoothstep(0.45, 0.95, bv);
""" + head)
	code = code.replace("// Varyings & Types", FileAccess.get_file_as_string("res://scripts/world/biome.gdshaderinc") + FileAccess.get_file_as_string("res://scripts/fx/stains.gdshaderinc") + "\n// Varyings & Types")
	var ns := Shader.new()
	ns.code = code
	mat.set("shader_override", ns)
	bind(mat)

# ------------------------------------------------------------------ props of the map description

func key(p: Dictionary) -> String:
	return "%s|%.2f|%.2f" % [p.model, p.pos[0] if p.pos is Array else p.pos.x, p.pos[1] if p.pos is Array else p.pos.y]

func register(p: Dictionary, n: Node3D) -> void:
	_props[key(p)] = n

func _spawn(p: Dictionary) -> Node3D:
	return world.veg.place_prop(p) if world.veg.meshes.has(str(p.model)) else world.structures.place_prop(p)

# ------------------------------------------------------------------ conversion

func convert(cells: Array, faction: String, added: Array, removed: Array, craters: Array) -> void:
	var to := CONCORD if faction == "concord" else UNBOUND
	var all: Array = []
	for c in cells:
		var i := _idx(int(c[0]), int(c[1])) if c is Array else _idx(int(c.x), int(c.y))
		if i < 0:
			continue
		land[i] = to
		if look[i] != to: all.append(i)
		for j in _followers.get(i, []):
			if look[j] != to: all.append(j)
	for i in all:
		look[i] = to
		_anims[i] = [0.0, _px[i * 4] / 255.0, 1.0 if to == CONCORD else 0.0]
	for c in craters:
		var ci := _idx(int(c[0]), int(c[1])) if c is Array else _idx(int(c.x), int(c.y))
		if ci >= 0: _px[ci * 4 + 3] = 0
	for p in removed:
		var k := key(p)
		var n = _props.get(k)
		_props.erase(k)
		if n != null and is_instance_valid(n):
			world.veg.forget(n)
			_wither(n, str(p.kind))
	for p in added:
		var n := _spawn(p)
		if n != null:
			_grow(n, str(p.kind), randf_range(4.5, 6.0))
	for i in all:
		for n in world.veg.take_cell(i) + world.structures.take_cell(i):
			if is_instance_valid(n): _wither(n, "plant" if n is MeshInstance3D else "debris")
		for n in world.veg.scatter_cell(i % w, i / w) + world.structures.dress_cell(i % w, i / w):
			_grow(n, "plant" if n is MeshInstance3D else "debris", randf_range(4.0, 6.5))
	set_process(true)

func _height_of(n: Node3D) -> float:
	var top := 1.0
	for m in ([n] if n is MeshInstance3D else []) + n.find_children("*", "MeshInstance3D", true, false):
		if m.mesh != null: top = maxf(top, m.mesh.get_aabb().end.y * n.scale.y)
	return top

func _grow(n: Node3D, kind: String, delay: float) -> void:
	var plant := kind == "tree" or kind == "plant"
	_moves.append({"n": n, "t": -delay, "dur": 2.6 if plant else 1.9, "mode": 0 if plant else 1, "pos": n.position,
		"scale": n.scale, "rot": n.basis.orthonormalized(), "h": _height_of(n) + 0.3, "puff": false})
	_pose(_moves[-1], 0.0)

func _wither(n: Node3D, kind: String) -> void:
	var plant := kind == "tree" or kind == "plant"
	var a := randf() * TAU
	_moves.append({"n": n, "t": -randf_range(0.3, 1.8), "dur": 4.5 if plant else 3.0, "mode": 2 if plant else 3, "pos": n.position,
		"scale": n.scale, "rot": n.basis.orthonormalized(), "h": _height_of(n) + 0.3, "axis": Vector3(cos(a), 0, sin(a)), "puff": false,
		"tint": n.get_instance_shader_parameter(&"tint") if n is MeshInstance3D else null})

func _pose(m: Dictionary, k: float) -> void:
	var n: Node3D = m.n
	match m.mode:
		0:      # plant grows out of the ground
			var s: float = 1.0 - pow(1.0 - k, 3.0)
			n.basis = m.rot * Basis.from_scale(m.scale * maxf(0.02, s))
		1:      # metal or rock rises
			var e := 1.0 - pow(1.0 - k, 2.5)
			n.position = m.pos - Vector3.UP * m.h * (1.0 - e) + Vector3(sin(k * 70.0), 0, cos(k * 61.0)) * 0.025 * (1.0 - k)
		2:      # leaves burn, the trunk falls and sinks
			if n is MeshInstance3D:
				n.set_instance_shader_parameter(&"burn", smoothstep(0.0, 0.4, k))
				n.set_instance_shader_parameter(&"wither", smoothstep(0.15, 0.55, k))
			var f := clampf((k - 0.4) / 0.35, 0.0, 1.0)
			n.basis = Basis(m.axis, f * f * 1.45) * m.rot * Basis.from_scale(m.scale)
			n.position = m.pos - Vector3.UP * smoothstep(0.78, 1.0, k) * minf(m.h, 1.6)
		3:      # metal tilts and goes down
			n.basis = Basis(m.axis, k * k * 0.5) * m.rot * Basis.from_scale(m.scale)
			n.position = m.pos - Vector3.UP * m.h * k * k

func _process(dt: float) -> void:
	if _anims.is_empty() and _moves.is_empty():
		set_process(false)
		return
	if not _anims.is_empty():
		for i in _anims.keys():
			var a: Array = _anims[i]
			a[0] += dt
			var k: float = minf(1.0, a[0] / CELL_SECS)
			_px[i * 4] = int(255.0 * lerpf(a[1], a[2], smoothstep(0.0, 1.0, k)))
			_px[i * 4 + 1] = int(255.0 * sin(k * PI)) if k < 1.0 else 0
			_px[i * 4 + 2] = int(255.0 * a[2])
			if k >= 1.0: _anims.erase(i)
		_img.set_data(w, h, false, Image.FORMAT_RGBA8, _px)
		_tex.update(_img)
	var fx := get_node_or_null("/root/Fx")
	var i := _moves.size() - 1
	while i >= 0:
		var m: Dictionary = _moves[i]
		m.t += dt
		if not is_instance_valid(m.n):
			_moves.remove_at(i)
		elif m.t > 0.0:
			var k: float = minf(1.0, m.t / m.dur)
			_pose(m, k)
			if not m.puff and m.h > 0.9 and (m.mode == 1 or m.mode == 3 or (m.mode == 2 and k > 0.74)):
				m.puff = true
				if fx != null: fx.dig(m.pos)
				if fx != null and m.mode == 3: fx.impact(m.pos + Vector3.UP * 0.8, "metal")
			if k >= 1.0:
				if m.mode >= 2: m.n.queue_free()
				_moves.remove_at(i)
		i -= 1
