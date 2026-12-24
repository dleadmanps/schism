extends Node
## Marks on the ground that never go away (owner: world): blood, oil, soot. One map-wide texture seen from above, read by the ground,
## the grass and the bridge (stains.gdshaderinc); a small compute shader stamps into it, so a mark costs nothing once it is there.
## World makes one per match, so every match starts clean. Marks in ground the player does not see wait until he sees it.
## The tunnels (pos.y < BELOW_Y) have a layer of their own, `below`: same script, smaller texture, made when the first mark falls there.

const SIZE := 8192             # texels per side: 3 cm on a 256 m map
const SIZE_BELOW := 4096       # 6 cm, about 50 MB
const TIME_SIZE := 2048
const BELOW_Y := -75.0
const KEY_BELOW := 2.0         # metres: marks down there wait in patches of this size
const LOOKS_BELOW := 12        # waiting patches asked for sight every 0.2 s
const PER_FRAME := 48
enum { BLOOD, OIL, SOOT, ERASE, SHRINK }
const SHAPES := ["blood0", "blood1", "blood2", "scorch", "scorch_line"]

const CODE := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rg8) uniform restrict image2D cover;
layout(set = 0, binding = 1, r16f) uniform image2D born;
layout(set = 0, binding = 2) uniform sampler2DArray shapes;
layout(set = 0, binding = 3, rg8) uniform restrict writeonly image2D half_cover;
layout(push_constant) uniform P { vec4 place; vec4 turn; vec4 more; ivec4 rect; } p;   // place: centre, size (m); turn: cos, sin, shape, strength; more: time, mode, texels per metre
void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(id, p.rect.zw))) return;
	ivec2 q = p.rect.xy + id;
	int mode = int(p.more.y);
	if (mode == 4) {
		imageStore(half_cover, q, 0.25 * (imageLoad(cover, q * 2) + imageLoad(cover, q * 2 + ivec2(1, 0)) + imageLoad(cover, q * 2 + ivec2(0, 1)) + imageLoad(cover, q * 2 + ivec2(1, 1))));
		return;
	}
	vec2 d = (vec2(q) + 0.5) / p.more.z - p.place.xy;
	int f = imageSize(cover).x / imageSize(born).x;
	vec4 c = imageLoad(cover, q);
	if (mode == 3) {        // torn up ground; what fell in the last two seconds came down after the blast
		float k = smoothstep(1.0, 0.75, length(d) / (p.place.z * 0.5)) * p.turn.w;
		if (p.more.x - imageLoad(born, q / f).r < 2.0) k = 0.0;
		imageStore(cover, q, c * (1.0 - k));
		return;
	}
	vec2 uv = vec2(dot(d, vec2(p.turn.x, -p.turn.y)), dot(d, vec2(p.turn.y, p.turn.x))) / p.place.zw + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) return;
	float a = textureLod(shapes, vec3(uv, p.turn.z), 0.0).r * p.turn.w;
	if (mode == 0) c.r = max(c.r, a); else c.g = max(c.g, a);
	imageStore(cover, q, c);
	if (mode < 2 && a > 0.25)
		for (int y = -1; y < 2; y++) for (int x = -1; x < 2; x++) imageStore(born, q / f + ivec2(x, y), vec4(p.more.x));
}
"""

var world: Node
var fx: Node
var game: Node               # set when the map belongs to a real match: whose eyes we look through
var overlay: ShaderMaterial
var overlay_below: ShaderMaterial      # the same for boards on a tunnel floor
var below: Node              # the tunnels' layer; null on that layer itself
var _upper: Node             # on the tunnels' layer: the surface's
var _n := SIZE
var _looked := {}            # tunnels: patch -> [ms, seen], sight along corridors is not free
var count := 0               # marks so far
var _size := Vector2(256, 256)
var _queue: Array = []       # PackedFloat32Array jobs, see _job()
var _hidden := {}            # cell index -> jobs waiting to be seen
var _pools: Array = []
var _mats: Array = []
var _rd: RenderingDevice
var _rids := {}
var _tex := Texture2DRD.new()
var _time_tex := Texture2DRD.new()
var _t := 0.0

func setup(w: Node, upper: Node = null) -> void:
	world = w
	_upper = upper
	fx = get_node_or_null("/root/Fx")
	_size = Vector2.ONE * maxf(w.map_w, w.map_h) * w.cell
	var n: Node = w.root
	while n != null and game == null:
		if n.get("factions") is Dictionary and n.get("view_faction") != null: game = n
		n = n.get_parent()
	overlay = ShaderMaterial.new()
	overlay.shader = load("res://scripts/fx/stain_overlay.gdshader")
	overlay.render_priority = -1
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or fx == null:
		_rd = null          # headless: nothing to draw on
	if upper != null:
		_n = SIZE_BELOW
		return              # _start_below() makes the textures
	below = get_script().new()
	below.name = "Below"
	add_child(below)
	below.setup(w, self)
	overlay_below = below.overlay
	if _rd == null:
		return
	var shapes: Array[PackedByteArray] = []
	for s in SHAPES:
		var img: Image = fx._tex[s].get_image()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGBA8)
		var src := img.get_data()
		var one := PackedByteArray()
		one.resize(128 * 128)
		for i in one.size(): one[i] = src[i * 4 + 3]
		shapes.append(one)
	RenderingServer.call_on_render_thread(_create.bind(shapes))

## Textures for the tunnels, at the first mark; shader and shapes are the surface's.
func _start_below() -> void:
	if _rids.is_empty():
		_rids.cover = RID()
		RenderingServer.call_on_render_thread(_create_below)

func _create_below() -> void:
	if _rd == null or _upper == null or not _upper._rids.has("set"):
		return
	for k in ["shader", "pipeline", "shapes", "sampler"]: _rids[k] = _upper._rids[k]
	_textures()

func _create(shapes: Array[PackedByteArray]) -> void:
	var src := RDShaderSource.new()
	src.source_compute = CODE
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("Stains: " + spirv.compile_error_compute)
		_rd = null
		return
	_rids.shader = _rd.shader_create_from_spirv(spirv)
	_rids.pipeline = _rd.compute_pipeline_create(_rids.shader)
	var sf := _format(128, RenderingDevice.DATA_FORMAT_R8_UNORM, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT, 1)
	sf.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	sf.array_layers = shapes.size()
	_rids.shapes = _rd.texture_create(sf, RDTextureView.new(), shapes)
	var ss := RDSamplerState.new()
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_rids.sampler = _rd.sampler_create(ss)
	_textures()

func _textures() -> void:
	var use := RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_rids.cover = _rd.texture_create(_format(_n, RenderingDevice.DATA_FORMAT_R8G8_UNORM, use, 2), RDTextureView.new())
	_rids.born = _rd.texture_create(_format(TIME_SIZE, RenderingDevice.DATA_FORMAT_R16_SFLOAT, use, 1), RDTextureView.new())
	_rd.texture_clear(_rids.cover, Color(0, 0, 0, 0), 0, 2, 0, 1)
	_rd.texture_clear(_rids.born, Color(-1000, 0, 0, 0), 0, 1, 0, 1)
	_rids.mip0 = _rd.texture_create_shared_from_slice(RDTextureView.new(), _rids.cover, 0, 0)
	_rids.mip1 = _rd.texture_create_shared_from_slice(RDTextureView.new(), _rids.cover, 0, 1)
	var us: Array[RDUniform] = []
	for i in 4:
		var u := RDUniform.new()
		u.binding = i
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE if i == 2 else RenderingDevice.UNIFORM_TYPE_IMAGE
		if i == 2: u.add_id(_rids.sampler)
		u.add_id(_rids[["mip0", "born", "shapes", "mip1"][i]])
		us.append(u)
	_rids.set = _rd.uniform_set_create(us, _rids.shader, 0)
	_ready_to_draw.call_deferred()

func _format(n: int, f: RenderingDevice.DataFormat, use: int, mips: int) -> RDTextureFormat:
	var t := RDTextureFormat.new()
	t.width = n; t.height = n
	t.format = f
	t.usage_bits = use
	t.mipmaps = mips
	return t

func _ready_to_draw() -> void:
	_tex.texture_rd_rid = _rids.cover
	_time_tex.texture_rd_rid = _rids.born
	for m in _mats: _bind(m)
	_bind(overlay)

## Lets a material (ShaderMaterial or Terrain3DMaterial) read the marks; its shader includes stains.gdshaderinc.
## in_tunnels: the marks on the tunnel floors instead of those on the surface.
func bind(mat: Object, in_tunnels := false) -> void:
	if in_tunnels and below != null:
		below.bind(mat)
		return
	_mats.append(mat)
	if _tex.texture_rd_rid.is_valid(): _bind(mat)

func _set_param(mat: Object, k: StringName, v: Variant) -> void:
	mat.call(&"set_shader_parameter" if mat is ShaderMaterial else &"set_shader_param", k, v)

func _bind(mat: Object) -> void:
	_set_param(mat, &"stain_tex", _tex)
	_set_param(mat, &"stain_time_tex", _time_tex)
	_set_param(mat, &"stain_size", _size)
	_set_param(mat, &"stain_dry", Vector2(fx.DRY_START, fx.DRY_TIME))
	_set_param(mat, &"stain_on", true)

# ------------------------------------------------------------------ marks

func mark(kind: int, shape: String, pos: Vector3, size: Vector2, yaw: float, strength := 1.0) -> void:
	if _rd == null: return
	if pos.y < BELOW_Y and below != null:
		below.mark(kind, shape, pos, size, yaw, strength)
		return
	if _upper != null: _start_below()
	elif kind < SOOT and _in_water(pos): return
	count += 1
	_add(pos, _job(kind, SHAPES.find(shape), pos, size, yaw, strength))

## A pool that spreads to `size` metres over `secs`.
func pool(kind: int, shape: String, pos: Vector3, size: float, yaw: float, secs: float) -> void:
	if _rd == null: return
	if pos.y < BELOW_Y and below != null:
		below.pool(kind, shape, pos, size, yaw, secs)
		return
	if _upper != null: _start_below()
	elif _in_water(pos): return
	count += 1
	if _seen(_cell(pos), pos):
		_pools.append([kind, SHAPES.find(shape), pos, size, yaw, secs, 0.0])
	else:
		_add(pos, _job(kind, SHAPES.find(shape), pos, Vector2(size, size), yaw, 1.0))

## The ground here was torn up (crater, foxhole; below: a cave-in).
func erase(pos: Vector3, radius: float) -> void:
	if _rd == null: return
	if pos.y < BELOW_Y and below != null:
		below.erase(pos, radius)
	elif _upper != null:
		if _rids.is_empty(): return      # no mark down there yet
		var at := Vector2(pos.x, pos.z)
		for i in _hidden.keys():         # the earth takes those nobody has seen, too
			_hidden[i] = _hidden[i].filter(func(j: PackedFloat32Array) -> bool: return Vector2(j[0], j[1]).distance_to(at) > radius)
			if _hidden[i].is_empty(): _hidden.erase(i)
		_pools = _pools.filter(func(p: Array) -> bool: return Vector2(p[2].x, p[2].z).distance_to(at) > radius)
		_queue.append(_job(ERASE, 0, pos, Vector2.ONE * radius * 2.0, 0.0, 1.0))
	else:
		_add(pos, _job(ERASE, 0, pos, Vector2.ONE * radius * 2.0, 0.0, 1.0))

## false: nothing draws the tunnels' layer yet, so marks down there have to be decals.
func takes(pos: Vector3) -> bool:
	return pos.y >= BELOW_Y or below == null or not below._mats.is_empty()

func _in_water(pos: Vector3) -> bool:
	return world.ground_at(pos) < world.water_y - 0.15 and not world._decks.has(Vector2i(int(floor(pos.x / world.cell)), int(floor(pos.z / world.cell))))

func _cell(pos: Vector3) -> int:
	if _upper != null:
		return int(pos.z / KEY_BELOW) * 1024 + int(pos.x / KEY_BELOW)
	return clampi(int(pos.z / world.cell), 0, world.map_h - 1) * world.map_w + clampi(int(pos.x / world.cell), 0, world.map_w - 1)

func _seen(i: int, at: Vector3) -> bool:
	if game == null or str(game.view_faction) == "" or not game.factions.has(game.view_faction):
		return true
	if _upper != null:
		var tn: Variant = game.get("tunnels")
		if tn == null or not tn.has_method("sees_floor"): return true
		var t := Time.get_ticks_msec()
		if not _looked.has(i) or t - _looked[i][0] > 200:
			_looked[i] = [t, tn.sees_floor(game.view_faction, Vector2(at.x, at.z) / world.cell - Vector2(0.5, 0.5))]
		return _looked[i][1]
	return game.factions[game.view_faction].vis[i] != 0

func _add(pos: Vector3, job: PackedFloat32Array) -> void:
	var i := _cell(pos)
	if _hidden.has(i): _hidden[i].append(job)         # keeps the order: a crater wipes only what was there before
	elif _seen(i, pos): _queue.append(job)
	else: _hidden[i] = [job]

func _job(kind: int, shape: int, pos: Vector3, size: Vector2, yaw: float, strength: float) -> PackedFloat32Array:
	return PackedFloat32Array([pos.x, pos.z, size.x, size.y, cos(yaw), sin(yaw), shape, strength, fx.now(), kind, _n / _size.x, 0.0])

func _process(dt: float) -> void:
	if _rd == null or not _tex.texture_rd_rid.is_valid():
		return
	_t += dt
	if _t >= 0.2:
		for p in _pools:
			p[6] += _t
			var k := 1.0 - pow(1.0 - clampf(p[6] / p[5], 0.0, 1.0), 3.0)
			_add(p[2], _job(p[0], p[1], p[2], Vector2.ONE * lerpf(0.4, p[3], k), p[4], 1.0))
		_pools = _pools.filter(func(p: Array) -> bool: return p[6] < p[5])
		_t = 0.0
		var wait: Array = _hidden.keys()
		if _upper != null and wait.size() > LOOKS_BELOW:      # in turns: those asked go to the end of the line
			wait = wait.slice(0, LOOKS_BELOW)
		for i in wait:
			var jobs: Array = _hidden[i]
			_hidden.erase(i)
			if _seen(i, Vector3(jobs[0][0], 0.0, jobs[0][1])): _queue.append_array(jobs)
			else: _hidden[i] = jobs
		for m in _mats: _set_param(m, &"stain_now", fx.now())
		_set_param(overlay, &"stain_now", fx.now())
	if not _queue.is_empty():
		var some := _queue.slice(0, PER_FRAME)
		_queue = _queue.slice(PER_FRAME)
		RenderingServer.call_on_render_thread(_stamp.bind(some))

func _stamp(jobs: Array) -> void:
	if not _rids.has("set"):
		return
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _rids.pipeline)
	_rd.compute_list_bind_uniform_set(list, _rids.set, 0)
	for pass_i in 2:             # all marks, then the half-size copy for far zoom under them
		for j: PackedFloat32Array in jobs:
			var f: float = j[10]
			var r := Vector2(j[2], j[3]).length() * 0.5 if j[9] != ERASE else j[2] * 0.5
			var a := Vector2i(((Vector2(j[0], j[1]) - Vector2(r, r)) * f).floor()).clamp(Vector2i.ZERO, Vector2i(_n, _n))
			var b := Vector2i(((Vector2(j[0], j[1]) + Vector2(r, r)) * f).ceil()).clamp(Vector2i.ZERO, Vector2i(_n, _n))
			var c := j
			if pass_i == 1:
				a = a / 2; b = (b + Vector2i.ONE) / 2
				c = j.duplicate(); c[9] = SHRINK
			var s := b - a
			if s.x <= 0 or s.y <= 0:
				continue
			var bytes := c.to_byte_array()
			bytes.append_array(PackedInt32Array([a.x, a.y, s.x, s.y]).to_byte_array())
			_rd.compute_list_set_push_constant(list, bytes, bytes.size())
			_rd.compute_list_dispatch(list, (s.x + 7) / 8, (s.y + 7) / 8, 1)
			if pass_i == 0: _rd.compute_list_add_barrier(list)
		_rd.compute_list_add_barrier(list)
	_rd.compute_list_end()

func _exit_tree() -> void:
	if _rd == null:
		return
	for m in _mats + [overlay]:
		if is_instance_valid(m): _set_param(m, &"stain_on", false)
	_tex.texture_rd_rid = RID()
	_time_tex.texture_rd_rid = RID()
	var rd := _rd
	var r := _rids
	if _upper != null:             # these belong to the surface's layer, which goes after this one
		for k in ["shader", "pipeline", "shapes", "sampler"]: r.erase(k)
	_rids = {}
	_rd = null
	RenderingServer.call_on_render_thread(func() -> void:
		for k in ["set", "mip0", "mip1", "cover", "born", "shapes", "sampler", "pipeline", "shader"]:
			if r.has(k) and r[k].is_valid(): rd.free_rid(r[k]))
