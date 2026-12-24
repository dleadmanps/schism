extends "res://scripts/world/bench.gd"
## Before / after pictures of unit readability at game zoom, and its cost (owner: units).
##   timeout 200 godot --path . --resolution 1920x1080 scenes/units/readability.tscn -- --shots=shots/units [--cost]
## Both sides on both lands: in the open, in the shadow of a tree, and behind it.

const UM := preload("res://scripts/art/unit_model.gd")
const CROP := Vector2i(960, 700)
var art: Node
var ids := ["ub_rifleman", "cc_android", "ub_worker", "cc_worker", "ub_shaman", "cc_commander"]


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	world = get_node("/root/World")
	art = get_node("/root/Art")
	var cost := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="): shots = a.substr(8)
		if a == "--cost": cost = true
	await get_tree().process_frame
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	var tr := TextureRect.new()
	tr.texture = svp.get_texture()
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	add_child(tr)
	stage = Node3D.new()
	svp.add_child(stage)
	gmap = load("res://scripts/map/game_map.gd").new()
	gmap.generate(20261222)
	world.build(gmap.describe(), stage)
	cam = Camera3D.new()
	stage.add_child(cam)
	cam.current = true
	RenderingServer.viewport_set_measure_render_time(svp.get_viewport_rid(), true)
	var spots := [_spot(false), _spot(true)]
	print("SPOTS ", spots)
	for zoom in [26.0, 34.0]:
		var sheet := Image.create(CROP.x * 2 + 8, CROP.y * 2 + 8, false, Image.FORMAT_RGB8)
		for land in 2:
			focus = spots[land]
			world.setup_camera(cam, focus, zoom)
			for after in 2:
				await _cast(focus, after == 1)
				await _secs(2.5)
				var img := svp.get_texture().get_image()
				img.convert(Image.FORMAT_RGB8)
				sheet.blit_rect(img, Rect2i((img.get_size() - CROP) / 2, CROP), Vector2i(after * (CROP.x + 8), land * (CROP.y + 8)))
		if shots != "":
			sheet.save_png(shots + "/readability_%d.png" % int(zoom))
	if cost:
		ids = ["ub_rifleman", "cc_android"]
		await _cast(focus, true, 60)
		for k in 2:
			await measure("60 units, all on", 2.5)
			for m in _models: m.set_mark(0)
			await measure("no contour, figure, shadow", 2.5)
			for i in _models.size(): _models[i].set_mark(1 + i % 2)
		await _cast(focus, false, 60)
		await measure("60 units, before", 2.5)
	print("READABILITY DONE")
	get_tree().quit()


## A tree on grass with open level ground round it.
func _spot(concord: bool) -> Vector3:
	var best := Vector3(128, 0, 128)
	var score := -1.0
	for t in world.veg.trees:
		if not is_instance_valid(t[0]) or t[2] < 4.0 or absf(t[1].x - 128.0) > 92.0 or absf(t[1].z - 128.0) > 92.0:
			continue
		var p: Vector3 = t[1]
		var c := Vector2i(int(p.x / 4.0), int(p.z / 4.0))
		var s := 0.0
		for y in range(-3, 4):
			for x in range(-3, 4):
				if world.biome.concord_cell(c.x + x, c.y + y) == concord and world.kind_cell(c.x + x, c.y + y) in [world.K.GRASS, world.K.MUD] \
						and absf(world.ground_at(world.cell_pos(Vector2(c.x + x, c.y + y))) - p.y) < 0.8:
					s += 1.0
		for q in world.veg.trees:
			if is_instance_valid(q[0]) and q[1].distance_to(p) < 12.0:
				s -= 4.0
		if s > score:
			score = s
			best = p
	best.y = world.ground_at(best)
	return best


func _cast(at: Vector3, after: bool, count := 0) -> void:
	for m in _models:
		m.queue_free()
	_models.clear()
	UM.plain = not after
	var back := -cam.global_basis.z
	back = Vector3(back.x, 0, back.z).normalized()
	var right := cam.global_basis.x
	var shade: Vector3 = -world.sun.global_basis.z
	shade = Vector3(shade.x, 0, shade.z).normalized()
	var places := []
	for i in 6:       # open ground, toward the camera and to the sides
		places.append([at - back * (6.5 + 2.6 * (i / 3)) + right * (-6.0 + 2.6 * (i % 3) + 1.2 * (i / 3)), i])
		places.append([at - back * (4.0 + 2.6 * (i / 3)) + right * (3.5 + 2.6 * (i % 3) + 1.2 * (i / 3)), i])
	for i in 4:       # in the shadow of the crown
		places.append([at + shade * (3.0 + 1.9 * i) + right * (0.8 - 1.6 * (i % 2)), i])
	for i in 5:       # behind the tree
		places.append([at + back * (3.5 + 1.8 * i) + right * (-1.6 + 1.6 * (i % 3)), i])
	if count > 0:
		places.clear()
		for i in count:
			places.append([at + right * (i % 10 - 4.5) * 2.4 - back * (float(i / 10) - 2.5) * 2.6, i])
	for q in places:
		var id: String = ids[q[1] % ids.size()]
		var m: Node3D = art.unit(id, _models.size())
		stage.add_child(m)
		var p: Vector3 = q[0]
		p.y = world.ground_at(p)
		m.position = p
		m.rotation.y = _models.size() * 1.3
		m.play(["idle", "move", "fire"][_models.size() % 3])
		if after:
			m.set_mark(1 if id.begins_with("ub_") else 2)
		else:
			m.scale = Vector3.ONE / UM.SIZE_MEN
		_models.append(m)
	await get_tree().process_frame
