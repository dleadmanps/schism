extends "res://scenes/units/fit_check.gd"
## A real squad ordered over an own and an enemy barricade line, eight moments each at 26 m, one sheet per squad (owner: units).
##   timeout 160 godot --path . --resolution 1920x1080 scenes/units/climb_check.tscn -- --noai --faction=unbound --shots_to=shots/units/climb
const Climb = preload("res://scripts/units/climb.gd")


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots_to="): out = a.substr(11)
	DirAccess.make_dir_recursive_absolute(out)
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	game = load("res://scenes/main.tscn").instantiate()
	game.args["scale"] = "1"
	svp.add_child(game)
	await _wait(3.0)
	game.controller.fake_mouse = Vector2(960, 540)
	var hq := Vector2i(game.map.hq_cells["unbound"])
	for q in [["ub_rifleman", "ub_barricade", "unbound", Vector2i(7, 0)], ["cc_android", "cc_barricade", "concord", Vector2i(7, 9)]]:
		await _over(q[0], q[1], q[2], game.map.nearest_passable("wheeled", hq + q[3]))
	print("CLIMB CHECK DONE")
	get_tree().quit()


func _over(uid: String, bid: String, f: String, o: Vector2i) -> void:
	for k in range(-3, 4):
		if game.map.passable("foot", o + Vector2i(0, k)):
			game.spawn_building(bid, f, o + Vector2i(0, k), true)
	game.map.relink_all()
	var sq: RefCounted = game.spawn_squad(uid, f, Vector2(o) + Vector2(-3, 0))
	game.controller._zoom(1 - game.controller._zoom_i)
	game.controller.center_on(Vector2(o))
	await _wait(2.0)
	sq.order_move(Vector2(o) + Vector2(3, 0))
	var t := 0.0
	while t < 12.0 and not sq.alive().any(func(u: Node) -> bool: return Climb.on_top(u)):
		await get_tree().process_frame
		t += get_process_delta_time()
	Engine.time_scale = 0.25
	var sheet_ := Image.create(4 * 480, 2 * 480, false, Image.FORMAT_RGBA8)
	for i in 8:
		var img := svp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		sheet_.blit_rect(img, Rect2i(720, 300, 480, 480), Vector2i(i % 4, i / 4) * 480)
		if i == 4:
			img.save_png(out + "/%s_26m.png" % uid)
		await _wait(0.2)
	Engine.time_scale = 1.0
	sheet_.save_png(out + "/%s_steps.png" % uid)
	await _wait(6.0)
	print("%s: %d men, on the wall now %d" % [uid, sq.alive().size(), sq.alive().filter(func(u: Node) -> bool: return not u.climbing.is_empty()).size()])
