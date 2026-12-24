extends Node
## One picture of the own HQ as it stands at the start of a match (owner: economy): shots/hq_<side>.png at the normal zoom, and the draw calls.
## timeout 160 godot --path . res://tools/checks/hq_start.tscn -- --faction=unbound --noai [--bare] [--wide=80]
var game: Node

func _ready() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	var w := get_window()
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	w.content_scale_size = Vector2i(1920, 1080)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await get_tree().create_timer(6.0).timeout
	var f: String = game.player_faction
	var c: Node = game.controller
	c.fake_mouse = Vector2(960, 540)
	var wide: String = game.args.get("wide", "")
	if wide != "":
		c._sizes = [float(wide), float(wide), float(wide), float(wide)]
		c._zoom(0)
	c.center_on(Vector2(game.map.hq_cells[f]))
	await get_tree().create_timer(2.0).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://shots/hq_%s%s.png" % [f, "_wide" if wide != "" else ""])
	print("HQ START %s: draw calls %d, triangles %d" % [f, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
	get_tree().quit()
