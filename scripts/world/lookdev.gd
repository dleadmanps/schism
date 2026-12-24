extends Node3D
## Look-development scene: builds the test map with World, fixed ortho camera, keys to pan/zoom and fire Fx.
## Screenshot mode:  godot --path . scenes/world/lookdev.tscn -- --shot=shots/x.png [--at=x,z] [--size=38]
##                   [--fx=name] [--wait=frames]
var dressing: RefCounted
var gmap: Node3D
var multi: Array = []      # --multi=name@x,z,size[,fx,seconds];...  one build, several screenshots into shots/
var bench := false
var pending_opts := {}
var _t0 := 0
var cam: Camera3D
var svp: SubViewport
var stage: Node3D
var world: Node
var fx: Node
var focus := Vector3(112, 0, 142)
var use_game_map := true
var size := 38.0
var shot := ""
var wait := 40
var fx_demo := ""
var frame := 0
const ZOOMS := [19.0, 26.0, 38.0, 54.0, 76.0]

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="): shot = a.substr(7)
		elif a.begins_with("--at="):
			var p := a.substr(5).split(",")
			focus = Vector3(float(p[0]), 0, float(p[1]))
		elif a.begins_with("--size="): size = float(a.substr(7))
		elif a.begins_with("--fx="): fx_demo = a.substr(5)
		elif a.begins_with("--wait="): wait = int(a.substr(7))
		elif a.begins_with("--multi="): multi = Array(a.substr(8).split(";"))
		elif a == "--bench": bench = true
		elif a.begins_with("--opt="):
			var kv := a.substr(6).split(":")
			pending_opts[kv[0]] = str_to_var(kv[1])
		elif a == "--testmap": use_game_map = false; focus = Vector3(96, 0, 132)
	world = get_node_or_null("/root/World")
	if world == null:
		world = load("res://scripts/world/world.gd").new()
		world.name = "World"
		get_tree().root.add_child.call_deferred(world)
	fx = get_node_or_null("/root/Fx")
	if fx == null and ResourceLoader.exists("res://scripts/fx/fx.gd"):
		fx = load("res://scripts/fx/fx.gd").new()
		fx.name = "Fx"
		get_tree().root.add_child.call_deferred(fx)
	await get_tree().process_frame
	# fixed 1920x1080 scene viewport (the window may be any size), shown stretched
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	stage = Node3D.new()
	svp.add_child(stage)
	var tr := TextureRect.new()
	tr.texture = svp.get_texture()
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cl := CanvasLayer.new(); add_child(cl); cl.add_child(tr)
	var md: Dictionary = world.test_map()
	if use_game_map and FileAccess.file_exists("res://data/map_skirmish.json"):
		gmap = load("res://scripts/map/game_map.gd").new()      # the live generator: biome, craters, props
		gmap.generate(20261222)
		md = gmap.describe()
	for k in pending_opts: world.opts[k] = pending_opts[k]
	world.build(md, stage)
	cam = Camera3D.new()
	stage.add_child(cam)
	cam.current = true
	_apply_cam()
	if fx != null and fx.has_method("set_layer"):
		fx.set_layer(stage)
	if has_node("/root/World") and ResourceLoader.exists("res://scripts/world/lookdev_dressing.gd"):
		dressing = load("res://scripts/world/lookdev_dressing.gd").new()
		dressing.dress(stage, world, fx, fx_demo, focus)

	if not multi.is_empty():
		_run_multi()

## Turns the land around a point, a few cells every 0.25 s from the near side, like several workers would.
func _convert(faction: String, at: Vector3) -> void:
	var want := 2 if faction == "concord" else 1
	var c0 := Vector2i(int(at.x / 4.0), int(at.z / 4.0))
	var list: Array = []
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			var c := c0 + Vector2i(dx, dy)
			if Vector2(dx, dy).length() < 7.2 and gmap.in_bounds(c) and gmap.biome[gmap.idx(c)] != 0 and gmap.biome[gmap.idx(c)] != want: list.append(c)
	list.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a.x - a.y > b.x - b.y) if want == 2 else (a.x - a.y < b.x - b.y))
	while not list.is_empty():
		var some: Array = list.slice(0, 4)
		list = list.slice(4)
		var ch: Dictionary = gmap.convert_cells(some, faction)
		world.set_biome(some, faction, ch.added, ch.removed, ch.get("craters", []))
		await get_tree().create_timer(0.25).timeout

func _run_multi() -> void:
	await get_tree().create_timer(1.5).timeout
	for m in multi:
		var kv: PackedStringArray = m.split("@")
		var f := kv[1].split(",")
		focus = Vector3(float(f[0]), 0, float(f[1])); size = float(f[2])
		_apply_cam()
		await get_tree().create_timer(0.4).timeout
		if f.size() > 3:
			if f[3] == "toconcord" or f[3] == "tounbound": _convert(f[3].substr(2), focus)
			elif f[3] != "": dressing.play_demo(stage, fx, f[3], focus)
			await get_tree().create_timer(float(f[4])).timeout
		await RenderingServer.frame_post_draw
		svp.get_texture().get_image().save_png("res://shots/%s.png" % kv[0])
		print("saved ", kv[0])
	get_tree().quit()

func _apply_cam() -> void:
	focus.y = world.ground_at(focus)
	world.setup_camera(cam, focus, size)

func _process(dt: float) -> void:
	frame += 1
	if cam == null:
		return
	if bench and frame == wait - 60:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		_t0 = Time.get_ticks_usec()
	if bench and frame == wait:
		var ms := (Time.get_ticks_usec() - _t0) / 60000.0
		print("BENCH %.2f ms/frame (%.0f fps), draw calls %d, primitives %d" % [ms, 1000.0 / ms,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)])
	if shot != "":
		if frame == wait:
			var img := svp.get_texture().get_image()
			img.save_png(shot)
			print("saved ", shot)
			get_tree().quit()
		return
	var v := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT): v.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT): v.x += 1
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP): v.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN): v.y += 1
	if v != Vector2.ZERO:
		var r := cam.transform.basis.x; r.y = 0
		var f := cam.transform.basis.z; f.y = 0
		focus += (r.normalized() * v.x + f.normalized() * v.y) * size * 0.8 * dt
		_apply_cam()

func _unhandled_input(ev: InputEvent) -> void:
	if cam == null:
		return
	if ev is InputEventMouseButton and ev.pressed:
		var zi := ZOOMS.find(size)
		if zi < 0: zi = 2
		if ev.button_index == MOUSE_BUTTON_WHEEL_UP: size = ZOOMS[maxi(0, zi - 1)]; _apply_cam()
		elif ev.button_index == MOUSE_BUTTON_WHEEL_DOWN: size = ZOOMS[mini(ZOOMS.size() - 1, zi + 1)]; _apply_cam()
		elif fx != null and (ev.button_index == MOUSE_BUTTON_LEFT or ev.button_index == MOUSE_BUTTON_RIGHT):
			var p := ground_under(ev.position)
			if ev.button_index == MOUSE_BUTTON_LEFT: fx.explosion(p, 1.0 if not ev.shift_pressed else 2.0)
			else: fx.smoke(p, 1.0)
	elif ev is InputEventKey and ev.pressed and fx != null:
		var p := ground_under(get_viewport().get_mouse_position())
		var q := p + Vector3(-18, 0, 6); q.y = world.ground_at(q) + 1.4
		match ev.keycode:
			KEY_1: fx.tracer(q, p + Vector3(0, 1.2, 0)); fx.muzzle(q, (p - q).normalized(), "rifle")
			KEY_2: fx.laser(q, p + Vector3(0, 1.0, 0), 1.0)
			KEY_3: fx.blood_hit(p + Vector3(0, 1.2, 0), Vector3(1, 0, 0))
			KEY_4: fx.gore_death(p, Vector3(1, 0, 0), null)
			KEY_5: fx.orbital_strike(p)
			KEY_6: fx.napalm(p + Vector3(-14, 0, 0), p + Vector3(14, 0, 0))
			KEY_7: fx.kamikaze_blast(p, false)
			KEY_8: fx.hex(p)
			KEY_9: fx.crystal_shatter(p)
			KEY_0: fx.cave_in(p)

func ground_under(mp: Vector2) -> Vector3:
	if cam == null:
		return focus
	var ws := Vector2(get_viewport().get_visible_rect().size)
	var sc := minf(ws.x / 1920.0, ws.y / 1080.0)
	mp = (mp - (ws - Vector2(1920, 1080) * sc) * 0.5) / sc
	var o := cam.project_ray_origin(mp)
	var d := cam.project_ray_normal(mp)
	if world.terrain != null:
		var hit: Vector3 = world.terrain.get_intersection(o, d, false)
		if hit.z < 3.0e38 and not is_nan(hit.x):
			return hit
	var t := -o.y / d.y
	return o + d * t
