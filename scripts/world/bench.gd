extends Node3D
## Performance bench (owner: world). Fixed 1920x1080 SubViewport, skirmish map, scripted deterministic battle.
## Run: timeout 300 godot --path . --resolution 1920x1080 scenes/world/bench.tscn -- [--plan=static,battle,cost] [--units=40] [--size=38] [--opt=k:v] [--shots=dir]
## Per line: wall ms mean / median / p95 / worst, viewport CPU and GPU ms, draw calls, primitives.
var world: Node
var fx: Node
var svp: SubViewport
var stage: Node3D
var cam: Camera3D
var focus := Vector3(112, 0, 142)
var size := 38.0
var units := 40
var gmap: Node3D
var plans := ["static", "battle"]
var shots := ""
var battle := false
var mute := {}              # event kinds switched off
var rng := RandomNumberGenerator.new()
var _acc := {}
var _models: Array = []
var _bt := 0.0

func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	world = get_node("/root/World"); fx = get_node("/root/Fx")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--plan="): plans = Array(a.substr(7).split(","))
		elif a.begins_with("--units="): units = int(a.substr(8))
		elif a.begins_with("--size="): size = float(a.substr(7))
		elif a.begins_with("--at="): focus = Vector3(float(a.substr(5).split(",")[0]), 0, float(a.substr(5).split(",")[1]))
		elif a.begins_with("--shots="): shots = a.substr(8)
		elif a.begins_with("--opt="):
			var kv := a.substr(6).split(":")
			world.opts[kv[0]] = str_to_var(kv[1])
	await get_tree().process_frame
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	var tr := TextureRect.new()
	tr.texture = svp.get_texture(); tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	add_child(tr)
	stage = Node3D.new(); svp.add_child(stage)
	gmap = load("res://scripts/map/game_map.gd").new()
	gmap.generate(20261222)
	world.build(gmap.describe(), stage)
	cam = Camera3D.new(); stage.add_child(cam); cam.current = true
	focus.y = world.ground_at(focus)
	world.setup_camera(cam, focus, size)
	fx.set_layer(stage)
	RenderingServer.viewport_set_measure_render_time(svp.get_viewport_rid(), true)
	var S = world.structures
	S.place("ub_post", focus + Vector3(-22, 0, 2), 0.0)
	S.place("cc_post", focus + Vector3(20, 0, -10), 0.0)
	var art := get_node_or_null("/root/Art")
	if art != null:
		for i in units:
			var id := "ub_rifleman" if i % 2 == 0 else "cc_android"
			var m: Node3D = art.unit(id, i)
			if m == null: continue
			stage.add_child(m)
			var side := -1.0 if i % 2 == 0 else 1.0
			var p := focus + Vector3(side * (8 + (i / 2) % 5 * 2.0), 0, -side * 3.0 + (i / 10) * 2.6 - 5)
			p.y = world.ground_at(p); m.position = p; m.rotation.y = -side * PI / 2
			if m.has_method("play"): m.play("fire" if i % 3 else "move")
			_models.append(m)
	await _secs(3.0)
	for pl in plans:
		await call("plan_" + pl)
	print("BENCH DONE")
	get_tree().quit()

func _secs(s: float) -> void:
	var t := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t < s * 1e6:
		await get_tree().process_frame

## Processor time the main thread has really used, in ms (Linux). Waiting for the graphics card does not count, so another program on
## the card cannot spoil it.
func _thread_ms() -> float:
	var f := FileAccess.open("/proc/self/schedstat", FileAccess.READ)
	return float(f.get_line().split(" ")[0]) / 1e6 if f != null else 0.0

var main_ms := 0.0          # of the last measure(), per frame

func measure(label: String, secs := 2.0) -> float:
	await _secs(0.4)
	var w := []; var c := 0.0; var g := 0.0; var p := 0.0
	var t0 := Time.get_ticks_usec(); var last := t0; var m0 := _thread_ms()
	while last - t0 < secs * 1e6:
		await get_tree().process_frame
		var n := Time.get_ticks_usec(); w.append((n - last) / 1000.0); last = n
		c += RenderingServer.viewport_get_measured_render_time_cpu(svp.get_viewport_rid())
		g += RenderingServer.viewport_get_measured_render_time_gpu(svp.get_viewport_rid())
		p += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var k := w.size(); var sum := 0.0; var h33 := 0
	main_ms = (_thread_ms() - m0) / k
	for v in w:
		sum += v
		if v > 33.4: h33 += 1
	w.sort()
	print("B| %-26s avg %6.2f med %6.2f p95 %6.2f max %7.2f ms (%4.0f fps) >33ms:%d/%d | main %5.2f cpu %5.2f gpu %6.2f | dc %d prim %.2fM" % [label, sum / k, w[k / 2],
		w[int(k * 0.95)], w[-1], 1000.0 * k / sum, h33, k, main_ms, c / k, g / k,
		RenderingServer.viewport_get_render_info(svp.get_viewport_rid(), RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
		RenderingServer.viewport_get_render_info(svp.get_viewport_rid(), RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) / 1e6])
	return sum / k

func _snap(n: String) -> void:
	if shots != "":
		svp.get_texture().get_image().save_png(shots + "/" + n + ".png")

func toggles() -> Dictionary:
	var e: Environment = world.env.environment
	var veg = world.veg
	var grass := func(on: bool): for ch in veg.grass_chunks.values(): ch.mmi.visible = on
	var trees := func(on: bool): for t in veg.trees: if is_instance_valid(t[0]): t[0].visible = on
	return {
		"shadow": func(on): world.sun.shadow_enabled = on,
		"ssao": func(on): e.ssao_enabled = on,
		"ssil": func(on): e.ssil_enabled = on,
		"ssr": func(on): e.ssr_enabled = on,
		"glow": func(on): e.glow_enabled = on,
		"grass": grass, "trees": trees,
		"terrain": func(on): world.terrain.visible = on,
		"terrain tess": func(on): world.terrain.set("tessellation_level", int(world.opts.tess) if on else 0),
		"msaa": func(on): svp.msaa_3d = Viewport.MSAA_2X if on else Viewport.MSAA_DISABLED,
		"units": func(on): for m in _models: if is_instance_valid(m): m.visible = on,
	}

func plan_static() -> void:
	await measure("static all on", 3.0)
	_snap("static")
	var t := toggles()
	for k in t:
		t[k].call(false)
		await measure("static -" + k, 1.2)
		t[k].call(true)
	await measure("static all on again", 1.5)

func plan_fine() -> void:
	var sun: DirectionalLight3D = world.sun
	var t: Object = world.terrain
	var mat: Object = t.get("material")
	var trees := func(v: int): for x in world.veg.trees: if is_instance_valid(x[0]): x[0].cast_shadow = v
	var q := func(v: int): RenderingServer.directional_soft_shadow_filter_set_quality(v)
	await measure("fine base", 2.0)
	var bmat: Shader = mat.get("shader_override")
	var plain := Shader.new()
	var nob: String = bmat.code
	var i0 := nob.find("	// ---- Concord land"); nob = nob.substr(0, i0) + "}\n"
	plain.code = nob
	var gsh: Shader = world.veg.mat_grass.shader
	var steps := [
		["nothing", func(): pass, func(): pass],
		["terrain without concord", func(): mat.set("shader_override", plain), func(): mat.set("shader_override", bmat)],
		["ssr half", func(): RenderingServer.environment_set_ssr_half_size(true), func(): RenderingServer.environment_set_ssr_half_size(false)],
		["ssr off", func(): world.env.environment.ssr_enabled = false, func(): world.env.environment.ssr_enabled = true],
		["water off", func(): world.root.get_node("Water").visible = false, func(): world.root.get_node("Water").visible = true],
		["ssao+ssil off", func(): world.env.environment.ssao_enabled = false; world.env.environment.ssil_enabled = false, func(): world.env.environment.ssao_enabled = true; world.env.environment.ssil_enabled = true],
		["shadow off", func(): sun.shadow_enabled = false, func(): sun.shadow_enabled = true],
		["trees no shadow cast", func(): trees.call(0), func(): trees.call(1)],
		["terrain no shadow cast", func(): t.set("cast_shadows", 0), func(): t.set("cast_shadows", 1)],
		["terrain hidden", func(): t.visible = false, func(): t.visible = true],
		["structures hidden", func(): world.structures.visible = false, func(): world.structures.visible = true],
		["veg hidden", func(): world.veg.visible = false, func(): world.veg.visible = true],
		["no msaa", func(): svp.msaa_3d = 0, func(): svp.msaa_3d = 1],
	]
	for s in steps:
		s[1].call()
		await _secs(1.5)
		await measure("fine " + s[0], 1.2)
		s[2].call()
	await _secs(1.5)
	await measure("fine base again", 1.5)

func plan_battle() -> void:
	battle = true
	await measure("battle first 5 s (cold)", 5.0)
	await measure("battle steady", 6.0)
	_snap("battle")

func plan_mute() -> void:
	battle = true
	await measure("battle warm-up", 6.0)
	await measure("battle all", 6.0)
	for k in ["explosion", "napalm", "gore", "smoke", "shots", "laser"]:
		mute[k] = true
		await _secs(3.0)
		await measure("battle -" + k, 4.0)
		mute.erase(k)
	var t := toggles()
	for k in ["ssao", "ssil", "ssr", "shadow", "grass"]:
		t[k].call(false)
		await measure("battle -" + k, 2.0)
		t[k].call(true)

## several workers at once: 3 cells every 0.5 s flip to Concord, then back
func plan_convert() -> void:
	battle = false
	await _secs(1.0)
	await measure("convert off", 1.5)
	for f in ["concord", "unbound"]:
		var c0 := Vector2i(int(focus.x / 4.0), int(focus.z / 4.0))
		var worst := 0.0
		var run := func() -> void:
			for n in 14:
				var cells: Array = []
				for i in 3: cells.append(c0 + Vector2i(n % 7 - 3, (n / 7) * 3 + i - 3))
				var ch: Dictionary = gmap.convert_cells(cells, f)
				var t := Time.get_ticks_usec()
				world.set_biome(cells, f, ch.added, ch.removed, ch.get("craters", []))
				print("C| set_biome %.2f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
				await _secs(0.5)
		run.call()
		await measure("converting to " + f, 7.0)
		await _secs(3.0)

## one-off cost of single calls, on the main thread
func plan_cost() -> void:
	battle = false
	await _secs(1.0)
	for pass_i in 2:
		for s in [0.8, 1.6, 3.2]:
			var p := focus + Vector3(rng.randf_range(-10, 10), 0, rng.randf_range(-6, 6))
			_time("carve r=%.1f" % (1.25 * s), func(): world.carve(p, 1.25 * s, 0.5 * s, 0.8))
			await _next("  frame after carve")
			_time("scorch r=%.1f" % (3.0 * s), func(): world.scorch(p, 3.0 * s, 0.7))
			await _next("  frame after scorch")
			_time("clear_area r=%.1f" % (1.4 * s), func(): world.veg.clear_area(p, 1.4 * s))
			await _next("  frame after clear")
			_time("explosion %.1f" % s, func(): fx.explosion(p, s))
			await _next("  frame after explosion")
			await _secs(0.5)
		_time("gore_death", func(): fx.gore_death(focus, Vector3.RIGHT, null))
		await _next("  frame after gore")
		_time("laser", func(): fx.laser(focus + Vector3.UP * 2, focus + Vector3(9, 0.5, 0), 1.0))
		await _next("  frame after laser")
		_time("hex", func(): fx.hex(focus))
		await _next("  frame after hex")
		await _secs(1.0)

func _time(l: String, c: Callable) -> void:
	var t := Time.get_ticks_usec(); c.call()
	print("C| %-22s %7.2f ms" % [l, (Time.get_ticks_usec() - t) / 1000.0])

func _next(l: String) -> void:
	var worst := 0.0
	for i in 4:
		var t := Time.get_ticks_usec()
		await get_tree().process_frame
		worst = maxf(worst, (Time.get_ticks_usec() - t) / 1000.0)
	print("C| %-22s %7.2f ms worst of 4" % [l, worst])

func _due(k: String, every: float, dt: float) -> bool:
	if mute.has(k): return false
	_acc[k] = _acc.get(k, 0.0) + dt
	if _acc[k] < every: return false
	_acc[k] = minf(_acc[k] - every, every)
	return true

func _r(rx: float, rz: float) -> Vector3:
	var p := focus + Vector3(rng.randf_range(-rx, rx), 0, rng.randf_range(-rz, rz))
	p.y = world.ground_at(p)
	return p

func _process(dt: float) -> void:
	if not battle: return
	if _due("explosion", 0.8, dt): fx.explosion(_r(22, 14), rng.randf_range(0.6, 1.6))
	if _due("shots", 0.05, dt):
		var a := _r(4, 8) + Vector3(-14, 1.4, 0); var b := _r(6, 8) + Vector3(10, 1.0, 0)
		fx.muzzle(a, (b - a).normalized(), "rifle"); fx.tracer(a, b, "rifle"); fx.impact(b, "dirt")
	if _due("laser", 0.12, dt): fx.laser(_r(4, 8) + Vector3(14, 1.4, 0), _r(6, 8) + Vector3(-10, 0.6, 0), 0.8)
	if _due("gore", 1.0, dt):
		fx.gore_death(_r(14, 8), Vector3.RIGHT, null)
	if _due("smoke", 4.0, dt): fx.smoke(_r(18, 10), 3.0)
	if _due("napalm", 11.0, dt): fx.napalm(_r(14, 8), _r(14, 8))

## the settings before 2026-12-22 against the ones of now, alternating inside one run so that GPU clock and load are the same
func _old(on: bool) -> void:
	var sun: DirectionalLight3D = world.sun
	RenderingServer.directional_shadow_atlas_set_size(8192 if on else int(world.opts.shadow), true)
	sun.light_angular_distance = 0.3 if on else 0.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if on else DirectionalLight3D.SHADOW_ORTHOGONAL
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH if on else RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)
	world.terrain.set("mesh_size", 96 if on else int(world.opts.mesh_size))

func plan_ab() -> void:
	for i in 3:
		_old(true)
		await _secs(1.0)
		await measure("ab old settings", 3.0)
		_old(false)
		await _secs(1.0)
		await measure("ab new settings", 3.0)
