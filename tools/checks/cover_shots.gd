extends Node
## Pictures of squads arranging themselves around cover: left a rifle squad, right an android squad, sent near (a) four foxholes,
## (b) a barricade line of eight, (c) a house, (d) open ground where foxholes are dug beside them afterwards.
## Run: timeout 250 godot --path . res://tools/checks/cover_shots.tscn -- --faction=unbound --noai --tag=after
## Pictures: shots/cover_<a..d>_<tag>.png. Also prints how many men ended up in cover.

const HOLES: Array[Vector2i] = [Vector2i(-3, -1), Vector2i(-2, 2), Vector2i(1, 3), Vector2i(2, -1)]
const Cover = preload("res://scripts/units/cover.gd")

var game: Node
var map: Node3D
var used: Array = []

func _ready() -> void:
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	_run()

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _sim(seconds: float) -> void:
	for i in int(seconds / 0.05):
		game.sim_step(0.05)
		if i % 5 == 0:
			await get_tree().process_frame

## Level open ground near the faction's HQ, free of cover of its own.
func _site(f: String) -> Vector2i:
	var hq: Vector2i = game.fac(f).hq.cell
	var best := Vector2i(-1, -1)
	var bs := 1e9
	for y in range(6, map.SIZE - 6):
		for x in range(6, map.SIZE - 6):
			var c := Vector2i(x, y)
			var dd: float = Vector2(c).distance_to(Vector2(hq))
			if dd < 7.0 or dd > Vector2(c).distance_to(Vector2(game.fac(Data.other(f)).hq.cell)) - 8.0 or used.any(func(q: Vector2i) -> bool: return Vector2(q).distance_to(Vector2(c)) < 11.0):
				continue
			var s: float = dd * 0.3
			for ob in map.cover_near(Vector2(c), 7.0):
				s += 6.0 if ob["kind"] == "tree" else (12.0 if ob["pos"].distance_to(Vector2(c)) < 4.0 else 1.0)
			for h in HOLES:
				if not map.passable("foot", c + h) or map.feature[map.idx(c + h)] != 0:
					s += 60.0
			for dy in range(-5, 6):
				for dx in range(-5, 6):
					var q := c + Vector2i(dx, dy)
					if not map.passable("foot", q) or map.lvl(q) != map.lvl(c) or map.feature[map.idx(q)] != 0:
						s += 3.0
					if not map.in_bounds(q) or game.can_place(f, game.works.barricade_of(f), q) != "":
						s += 1.0
			if s < bs:
				bs = s
				best = c
	used.append(best)
	return best

func _house(f: String) -> Dictionary:
	var hq: Vector2i = game.fac(f).hq.cell
	var best := {}
	var bd := 1e9
	for p in map.props:
		var dd: float = p["pos"].distance_to(Vector2(hq)) + map.cover_near(p["pos"], 3.0).size() * 2.0
		if p["kind"] == "ruin" and dd < bd and not used.any(func(q: Vector2i) -> bool: return Vector2(q).distance_to(p["pos"]) < 16.0):
			bd = dd
			best = p
	if best.is_empty():      # no house left on the map: the side's own HQ is one
		best = {"pos": Vector2(hq)}
	return best

func _wall(f: String, a: Vector2i, b: Vector2i) -> int:
	var n := 0
	for c: Vector2i in game.works.line(a, b):
		if map.passable("foot", c) and map.feature[map.idx(c)] == 0:
			game.spawn_building(game.works.barricade_of(f), f, c, true)
			n += 1
	map.relink_all()
	return n

func _holes(cells: Array) -> void:
	for c: Vector2i in cells:
		if map.passable("foot", c):
			map.set_feature(c, map.F_FOXHOLE)

func _picture(at: Vector2, half: String) -> Image:
	var c: Node = game.controller
	c.center_on(at)
	await _frames(10)
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	var im: Image = get_viewport().get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	return im.get_region(Rect2i(int(im.get_width() * 0.17), 0, int(im.get_width() * 0.66), im.get_height()))

func _run() -> void:
	var w := get_window()
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	w.content_scale_size = Vector2i(1920, 1080)
	await _frames(5)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 60
	map = game.map
	game.paused = true
	game.view_faction = ""
	game.fog_view.visible = false
	game.controller.apply_render_scale()
	game.controller._zoom_i = 2
	var tag := str(game.args.get("tag", "after"))
	var only := str(game.args.get("only", "abcd"))
	var teams := [["ub_rifleman", "unbound"], ["cc_android", "concord"]]
	for f in ["unbound", "concord"]:
		game.fac(f).supply = 5000.0
	for k in ["a", "b", "c", "d"]:
		if not only.contains(k):
			continue
		var work: Array = []
		for t in teams:
			var f: String = t[1]
			var g := Vector2.ZERO
			var look := Vector2.ZERO
			var todo: Array = []
			if k == "c":
				var h := _house(f)
				look = h["pos"]
				used.append(map.cell_of(look))
				g = Vector2(map.nearest_passable("foot", map.cell_of(look + (Vector2(game.fac(f).hq.cell) - look).normalized().rotated(0.9) * 2.0)))
			else:
				var o := _site(f)
				look = Vector2(o)
				g = Vector2(o)
				if k == "b":
					var back := (Vector2(game.fac(f).hq.cell) - look).normalized()
					var along := Vector2i(1, 0) if absf(back.y) > absf(back.x) else Vector2i(0, 1)
					if f == "concord":
						along = Vector2i(1, 1) if absf(back.x + back.y) < absf(back.x - back.y) else Vector2i(1, -1)
					print("  line pieces: ", _wall(f, o - along * 4, o + along * 3))
					g += back * 2.0
				else:
					todo = HOLES.map(func(h: Vector2i) -> Vector2i: return o + h)
					if k == "a":
						_holes(todo)
						todo = []
						g += Vector2(0.4, -1.0)
			var sq: RefCounted = game.spawn_squad(t[0], f, Vector2(map.nearest_passable("foot", map.cell_of(g + (Vector2(game.fac(f).hq.cell) - g).normalized() * 6.0))))
			work.append([sq, g, look, todo])
		await _sim(1.0)
		for e in work:
			e[0].order_cover(e[1])
		await _sim(12.0)
		for e in work:
			_holes(e[3])
		# until everybody stands, then a little longer
		for i in 20:
			await _sim(2.0)
			if work.all(func(e: Array) -> bool: return e[0].alive().all(func(u: Node) -> bool: return u.state_name == "idle" and not u.shifting)):
				break
		await _sim(5.0)
		await _both(work, teams, k, "%s" % tag)
		if k == "b":         # the same squads after losses: the circle must be the same
			for e in work:
				var up: Array = e[0].alive()
				up[0].die("test")
				up[1].die("test")
			await _sim(8.0)
			await _both(work, teams, "b_losses", tag)
	get_tree().quit()

func _both(work: Array, teams: Array, k: String, tag: String) -> void:
	var out: Image = null
	for i in 2:
		game.player_faction = teams[i][1]
		game.controller._select(work[i][0].alive(), false)
		var im: Image = await _picture(work[i][1], "")
		if out == null:
			out = Image.create(im.get_width() * 2 + 8, im.get_height(), false, Image.FORMAT_RGB8)
		out.blit_rect(im, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i(i * (im.get_width() + 8), 0))
		var sq: RefCounted = work[i][0]
		var foe: Vector2 = Vector2(map.hq_cells[Data.other(sq.faction)])
		var info: Array = []
		for u in sq.alive():
			info.append("%s x%.2f %s%s%s" % [u.gpos.snappedf(0.1), Cover.mult_at(map, u.post_look if u.get("post_look") != null else foe, u.gpos), u.state_name,
				" at post" if u.has_method("at_post") and u.at_post() else "", " in a hole" if map.is_dug(u.cell) else ""])
		var empty := 0
		for dy in range(-6, 7):
			for dx in range(-6, 7):
				var c: Vector2i = map.cell_of(work[i][1]) + Vector2i(dx, dy)
				if map.in_bounds(c) and map.is_dug(c) and Vector2(dx, dy).length() <= 6.0 and not game.fac(sq.faction).units.any(func(u: Node) -> bool: return u.cell == c):
					empty += 1
		info.append("circle %.2f, outside it: %d" % [sq.area(), sq.alive().filter(func(u: Node) -> bool: return u.gpos.distance_to(sq.hold_point()) > sq.area() + 0.05).size()])
		info.append("empty holes within 6 cells: %d" % empty)
		print("case %s %s sent to %s: %s" % [k, sq.uid, work[i][1], ", ".join(info)])
	out.save_png(ProjectSettings.globalize_path("res://shots/cover_%s_%s.png" % [k, tag]))
