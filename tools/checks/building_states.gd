extends Node
## Every base building of both sides in its states, at the normal zoom (owner: structures): under construction, healthy, badly hit, destroyed.
## Rows: HQ, post, farm | datacenter, tunnel entrance | sensor, barricade line (alone, line, hit, three shot down), stronghold (nobody's, owned, hit, shot down).
## Left half Unbound, right half Concord. Writes shots/building_states.png and shots/barricade_falls.png (a line coming down, 0.1 to 6 s), prints the draw calls of each.
## timeout 240 godot --path . res://tools/checks/building_states.tscn -- --faction=unbound --noai
const CUT := Vector2i(560, 440)
const ROWS := [["ub_hq", "cc_hq"], ["ub_post", "cc_post"], ["ub_farm", "cc_datacenter"], ["ub_tunnel_entrance", "cc_seismic_sensor"], ["ub_barricade", "cc_barricade"], ["stronghold", "stronghold"]]
var game: Node
var map: Node3D
var sheet: Image
var bad := 0

func check(name: String, ok: bool, info := "") -> void:
	if not ok: bad += 1
	print(("PASS  " if ok else "FAIL  ") + name + ("" if info == "" else "   [%s]" % info))

func _ready() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	_run()

func _frames(n: int) -> void:
	for i in n: await get_tree().process_frame

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _cut(at: Vector2) -> Image:
	game.controller.center_on(at)
	await _frames(4)
	await RenderingServer.frame_post_draw
	var im := get_viewport().get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	return im.get_region(Rect2i((im.get_size() - CUT) / 2, CUT))

## Level open ground on the side's own land, away from everything placed before.
func _site(f: String, taken: Array) -> Vector2i:
	var best := Vector2i(32, 32)
	var bs := 1e9
	for y in range(6, map.SIZE - 6):
		for x in range(6, map.SIZE - 6):
			var c := Vector2i(x, y)
			var s := 0.0 if game.owner_at(c) == f else 500.0
			for t in taken:
				if Vector2(c).distance_to(Vector2(t)) < 7.0: s += 1000.0
			for dy in range(-3, 4):
				for dx in range(-3, 4):
					var q := c + Vector2i(dx, dy)
					if not map.passable("foot", q) or map.lvl(q) != map.lvl(c) or map.feature[map.idx(q)] != 0: s += 5.0 if maxi(absi(dx), absi(dy)) > 1 else 30.0
					if map.feature[map.idx(q)] != 0: s += 25.0
			if s < bs:
				bs = s; best = c
	return best

func _hurt(b: Node, part: float) -> void:
	b.hp = b.max_hp * part

func _run() -> void:
	await _frames(5)
	var w := get_window()
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	w.content_scale_size = Vector2i(1920, 1080)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	map = game.map
	game.paused = true
	game.view_faction = ""
	game.hud.visible = false
	game.controller.fake_mouse = Vector2(960, 540)
	game.controller.apply_render_scale()
	game.fog_view.visible = false
	sheet = Image.create(CUT.x * 8, CUT.y * ROWS.size(), false, Image.FORMAT_RGB8)
	var taken: Array = [map.hq_cells["unbound"], map.hq_cells["concord"]]
	for s in game.strongholds:
		taken.append(s.cell)
		game._show(s)
	var things: Array = []           # [row, side, [entities], place]
	for r in ROWS.size():
		for k in 2:
			var id: String = ROWS[r][k]
			var f: String = ["unbound", "concord"][k]
			if id == "stronghold":
				things.append([r, k, [game.strongholds[k * 2]], Vector2(game.strongholds[k * 2].cell)])
				continue
			var c := _site(f, taken)
			taken.append(c)
			things.append([r, k, [game.spawn_building(id, f, c, id.ends_with("barricade"))], Vector2(c)])
	await _wait(1.5)
	for col in 4:
		for t in things:
			var b: Node = t[2][0]
			var f: String = ["unbound", "concord"][t[1]]
			match col:
				0: if not b.is_stronghold and not b.is_barricade: b.set_anim("build")
				1:
					if b.is_stronghold:
						game.sites._set_owner(b, f); b.show_owner(f); b.hp = b.max_hp
					elif b.is_barricade:
						for i in [-2, -1, 1, 2]: t[2].append(game.spawn_building(b.id, f, b.cell + Vector2i(i, 0), true))
					else:
						b.build_left = 0.0
						b.active = true
						b.set_anim("idle")
						if b.is_hq: b.model.set_state("idle")
				2: for e in t[2]: _hurt(e, 0.2)
				3:
					if b.is_barricade:
						for i in [0, 1, 2]: t[2][i].take_damage(1e6, null)
					elif b.is_stronghold:
						b.take_damage(1e6, null)
						b.show_owner("")
					elif not b.is_hq: b.take_damage(1e6, null)
		if col == 3:                    # the end of the match comes with an HQ
			for t in things:
				if t[2][0] is Node and is_instance_valid(t[2][0]) and t[2][0].is_hq: t[2][0].take_damage(1e6, null)
			game.hud.visible = false
		elif col > 0:                   # alone out here they would count as cut off
			for t in things:
				if not t[2][0].is_barricade and not t[2][0].is_stronghold: t[2][0].model.set_state("idle")
		await _wait([1.0, 2.0, 6.0, 14.0][col])
		for t in things:
			var im: Image = await _cut(t[3])
			sheet.blit_rect(im, Rect2i(Vector2i.ZERO, CUT), Vector2i((t[1] * 4 + col) * CUT.x, t[0] * CUT.y))
			print("%s %s: draws %d, triangles %d" % [["build", "healthy", "hit", "destroyed"][col], ROWS[t[0]][t[1]], RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
	sheet.save_png("res://shots/building_states.png")
	# a line coming down, close
	var strip := Image.create(CUT.x * 5, CUT.y * 2, false, Image.FORMAT_RGB8)
	for k in 2:
		var f: String = ["unbound", "concord"][k]
		var c := _site(f, taken)
		taken.append(c)
		var line: Array = []
		for i in range(-2, 3): line.append(game.spawn_building(ROWS[4][k], f, c + Vector2i(0, i), true))
		game.controller.center_on(Vector2(c))
		await _wait(2.0)
		for i in [1, 2, 3]:
			line[i].last_hit_dir = Vector3.LEFT
			line[i].take_damage(1e6, null)
		var t0 := Time.get_ticks_msec()
		var n := 0
		for at in [0.1, 0.4, 0.9, 2.0, 6.0]:
			while Time.get_ticks_msec() - t0 < at * 1000.0: await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var im := get_viewport().get_texture().get_image()
			im.convert(Image.FORMAT_RGB8)
			strip.blit_rect(im, Rect2i((im.get_size() - CUT) / 2, CUT), Vector2i(n * CUT.x, k * CUT.y))
			n += 1
	strip.save_png("res://shots/barricade_falls.png")
	# heaps: gone when something is built there, out of sight while nobody of the viewer's side looks
	var st: Node = get_node("/root/World").structures
	var c2 := Vector2i(things[8][3])
	var before: int = st._fallen.size()
	var again: Node = game.spawn_building("ub_barricade", "unbound", c2, true)
	check("a new barricade takes the place of the heap", st._fallen.size() == before - 1, "%d to %d" % [before, st._fallen.size()])
	game.view_faction = "concord"
	game.factions["concord"].vis[map.idx(c2)] = 0
	again.visible = false
	again.take_damage(1e6, null)
	var heap: Node3D = st._fallen[-1][0]
	await _wait(1.0)
	check("a heap nobody saw fall stays out of sight", not heap.visible)
	game.factions["concord"].vis[map.idx(c2)] = 1
	await _wait(1.0)
	check("and shows when its cell is seen", heap.visible)
	check("a heap blocks nobody", map.passable("foot", c2) and map.passable("wheeled", c2))
	print("BUILDING STATES done, %d failed" % bad)
	get_tree().quit()
