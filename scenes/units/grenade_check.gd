extends "res://scenes/units/climb_check.gd"
## A rifle and an android squad throwing a grenade over a barricade at three men standing close together, eight moments each at 26 m (owner: units).
##   timeout 160 godot --path . --resolution 1920x1080 scenes/units/grenade_check.tscn -- --noai --faction=unbound --shots_to=shots/units/grenade


func _over(uid: String, bid: String, f: String, o: Vector2i) -> void:
	game.view_faction = ""
	var foe: String = Data.other(f)
	for k in range(-2, 3):
		if game.map.passable("foot", o + Vector2i(0, k)):
			game.spawn_building("cc_barricade" if bid.begins_with("ub") else "ub_barricade", foe, o + Vector2i(0, k), true)
	game.map.relink_all()
	for g in [Vector2(0.9, -0.3), Vector2(1.0, 0.25), Vector2(1.4, 0.0)]:
		var t: Node = game.spawn_unit("cc_android" if f == "unbound" else "ub_rifleman", foe, Vector2(o) + g)
		t.weapon = null
		t.immobile = true
		t.hp = 60.0
		t.facing = Vector2(-1, 0)
		t.sync_pos()
	var sq: RefCounted = game.spawn_squad(uid, f, Vector2(o) + Vector2(-2.6, 0))
	sq.set_hold_fire(true)
	game.controller._zoom(2 - game.controller._zoom_i)
	game.controller.center_on(Vector2(o) + Vector2(-0.6, 0))
	await _wait(2.5)
	if f == game.player_faction:               # button and aim
		game.controller._select(sq.alive(), false)
		game.controller.command("grenade")
		game.controller.fake_mouse = svp.get_camera_3d().unproject_position(game.map.g2s(Vector2(o) + Vector2(1.1, 0)))
		await _wait(0.6)
		svp.get_texture().get_image().save_png(out + "/aim.png")
		game.controller.set_mode("")
	print("ORDER ", sq.grenade.order(Vector2(o) + Vector2(1.1, 0)))
	var t0: float = game.time
	Engine.time_scale = 0.3
	var sheet_ := Image.create(4 * 480, 2 * 480, false, Image.FORMAT_RGBA8)
	var at := [0.2, 0.38, 0.55, 0.75, 1.0, 1.3, 1.85, 2.4]
	for i in 8:
		while game.time - t0 < at[i]:
			await get_tree().process_frame
		var img := svp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		var mid: Vector2 = svp.get_camera_3d().unproject_position(game.map.g2s(Vector2(o) + Vector2(-0.4, 0)))
		var cut := Rect2i(Vector2i(clampi(int(mid.x) - 360, 0, 1200), clampi(int(mid.y) - 360, 0, 360)), Vector2i(720, 720))
		var part := img.get_region(cut)
		part.resize(480, 480)
		sheet_.blit_rect(part, Rect2i(0, 0, 480, 480), Vector2i(i % 4, i / 4) * 480)
		if i == 3 or i == 6:
			img.save_png(out + "/%s_%d.png" % [uid, i])
	Engine.time_scale = 1.0
	sheet_.save_png(out + "/%s_throw.png" % uid)
	await _wait(1.0)
