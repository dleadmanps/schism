extends Node
## Life of the economy buildings (owner: units). Added by structures.gd make() to ub_farm and cc_datacenter.
## Turning parts (spin_y_*, spin_z_*), flickering lights (blink_*), swaying crops, smoke or steam. All of it follows the
## building's `state`: only "idle" runs; "inactive" stops and darkens; build and destroyed hide what does not belong.

const TEXD := "res://assets/env/tex/"
const SMOKE := {
	# id: [positions, colour, particle size, rise speed]
	"ub_farm": [[Vector3(-4.3, 4.2, -4.2)], Color(0.55, 0.53, 0.5, 0.30), 0.55, 0.9],
	"cc_datacenter": [[Vector3(-4.2, 4.3, -5.2), Vector3(-3.3, 4.3, -5.2)], Color(0.75, 0.83, 0.9, 0.20), 0.8, 1.1],
}
const CLOTH := {"teal": Color(0.10, 0.42, 0.42), "ochre": Color(0.80, 0.48, 0.12)}

static var _mats := {}

var b: Node3D
var _state := ""
var _spin := 0.0
var _spinners := []          # [node, axis, speed]
var _blinks := []
var _crops: MeshInstance3D
var _smoke := []
var _t := 0.0


static func attach(building: Node3D) -> void:
	var m = new()
	m.b = building
	m.name = "motion"
	m._setup()
	building.add_child(m)


func _setup() -> void:
	_t = randf() * 10.0
	for c: MeshInstance3D in b.find_children("*", "MeshInstance3D", true, false):
		var n := str(c.name)
		if n.begins_with("spin_"):
			_spinners.append([c, Vector3.UP if n[5] == "y" else Vector3.BACK, (5.5 + 0.7 * (_spinners.size() % 3)) if n[5] == "y" else -1.1])
		elif n.begins_with("blink"):
			_blinks.append(c)
		elif n == "crops":
			_crops = c
		for s in c.mesh.get_surface_count():
			var src: Material = c.mesh.surface_get_material(s)
			var own := _material(str(src.resource_name) if src != null else "")
			if own != null:
				c.set_surface_override_material(s, own)
	var d: Array = SMOKE.get(b.id, [[], Color.WHITE, 1.0, 1.0])
	for at: Vector3 in d[0]:
		_smoke.append(_plume(at, d[1], d[2], d[3]))
	_apply(str(b.state))


func _process(dt: float) -> void:
	if _state != b.state:
		_apply(str(b.state))
	if _state == "destroyed" or not b.is_visible_in_tree():
		return
	_t += dt
	_spin = move_toward(_spin, 1.0 if _running() else 0.0, dt * 0.5)
	if _spin > 0.0:
		for s in _spinners:
			s[0].rotate_object_local(s[1], s[2] * _spin * dt)
	if _running():
		for i in _blinks.size():
			# irregular but cheap: two square waves of different length for each bank of lights
			_blinks[i].visible = fmod(_t * (0.9 + 0.37 * i), 1.0) > 0.22 or fmod(_t * (2.3 + 0.5 * i), 1.0) > 0.6


func _running() -> bool:
	return not _state in ["build", "construct", "inactive", "destroyed", "shatter", "collapsed"]


func _apply(s: String) -> void:
	_state = s
	var dead := s in ["destroyed", "shatter", "collapsed"]
	var half := s in ["build", "construct"]
	for q in _spinners:
		q[0].visible = not dead and not half
	for q in _blinks:
		q.visible = _running()
	if _crops != null:
		_crops.visible = not dead and not half
		_crops.set_instance_shader_parameter("sway", 1.0 if _running() else 0.25)
	for p in _smoke:
		p.emitting = _running()


static func _material(slot: String) -> Material:
	if _mats.has(slot):
		return _mats[slot]
	var out: Material = null
	if slot == "crop" or slot == "grain":
		var sm := ShaderMaterial.new()
		var sh: Shader = _mats.get("_crop_shader")
		if sh == null:
			sh = Shader.new()
			sh.code = """shader_type spatial;
render_mode cull_disabled;
uniform vec3 low : source_color;
uniform vec3 high : source_color;
instance uniform float sway = 1.0;
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = clamp((VERTEX.y - 0.25) * 1.1, 0.0, 1.0);
	float gust = 0.6 + 0.4 * sin(TIME * 0.5 + w.x * 0.15);
	VERTEX.x += sin(TIME * 1.9 + w.x * 0.8 + w.z * 0.5) * 0.16 * h * sway * gust;
	VERTEX.z += cos(TIME * 1.4 + w.z * 0.9) * 0.09 * h * sway;
	NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.65));
	UV2 = vec2(h, 0.0);
}
void fragment() {
	ALBEDO = mix(low, high, UV2.x) * COLOR.rgb;
	ROUGHNESS = 0.8;
	BACKLIGHT = ALBEDO * 0.35;
}
"""
			_mats["_crop_shader"] = sh
		sm.shader = sh
		sm.set_shader_parameter("low", Color(0.16, 0.27, 0.07) if slot == "crop" else Color(0.50, 0.38, 0.14))
		sm.set_shader_parameter("high", Color(0.42, 0.62, 0.17) if slot == "crop" else Color(0.92, 0.70, 0.27))
		out = sm
	elif slot == "water":
		var w := StandardMaterial3D.new()
		w.albedo_color = Color(0.10, 0.14, 0.12)
		w.roughness = 0.06
		w.metallic_specular = 0.8
		out = w
	elif slot == "straw" or CLOTH.has(slot):
		var m := StandardMaterial3D.new()
		var t := "Planks021" if slot == "straw" else "Fabric030"
		m.vertex_color_use_as_albedo = true
		m.albedo_texture = load(TEXD + t + "_col.jpg")
		m.normal_enabled = true
		m.normal_texture = load(TEXD + t + "_nrm.jpg")
		m.albedo_color = CLOTH.get(slot, Color(1.25, 0.98, 0.5))
		m.roughness = 0.95
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		out = m
	_mats[slot] = out
	return out


func _plume(at: Vector3, col: Color, size: float, speed: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 9
	p.lifetime = 3.6
	p.preprocess = 3.0
	p.position = at
	p.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 7, 6))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0.25, 1, 0.1)
	pm.spread = 9.0
	pm.initial_velocity_min = speed * 0.7
	pm.initial_velocity_max = speed
	pm.gravity = Vector3(0.12, 0.05, 0.04)
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	var sc := CurveTexture.new()
	sc.curve = Curve.new()
	sc.curve.max_value = 3.0
	sc.curve.add_point(Vector2(0, 0.5))
	sc.curve.add_point(Vector2(1, 2.6))
	pm.scale_curve = sc
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.15, 1.0])
	g.colors = PackedColorArray([Color(col, 0.0), col, Color(col, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.roughness = 1.0
	var rt := GradientTexture2D.new()
	rt.fill = GradientTexture2D.FILL_RADIAL
	rt.fill_from = Vector2(0.5, 0.5)
	rt.fill_to = Vector2(1.0, 0.5)
	var rg := Gradient.new()
	rg.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0)])
	rt.gradient = rg
	m.albedo_texture = rt
	q.material = m
	p.draw_pass_1 = q
	b.add_child(p)
	return p
