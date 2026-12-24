extends Node
## Icon portraits rendered at runtime from the real models: an offscreen SubViewport with its own small
## World3D, the game's 3/4 camera angle, a sun light and a transparent background. Each Art.unit(id, 0)
## and World.building(id) is rendered once into a 128 x 128 ImageTexture and cached, so icons always
## match the current art. `get_tex(key)` returns null until (or unless) a portrait exists; callers then
## draw a silhouette instead.

const FxP = preload("res://scripts/core/fxp.gd")
const SIZE := 128
const RENDER := 320            # rendered large, then cropped to the figure

var tex := {}                 # key -> ImageTexture
var done := false
var _vp: SubViewport
var _cam: Camera3D
var _holder: Node3D

func get_tex(key: String) -> Variant:
	return tex.get(key)

func _setup() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(RENDER, RENDER)
	_vp.own_world_3d = true
	_vp.world_3d = World3D.new()
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.85, 0.88, 1.0)
	env.ambient_light_energy = 1.3
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.rotation_degrees = Vector3(-35.264, 45.0, 0.0)
	_cam.environment = env
	_cam.near = 0.5
	_cam.far = 400.0
	_vp.add_child(_cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -20.0, 0.0)
	sun.light_energy = 2.6
	sun.light_color = Color(1.0, 0.96, 0.88)
	_vp.add_child(sun)
	_holder = Node3D.new()
	_vp.add_child(_holder)

func _bounds(n: Node, acc: Array) -> void:
	if n is VisualInstance3D and n.visible and not (n is Light3D) and not (n is GPUParticles3D) and not (n is CPUParticles3D):
		var bb: AABB = n.global_transform * n.get_aabb()
		if bb.size.length() > 0.001 and bb.size.length() < 200.0:
			acc.append(bb)
	for ch in n.get_children():
		_bounds(ch, acc)

## Square crop around what was actually drawn. Standing figures are cropped to the upper body, so a man
## fills his button as well as a jeep does.
func _crop(img: Image) -> Image:
	var used := img.get_used_rect()
	if used.size.x < 4 or used.size.y < 4:
		return img
	var side := float(maxi(used.size.x, used.size.y))
	var top := float(used.position.y) + (used.size.y - side) * 0.5
	if used.size.y > used.size.x * 1.7:
		side = maxf(used.size.x * 1.25, used.size.y * 0.62)
		top = used.position.y
	side *= 1.08
	var cx := used.position.x + used.size.x * 0.5
	var n := int(ceil(side))
	var out := Image.create(n, n, false, img.get_format())
	out.blit_rect(img, Rect2i(int(cx - side * 0.5), int(top - side * 0.03), n, n), Vector2i.ZERO)
	out.resize(SIZE, SIZE, Image.INTERPOLATE_LANCZOS)
	return out

## jobs: [[key, "unit" | "building", id, action (optional)]]. Renders them one after another over a few frames.
func build(jobs: Array) -> void:
	if _vp == null:
		_setup()
	for job in jobs:
		var key: String = job[0]
		if tex.has(key):
			continue
		var m: Variant = null
		if job[1] == "unit":
			if FxP.art("has_unit", [job[2]]) != false:
				m = FxP.art("unit", [job[2], 0])
		else:
			m = FxP.world("building", [job[2]])
		if not (m is Node3D):
			continue
		_holder.add_child(m)
		if m.has_method("play"):
			m.call("play", str(job[3]) if job.size() > 3 else "idle")
		elif m.has_method("set_state"):
			m.call("set_state", "idle")
		for i in 2:
			if not is_inside_tree():
				return           # the match was restarted meanwhile
			await get_tree().process_frame
		if not is_instance_valid(m):
			continue
		var boxes: Array = []
		_bounds(m, boxes)
		if boxes.is_empty():
			m.queue_free()
			continue
		var bb: AABB = boxes[0]
		for b in boxes:
			bb = bb.merge(b)
		var ctr := bb.get_center()
		var bx := _cam.global_transform.basis
		var half_w := 0.0
		var half_h := 0.0
		for i in 8:
			var d := bb.get_endpoint(i) - ctr
			half_w = maxf(half_w, absf(d.dot(bx.x)))
			half_h = maxf(half_h, absf(d.dot(bx.y)))
		_cam.size = maxf(0.6, maxf(half_w, half_h) * 2.0 * 1.12)
		_cam.position = ctr + bx.z * 150.0
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var img: Image = _vp.get_texture().get_image()
		if img != null and not img.is_empty():
			tex[key] = ImageTexture.create_from_image(_crop(img))
		m.queue_free()
		await get_tree().process_frame
	done = true
