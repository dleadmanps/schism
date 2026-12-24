extends Node3D
## Pictures of real units in foxholes, trenches, behind barricades and at tunnel mouths, with bars and shots, the build button portraits,
## the economy buildings in every state, and the closest zoom (owner: units).
##   timeout 200 godot --path . --resolution 1920x1080 scenes/units/fit_check.tscn -- --noai --faction=unbound --shots_to=shots/units/fit
var game: Node
var svp: SubViewport
var out := "shots/units/fit"
var sheet := {}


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
	var map: Node = game.map
	# a trench cell and open ground beside it, on either side's land
	var trench := Vector2i(-1, -1)
	for i in map.feature.size():
		if map.feature[i] == map.F_TRENCH and map.feature[i + 1] != map.F_TRENCH:
			trench = Vector2i(i % 64, i / 64)
			break
	print("FIT trench ", trench)
	var c := Vector2(trench)
	_men("ub_rifleman", [c, c + Vector2(0, -1), c + Vector2(0, 1)], Vector2(1, 0))
	_men("cc_android", [c + Vector2(3, 0), c + Vector2(3, 1.2)], Vector2(-1, 0))
	await _shoot("trench", c + Vector2(1, 0))
	var hq := Vector2(map.hq_cells["unbound"])
	var o := Vector2(map.nearest_passable("foot", Vector2i(hq) + Vector2i(7, 0)))
	for k in 3:
		map.set_feature(Vector2i(o) + Vector2i(0, k * 2), map.F_FOXHOLE)
	await _wait(1.0)
	_men("ub_rifleman", [o, o + Vector2(0, 2)], Vector2(1, 0))
	_men("ub_hexer", [o + Vector2(0, 4)], Vector2(1, 0))
	var bar: Node = game.spawn_building("ub_barricade", "unbound", Vector2i(o) + Vector2i(6, 5), true)
	_men("ub_rifleman", [Vector2(bar.cell) + Vector2(-1, 0), Vector2(bar.cell) + Vector2(-1, 1)], Vector2(1, 0))
	_men("cc_android", [Vector2(bar.cell) + Vector2(1, 0)], Vector2(-1, 0))
	var tun: Node = game.spawn_building("ub_tunnel_entrance", "unbound", Vector2i(o) + Vector2i(2, 5), true)
	_men("ub_worker", [Vector2(tun.cell), Vector2(tun.cell) + Vector2(1.2, 0)], Vector2(1, 0))
	await _shoot("foxhole", o + Vector2(2, 2))
	await _shoot("tunnel", Vector2(tun.cell))
	await _shoot("barricade", Vector2(bar.cell), true)
	for e in game.entities:
		if e.alive and not e.is_building and e.get("duck_t") != null and e.gpos.distance_to(o) < 9.0:
			e.fire_anim_t = 0.0
			e.duck_t = 0.8
	await _wait(0.4)
	_snap("duck")
	# every economy state
	var at := Vector2i(o) + Vector2i(3, 9)
	for st in ["construct", "idle", "inactive"]:
		var row := []
		for id in ["ub_farm", "cc_datacenter"]:
			var n: Node3D = get_node("/root/World").building(id)
			game.units_layer.add_child(n)
			n.position = map.g2s(Vector2(at) + Vector2(0 if id == "ub_farm" else 5, 0 if id == "ub_farm" else -5))
			n.set_state(st)
			row.append(n)
		game.controller._zoom(1 - game.controller._zoom_i)
		game.controller.center_on(Vector2(at) + Vector2(2.5, -2.5))
		await _wait(1.2)
		_snap("econ_" + st)
		for n in row: n.queue_free()
	# portraits
	var p: Node = load("res://scripts/ui/portraits.gd").new()
	add_child(p)
	var ids: Array = get_node("/root/Art").ids()
	var jobs := ids.map(func(i): return [i, "unit", i]) + ["ub_farm", "cc_datacenter", "ub_post", "cc_post"].map(func(i): return [i, "building", i])
	await p.build(jobs)
	await _wait(0.5)
	var img := Image.create(10 * 192, 2 * 192, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.24, 0.24))
	for i in jobs.size():
		var t: Variant = p.get_tex(jobs[i][0])
		if t == null: continue
		var q: Image = t.get_image()
		q.convert(Image.FORMAT_RGBA8)
		q.resize(184, 184, Image.INTERPOLATE_NEAREST)
		img.blend_rect(q, Rect2i(0, 0, 184, 184), Vector2i(i % 10, i / 10) * 192)
	img.save_png(out + "/portraits.png")
	print("FIT DONE")
	get_tree().quit()


func _men(id: String, at: Array, face: Vector2) -> void:
	for g in at:
		var f := "unbound" if id.begins_with("ub_") else "concord"
		var u: Node = game.spawn_unit(id, f, g)
		u.gpos = g
		u.facing = face
		u.hp = u.max_hp * 0.6
		u.sync_pos()


func _shoot(shot: String, at: Vector2, fight := false) -> void:
	game.controller._zoom(0 - game.controller._zoom_i)
	game.controller.center_on(at)
	if fight:      # as in a fight from good cover: on one knee
		for e in game.entities:
			if e.alive and not e.is_building and e.get("mind") != null and e.gpos.distance_to(at) < 8.0:
				e.last_combat = game.time
				e.mind = {"e": 0.0, "et": game.time + 9.0, "eg": e.gpos, "ef": e.gpos}
	await _wait(1.5)
	_snap(shot)
	# one volley straight ahead, caught in the act
	for e in game.entities:
		if e.alive and not e.is_building and e.get("facing") != null and e.gpos.distance_to(at) < 8.0:
			e.fire_anim_t = 0.6
	await _wait(0.2)
	for e in game.entities:
		if e.alive and e.get("squad", ) == null and e.get("facing") != null and not e.is_building and e.weapon != null and e.gpos.distance_to(at) < 8.0:
			e.fire_anim_t = 0.6
			var to: Vector3 = e.body_pos() + Vector3(e.facing.x, 0, e.facing.y) * 14.0
			get_node("/root/Fx").muzzle(e.muzzle_pos(), (to - e.muzzle_pos()).normalized(), "rifle")
			get_node("/root/Fx").tracer(e.muzzle_pos(), to)
	await get_tree().process_frame
	await get_tree().process_frame
	_snap(shot + "_fire")


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _snap(n: String) -> void:
	svp.get_texture().get_image().save_png(out + "/" + n + ".png")
