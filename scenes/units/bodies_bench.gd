extends Node3D
## A thousand dead in a real match (owner: units): do they all stay, what do they cost, how long is the longest frame while they die.
##   timeout 280 godot --path . --resolution 1920x1080 scenes/units/bodies_bench.tscn -- --noai --faction=unbound --shots_to=shots/units/bodies
## Headless it only checks the bookkeeping (--dead=200 for a short one).
const Bodies := preload("res://scripts/art/bodies.gd")
const KINDS := ["ub_rifleman", "ub_rifleman", "ub_rifleman", "cc_android", "cc_android", "cc_android", "ub_shaman", "ub_hexer", "ub_mortar", "ub_worker",
	"cc_commander", "cc_worker", "cc_sentinel", "ub_technical", "cc_recon_drone", "cc_strike_drone"]
var game: Node
var svp: SubViewport
var out := "shots/units/bodies"
var dead := 1000
var worst := 0.0
var _last := 0


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots_to="): out = a.substr(11)
		if a.begins_with("--dead="): dead = int(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	RenderingServer.viewport_set_measure_render_time(svp.get_viewport_rid(), true)
	var left := []
	for turn in 2:
		await _match(turn)
		game.queue_free()
		await _wait(1.5)
		left.append([Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0])
		print("BB| after match %d: %d nodes, %.0f MB memory, %.0f MB video memory" % [turn + 1, left[-1][0], left[-1][1], left[-1][2]])
	print("BODIES_BENCH DONE")
	get_tree().quit()


func _match(turn: int) -> void:
	game = load("res://scenes/main.tscn").instantiate()
	game.args["scale"] = "1"
	svp.add_child(game)
	await _wait(3.0)
	if game.controller != null:
		game.controller.fake_mouse = Vector2(960, 540)
	var fight := Vector2(game.map.nearest_passable("foot", Vector2i(32, 32)))
	game.view_faction = ""
	for k in ["explored", "outside", "unexplored"]:
		if game._fog_mat != null: game._fog_mat.set_shader_parameter(k, 0.0)
	var m0 := [Performance.get_monitor(Performance.MEMORY_STATIC), Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED), Performance.get_monitor(Performance.OBJECT_NODE_COUNT)]
	if game.controller != null:
		game.controller._zoom(1 - game.controller._zoom_i)
		game.controller.center_on(fight)
	await _wait(1.0)
	worst = 0.0
	var quiet := await _cost(1.0)
	print("BB| before: ", quiet[0])
	var store: Node3D = Bodies.at(game.fx_layer)
	store.made_ms = 0.0
	worst = 0.0
	var n := 0
	while n < dead:
		for i in mini(20, dead - n):       # twenty at a time
			var id: String = KINDS[n % KINDS.size()]
			var g := fight + Vector2(randf_range(-5, 5), randf_range(-5, 5)) if n % 10 == 0 else Vector2(randf_range(8, 56), randf_range(8, 56))
			if not id in ["cc_recon_drone", "cc_strike_drone"]:
				g = Vector2(game.map.nearest_passable("foot", Vector2i(g))) + Vector2(randf_range(-0.4, 0.4), randf_range(-0.4, 0.4))
			var u: Node = game.spawn_unit(id, "unbound" if id.begins_with("ub_") else "concord", g)
			u.gpos = g
			u.sync_pos()
			u.visible = true
			u.last_hit_dir = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
			u.last_hit_force = [0.4, 1.0, 1.0, 2.5][n % 4]
			u.take_damage(99999, null, {})
			n += 1
		await _wait(0.5)
	print("BB| while %d died, 20 at a time: longest frame %.1f ms, longest step of the bodies %.1f ms" % [dead, worst, store.made_ms])
	for i in 100:
		if store.lying.size() >= n: break
		await _wait(0.2)
	print("BB| dead %d, on the map %d (at rest %d), skeletons left %d, ragdoll bones left %d" % [n, store.count(), store.lying.size(),
		game.fx_layer.find_children("*", "Skeleton3D", true, false).size(), game.fx_layer.find_children("*", "PhysicalBone3D", true, false).size()])
	print("BB| memory +%.0f MB, video memory +%.0f MB, nodes +%d" % [(Performance.get_monitor(Performance.MEMORY_STATIC) - m0[0]) / 1048576.0,
		(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) - m0[1]) / 1048576.0, Performance.get_monitor(Performance.OBJECT_NODE_COUNT) - m0[2]])
	# twenty in one frame, in view
	var row := []
	for i in 20:
		var u: Node = game.spawn_unit(["ub_rifleman", "cc_android"][i % 2], ["unbound", "concord"][i % 2], fight + Vector2(randf_range(-4, 4), randf_range(-4, 4)))
		u.sync_pos()
		row.append(u)
	await _wait(0.4)
	worst = 0.0
	await _wait(0.3)
	var calm := worst
	worst = 0.0
	for u in row:
		if is_instance_valid(u) and u.alive:
			u.visible = true
			u.last_hit_dir = Vector3.RIGHT
			u.take_damage(99999, null, {})
	await _wait(5.0)
	print("BB| 20 die in one frame: longest frame %.1f ms (%.1f before)" % [worst, calm])
	if turn > 0 or game.controller == null:
		return
	await _wait(6.0)
	for z in [1, 2]:
		game.controller._zoom(z - game.controller._zoom_i)
		game.controller.center_on(fight)
		await _wait(1.0)
		var cam: Camera3D = game.controller.cam
		var inside := 0
		for e in store.lying:
			var p := cam.unproject_position(e.node.global_position)
			if Rect2(0, 0, 1920, 1080).has_point(p): inside += 1
		var on := []
		var off := []
		for k in 4:                       # in turns, so that other work on the card hits both alike
			store.visible = true
			on.append(await _cost(1.5))
			store.visible = false
			off.append(await _cost(1.5))
		store.visible = true
		var d := []
		for j in range(1, 5):
			d.append(_mid(on, j) - _mid(off, j))
		print("BB| zoom %d m, %d bodies in view of %d: frame %+.2f ms (%.2f with), render cpu %+.2f, gpu %+.2f, draw calls %+d" % [int(cam.size), inside, store.lying.size(), d[0], _mid(on, 1), d[1], d[2], d[3]])
	if DisplayServer.get_name() == "headless": return
	# the darkening, seen by moving everyone's death into the past
	game.controller._zoom(0 - game.controller._zoom_i)
	for age in [0.0, 60.0, 100.0]:
		for e in store.lying:
			e.node.set_instance_shader_parameter("died", store.now() - age)
		await _wait(0.6)
		svp.get_texture().get_image().save_png(out + "/age_%d.png" % age)
	game.controller._zoom(1 - game.controller._zoom_i)
	await _wait(0.6)
	svp.get_texture().get_image().save_png(out + "/zoom26.png")
	# a trench dug and a building raised under them
	for e in store.lying:
		var c: Vector2i = store._cell(e.c)
		if game.map.buildable(c) and not e.afloat and absf(e.c.x / 4.0 - c.x - 0.5) < 0.12 and absf(e.c.z / 4.0 - c.y - 0.5) < 0.12:
			var low: float = e.h
			game.map.set_feature(c, game.map.F_FOXHOLE)
			await _wait(4.0)
			print("BB| foxhole dug under a body: it went from %.2f to %.2f m, ground %.2f" % [low, e.h, store._ground(e.c, 99.0)])
			break


func _mid(rows: Array, j: int) -> float:
	var v := rows.map(func(r): return r[j])
	v.sort()
	return (v[1] + v[2]) * 0.5


func _cost(s: float) -> Array:
	var t0 := Time.get_ticks_usec()
	var n := 0
	var cpu := 0.0
	var gpu := 0.0
	var rid := svp.get_viewport_rid()
	while Time.get_ticks_usec() - t0 < s * 1e6:
		await get_tree().process_frame
		n += 1
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / n
	var calls := RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	return ["%.2f ms a frame, render cpu %.2f, gpu %.2f, %d draw calls" % [ms, cpu / n, gpu / n, calls], ms, cpu / n, gpu / n, calls]


func _process(_dt: float) -> void:
	var t := Time.get_ticks_usec()
	if _last > 0:
		worst = maxf(worst, (t - _last) / 1000.0)
	_last = t


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout
