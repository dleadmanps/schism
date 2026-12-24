extends Node
## The strongholds in the real game (owner: structures): all three neutral, then the middle one claimed by the Unbound, firing, badly hit, shot down,
## claimed by the Concord. Pictures: shots/hold_<name>_<metres>.png
## timeout 200 godot --path . res://tools/checks/stronghold_shots.tscn -- --faction=unbound --noai
var game: Node

func _ready() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	_run()

func _frames(n: int) -> void:
	for i in n: await get_tree().process_frame

func _sim(seconds: float) -> void:
	for i in int(seconds / 0.05):
		game.sim_step(0.05)
		if i % 2 == 0: await get_tree().process_frame

func _snap(name: String, at: Vector2, zooms: Array) -> void:
	for z in zooms:
		game.controller._zoom(z - game.controller._zoom_i)
		game.controller.center_on(at)
		await _frames(10)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path("res://shots/hold_%s_%d.png" % [name, int(game.controller.cam.size)]))

func _run() -> void:
	await _frames(5)
	var w := get_window()
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	w.content_scale_size = Vector2i(1920, 1080)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game.paused = true
	game.view_faction = ""
	game.hud.visible = false
	game.controller.fake_mouse = Vector2(960, 540)
	game.controller.apply_render_scale()
	game.fog_view.visible = false
	for s in game.strongholds: game._show(s)
	await _frames(20)
	var n := 0
	for s in game.strongholds:
		n += 1
		await _snap("neutral_%d" % n, s.gpos, [4])
	var b: Node = game.strongholds[1]
	await _snap("neutral", b.gpos, [2])
	var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(game.map.nearest_passable("foot", b.cell + Vector2i(-1, 3))))
	await _sim(17.0)
	print("owner after 17 s: '%s', shown '%s', hp %d" % [b.faction, b.shown_owner, b.hp])
	await _sim(2.0)
	await _frames(70)
	await _snap("unbound", b.gpos, [4, 2])
	var foe: RefCounted = game.spawn_squad("cc_android", "concord", Vector2(game.map.nearest_passable("foot", b.cell + Vector2i(4, -3))))
	await _sim(1.6)
	print("gun: target %s, barrel at %s, model says %s" % [b._auto_target, b.muzzle_pos(), b.model.muzzle() if b.model.has_method("muzzle") else "-"])
	await _snap("unbound_fires", b.gpos, [2])
	for u in men.alive() + foe.alive():
		if is_instance_valid(u) and u.alive: u.take_damage(1e6, null)
	b.hp = b.max_hp * 0.25
	await _sim(3.0)
	await _snap("unbound_hit", b.gpos, [2])
	b.take_damage(1e6, null)
	await _sim(3.0)
	await _frames(60)
	print("after 0 hp: owner '%s', state %s" % [b.faction, b.model.state])
	await _snap("broken", b.gpos, [4, 2])
	game.spawn_squad("cc_android", "concord", Vector2(game.map.nearest_passable("foot", b.cell + Vector2i(1, -3))))
	await _sim(19.0)
	await _frames(70)
	print("owner after 19 s: '%s'" % b.faction)
	await _snap("concord", b.gpos, [4, 2])
	get_tree().quit()
