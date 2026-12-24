extends Node
## Guns, turrets, heavy walls and growth of both sides at the normal zoom (owner: structures). One sheet per side: shots/base_unbound.png, shots/base_concord.png.
## Rows: automatic turret (building, first, better, badly hit, destroyed) | manned gun (alone, manned, turned, badly hit, destroyed) | heavy wall in all directions, with men on both sides, hit, shot down
##       post at steps 0 to 4 | farm or datacenter at steps 0 to 2 | the HQ with walls and turrets. Turrets stand under a plain stand-in here: only the models are shown.
## timeout 240 godot --path . res://tools/checks/base_models.tscn -- --faction=unbound --noai
const CUT := Vector2i(560, 440)
const BIG := Vector2i(1920, 1080)

class Stand extends Node3D:
	var game: Node
	var cell: Vector2i
	var hp := 100.0
	var max_hp := 100.0
	var fire_anim_t := 0.0
	var model: Node3D

var game: Node
var map: Node3D
var world: Node
var bad := 0
var taken: Array = []

func check(name: String, ok: bool, info := "") -> void:
	if not ok: bad += 1
	print(("PASS  " if ok else "FAIL  ") + name + ("" if info == "" else "   [%s]" % info))

func _ready() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	_run()

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _cut(at: Vector2, size := CUT) -> Image:
	game.controller.center_on(at)
	for i in 4: await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var im := get_viewport().get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	return im.get_region(Rect2i((im.get_size() - size) / 2, size))

func _site(f: String, r: int) -> Vector2i:
	var best := Vector2i(32, 32)
	var bs := 1e9
	for y in range(7, map.SIZE - 7):
		for x in range(7, map.SIZE - 7):
			var c := Vector2i(x, y)
			var s := 0.0 if game.owner_at(c) == f else 60.0
			for t in taken:
				if Vector2(c).distance_to(Vector2(t)) < 6.5: s += 1000.0
			for dy in range(-r, r + 1):
				for dx in range(-r, r + 1):
					var q := c + Vector2i(dx, dy)
					if not map.passable("foot", q) or map.lvl(q) != map.lvl(c): s += 8.0
					if map.feature[map.idx(q)] != 0: s += 8.0
			if s < bs:
				bs = s; best = c
	taken.append(best)
	return best

func _stand(id: String, c: Vector2i, look := Vector2(0, 1)) -> Stand:
	var s := Stand.new()
	s.game = game
	s.cell = c
	add_child(s)
	s.global_position = world.cell_pos(Vector2(c))
	s.model = world.structures.make(id)
	s.model.set_look(look)
	s.add_child(s.model)
	return s

func _wall(ub: bool, c: Vector2i, tier: int) -> Node:
	if not map.passable("foot", c) or map.feature[map.idx(c)] != 0: return null
	var b: Node = game.spawn_building("ub_barricade" if ub else "cc_barricade", "unbound" if ub else "concord", c, true)
	if b != null and tier > 1: b.model.set_tier(2)
	return b

func _man(ub: bool, at: Vector3, yaw: float) -> Node3D:
	var u: Node3D = game.spawn_unit("ub_rifleman" if ub else "cc_android", "unbound" if ub else "concord", Vector2(at.x, at.z) / float(world.cell))
	u.global_position = at
	_turn(u, yaw)
	return u

func _turn(u: Node3D, yaw: float) -> void:
	u.facing = Vector2(sin(yaw), cos(yaw))
	u.model.rotation.y = yaw

func _run() -> void:
	for i in 5: await get_tree().process_frame
	var w := get_window()
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	w.content_scale_size = Vector2i(1920, 1080)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)      # behind other windows it would run at 1 frame a second
	world = get_node("/root/World")
	map = game.map
	game.paused = true
	game.view_faction = ""
	game.hud.visible = false
	game.controller.fake_mouse = Vector2(960, 540)
	game.controller.apply_render_scale()
	game.fog_view.visible = false
	taken = [map.hq_cells["unbound"], map.hq_cells["concord"]]
	for s in game.strongholds: taken.append(s.cell)
	for ub in [true, false]: await _side(ub)
	print("BASE MODELS done, %d failed" % bad)
	get_tree().quit()

func _side(ub: bool) -> void:
	var f := "unbound" if ub else "concord"
	var p := "ub_" if ub else "cc_"
	var sheet := Image.create(CUT.x * 5, CUT.y * 5 + BIG.y, false, Image.FORMAT_RGB8)
	var put := func(im: Image, col: int, row: int) -> void: sheet.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(col * im.get_width(), row * CUT.y))
	# turret and gun, looking south-east past the camera's side
	var cs := [_site(f, 1), _site(f, 1)]
	var tu := _stand(p + "turret", cs[0])
	var gu := _stand(p + "gun", cs[1])
	tu.model.set_state("build")
	await _wait(1.0)
	put.call(await _cut(Vector2(cs[0])), 0, 0)
	put.call(await _cut(Vector2(cs[1])), 0, 1)
	tu.model.set_state("idle")
	tu.model.aim(Vector2(1, 0.25))
	gu.model.set_manned(true)
	var man: Node3D = null
	await _wait(1.5)
	var g: Transform3D = gu.model.gunner()
	man = _man(ub, g.origin, g.basis.get_euler().y)
	if man.model != null and man.model.has_method("man_gun"): man.model.man_gun(true)
	await _wait(1.2)
	tu.model.aim(Vector2(1, 0.25))
	put.call(await _cut(Vector2(cs[0])), 1, 0)
	put.call(await _cut(Vector2(cs[1])), 1, 1)
	var tip: Vector3 = tu.model.muzzle() - tu.global_position
	check(f + ": turret looks where it is told", Vector2(tip.x, tip.z).normalized().dot(Vector2(1, 0.25).normalized()) > 0.95, "%.2f %.2f, %.2f high" % [tip.x, tip.z, tip.y])
	tu.model.set_tier(2)
	gu.model.aim(Vector2(0.8, 1))
	await _wait(1.4)
	g = gu.model.gunner()
	man.global_position = g.origin
	_turn(man, g.basis.get_euler().y)
	put.call(await _cut(Vector2(cs[0])), 2, 0)
	put.call(await _cut(Vector2(cs[1])), 2, 1)
	var hands: Array = gu.model.grips()
	check(f + ": grips in reach of the gunner", hands[0].distance_to(g.origin + Vector3(0, 1.45, 0)) < 0.7, "%.2f high, %.2f from him" % [hands[0].y - gu.global_position.y, hands[0].distance_to(g.origin + Vector3(0, 1.45, 0))])
	tu.hp = 20.0
	gu.hp = 20.0
	await _wait(3.0)
	put.call(await _cut(Vector2(cs[0])), 3, 0)
	put.call(await _cut(Vector2(cs[1])), 3, 1)
	man.queue_free()
	tu.model.set_state("destroyed")
	gu.model.set_state("destroyed")
	await _wait(4.0)
	put.call(await _cut(Vector2(cs[0])), 4, 0)
	put.call(await _cut(Vector2(cs[1])), 4, 1)
	# walls: a corner, a slant, an end, a single one
	var c := _site(f, 3)
	var line: Array = []
	for q in [Vector2i(-3, 1), Vector2i(-2, 1), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 0), Vector2i(1, -1), Vector2i(1, -2)]: line.append(_wall(ub, c + q, 2))
	var men: Array = []
	for q in [Vector2(-2.2, 0.55), Vector2(-1.2, 0.6), Vector2(-0.3, 0.6), Vector2(0.55, -0.6), Vector2(-1.7, 1.75)]:
		var at: Vector3 = world.cell_pos(Vector2(c) + q)
		men.append(_man(ub, at, 0.0))
	await _wait(1.5)
	put.call(await _cut(Vector2(c)), 0, 2)
	for b in line:
		if b != null: b.hp = b.max_hp * 0.3
	line[1].model.set_state("damaged")
	await _wait(2.0)
	put.call(await _cut(Vector2(c)), 1, 2)
	line[2].take_damage(1e6, null)
	line[4].take_damage(1e6, null)
	await _wait(3.0)
	put.call(await _cut(Vector2(c)), 2, 2)
	for m in men: m.queue_free()
	var c1 := _site(f, 2)
	for q in [Vector2i(-1, 0), Vector2i(0, 0), Vector2i(1, 0)]: _wall(ub, c1 + q, 1 if q.x < 0 else 2)
	_wall(ub, c1 + Vector2i(0, 2), 2)
	await _wait(1.5)
	put.call(await _cut(Vector2(c1) + Vector2(0, 0.7)), 3, 2)
	# post, then farm or datacenter
	var pc := _site(f, 3)
	var post: Node = game.spawn_building(p + "post", f, pc, true)
	var t2: Stand = null
	var own: Array = []
	for step in 5:
		post.model.set_state("idle")
		post.model.set_growth(step)
		var add: Array = [[], [Vector2i(-1, 2), Vector2i(0, 2)], [Vector2i(1, 2), Vector2i(2, 1)], [], [Vector2i(2, 0)]][step]
		for q in add: own.append(_wall(ub, pc + q, 1))
		if step == 3: t2 = _stand(p + "turret", pc + Vector2i(-2, 1))
		if step == 4:
			t2.model.set_tier(2)
			for b in own:
				if b != null: b.model.set_tier(2)
		await _wait(1.6)
		put.call(await _cut(Vector2(pc)), step, 3)
	var fc := _site(f, 3)
	var farm: Node = game.spawn_building(p + ("farm" if ub else "datacenter"), f, fc, true)
	for step in 3:
		farm.model.set_state("idle")
		farm.model.set_growth(step)
		await _wait(1.6)
		var im: Image = await _cut(Vector2(fc), Vector2i(920, 723))
		im.resize(CUT.x, CUT.y, Image.INTERPOLATE_LANCZOS)
		put.call(im, step, 4)
	sheet.save_png("res://shots/base_%s.png" % f)
	# HQ: an open ring
	var h: Vector2i = map.hq_cells[f]
	var n0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	await _cut(Vector2(h))
	n0 = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var t0 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var ring: Array = []
	for i in range(-3, 4):
		if absi(i) >= 2:
			for q in [Vector2i(i, 4), Vector2i(4, i), Vector2i(-4, i)]: ring.append(_wall(ub, h + q, 1))
	for q in [Vector2i(4, 4), Vector2i(-4, 4)]: ring.append(_wall(ub, h + q, 1))
	await _wait(1.5)
	await _cut(Vector2(h))
	var n1 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	for b in ring:
		if b != null: b.model.set_tier(2)
	await _wait(1.5)
	await _cut(Vector2(h))
	var n2 := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	for q in [Vector2i(3, 3), Vector2i(-3, 3)]: _stand(p + "turret", h + q).model.set_tier(2)
	_stand(p + "gun", h + Vector2i(1, 4)).model.set_manned(false)
	await _wait(2.0)
	sheet.blit_rect(await _cut(Vector2(h) + Vector2(1, 1), BIG), Rect2i(Vector2i.ZERO, BIG), Vector2i(0, CUT.y * 5))
	sheet.blit_rect(await _cut(Vector2(h) + Vector2(-3, 3), Vector2i(880, 1080)), Rect2i(0, 0, 880, 1080), Vector2i(BIG.x, CUT.y * 5))
	await _cut(Vector2(h))
	print("%s HQ, all passes: draw calls %d, with %d barricades %d, as heavy walls %d, with 2 turrets and 1 gun %d; triangles %d to %d" % [f, n0, ring.size() - ring.count(null), n1, n2, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), t0, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
	sheet.save_png("res://shots/base_%s.png" % f)
