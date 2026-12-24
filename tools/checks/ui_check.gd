extends Node
## Scripted look at the interface: fog reveal, right-click attack, enemy highlight and the icon bar.
## Input events are pushed into the viewport (the real mouse is never used); the match is paused and
## stepped from here. Run: timeout 200 godot --path . -- \
##   --faction=unbound --noai --uicheck[=grid|join|land|test|tunnel|trips|lines|orders|abilities|window|train|map|under|group|woods|menu|idle|cover]      Pictures: shots/ui_*.png

var game: Node
var c: Node
var foe_uid := "cc_android"
const DEV := 77        # marks our own events

## Real keys and clicks that land in the window must not disturb the run (a stray Tab once turned every picture black).
func _input(ev: InputEvent) -> void:
	if ev.device != DEV:
		get_viewport().set_input_as_handled()

func _ready() -> void:
	_run()

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _sim(seconds: float) -> void:
	var left := seconds
	while left > 0.0:
		for i in 10:
			game.sim_step(0.05)
			left -= 0.05
		await get_tree().process_frame

func _shot(name_: String) -> void:
	await _frames(14)
	await get_tree().create_timer(1.0).timeout      # fog easing runs on real time
	await _snap(name_)

func _snap(name_: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var p := ProjectSettings.globalize_path("res://shots/ui_%s_%s.png" % [game.player_faction, name_])
	get_viewport().get_texture().get_image().save_png(p)
	var rid := get_viewport().get_viewport_rid()
	print("SHOT %s  fps=%d  gpu %.1f ms, cpu %.1f ms at %d lines" % [p, Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(rid),
		RenderingServer.viewport_get_measured_render_time_cpu(rid), int(get_viewport().get_visible_rect().size.y * get_viewport().scaling_3d_scale)])

func _move_mouse(p: Vector2) -> void:
	c.fake_mouse = p
	var m := InputEventMouseMotion.new()
	m.position = p
	m.global_position = p
	m.device = DEV
	get_viewport().push_input(m, true)

func _button(p: Vector2, b: MouseButton, down: bool) -> void:
	_move_mouse(p)
	var e := InputEventMouseButton.new()
	e.position = p
	e.global_position = p
	e.button_index = b
	e.pressed = down
	e.device = DEV
	get_viewport().push_input(e, true)

func _click(p: Vector2, b: MouseButton) -> void:
	_button(p, b, true)
	_button(p, b, false)

func _check(what: String, ok: bool, info: String = "") -> void:
	print("%s  %s  %s" % ["PASS" if ok else "FAIL", what, info])

func _grid_point(id: String) -> Vector2:
	var gr: Control = game.hud.grid
	for i in gr.shown.size():
		if gr.shown[i]["id"] == id:
			return gr.global_position + gr._rect(i).get_center()
	return Vector2(-1, -1)

func _run() -> void:
	# fixed picture size whatever size the window manager gives the window; --fine: full 3D resolution, small HUD
	var w := get_window()
	if not game.args.has("raw"):       # --raw: the window as a player has it, in whatever shape it gets
		w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
		w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		w.content_scale_size = Vector2i(1920, 1080) if game.args.has("fine") else Vector2i(960, 540)
	await _frames(5)
	if not game.started:
		await _menu_check()
		get_tree().quit()
		return
	c = game.controller
	c.apply_render_scale()
	# a window nobody sees gets one frame a second from the desktop when it waits for vsync
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 60
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	c.fake_mouse = Vector2(480, 200)
	while DisplayServer.get_name() != "headless" and not game.hud.portraits.done:
		await get_tree().process_frame
	var pf: String = game.player_faction
	var other := Data.other(pf)
	if pf == "concord":
		foe_uid = "ub_rifleman"
	var f: RefCounted = game.fac(pf)
	# ---- icon bar
	var gr: Control = game.hud.grid
	var missing: Array = []
	for it in gr.items:
		if it["tex"] != "" and game.hud.portraits.get_tex(it["tex"]) == null:
			missing.append(it["tex"])
	if DisplayServer.get_name() != "headless":
		_check("every icon has a portrait", missing.is_empty(), str(missing))
	await _shot("1_start")
	var uid: String = Data.factions[pf]["units"][0]
	f.supply = 1000.0
	_check("no troop icons without a selected building", _grid_point(uid).x < 0)
	_click(c.to_screen(f.hq.body_pos()), MOUSE_BUTTON_LEFT)
	await _frames(3)
	_check("the HQ can be clicked, troops shown", c.trainer() == f.hq and _grid_point(uid).x > 0)
	for i in 3:
		await _frames(2)
		_click(_grid_point(uid), MOUSE_BUTTON_LEFT)
	_check("clicking an icon queues squads", f.hq.queue.size() == 3, "queue %d" % f.hq.queue.size())
	await _sim(float(Data.units[uid]["build_time"]) * 0.5)
	f.supply = 40.0
	_move_mouse(_grid_point(Data.factions[pf]["units"][1]))
	await _shot("2_grid_queue_poor")
	c._select([], false)
	await _frames(3)
	c.fake_mouse = Vector2(480, 200)
	_move_mouse(Vector2(480, 200))
	if str(game.args["uicheck"]) == "grid":
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "test":
		await _test_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "under":
		await load("res://tools/checks/under_check.gd").new().run(self, f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "tunnel":
		await _tunnel_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "lines" or str(game.args["uicheck"]) == "orders":
		if str(game.args["uicheck"]) == "lines":
			await _lines_check(f)
		else:
			await _orders_check(f)
			await _circle_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "window":
		var win := get_window()
		var show := func(t: String) -> void: print("WINDOW %s: mode %d, %s, 3D scale %.2f" % [t, win.mode, win.size, get_viewport().scaling_3d_scale])
		show.call("at the start")
		win.mode = Window.MODE_MAXIMIZED        # what a played match does at the start
		await get_tree().create_timer(2.0).timeout
		show.call("after asking for maximised")
		_key(KEY_F11)
		await get_tree().create_timer(3.0).timeout
		show.call("after F11")
		_check("F11: fullscreen", win.mode == Window.MODE_FULLSCREEN and win.size.y >= DisplayServer.screen_get_size().y, "%s on a screen of %s" % [win.size, DisplayServer.screen_get_size()])
		await _shot("fullscreen")
		_key(KEY_F11)
		await get_tree().create_timer(3.0).timeout
		show.call("after F11 again")
		_check("F11 again: a window", win.mode != Window.MODE_FULLSCREEN)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "map":
		await _map_shots(str(game.args.get("tag", "now")))
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "cover":
		await _cover_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "idle":
		await _idle_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "woods":
		await _woods_shots(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "group":
		await _group_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "train":
		await _train_check(f)
		await _site_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "abilities":
		await _abilities_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "trips":
		await _trips_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "land":
		await _land_check(f)
		get_tree().quit()
		return
	if str(game.args["uicheck"]) == "join":
		await _join_check(f)
		get_tree().quit()
		return
	# ---- fog reveal
	var sq: RefCounted = f.squads[0]
	var from: Vector2 = sq.centre()
	var hq2: Vector2 = game.factions[other].hq.gpos
	var cls := str(Data.units[sq.uid].get("move", "foot"))
	var to := Vector2(game.map.nearest_passable(cls, game.map.cell_of(from.lerp(hq2, 0.36))))
	var mid := Vector2(game.map.nearest_passable(cls, game.map.cell_of(from.lerp(hq2, 0.2))))
	c._zoom(4 - c._zoom_i)
	c.center_on(to)
	await _shot("3_fog_unexplored")
	c.center_on(from)
	await _frames(3)
	_click(c.to_screen(sq.alive()[0].body_pos()), MOUSE_BUTTON_LEFT)
	_check("click selects the squad", c.sel_squads() == [sq])
	# ---- move marker: move, attack-move, at three zoom steps, gone after a second while paused
	var zoom0: int = c._zoom_i
	for z in [0, 1, 3]:
		c._zoom(z - c._zoom_i)
		await _frames(3)
		if z == 1:
			var kf := InputEventKey.new()
			kf.keycode = KEY_F
			kf.pressed = true
			kf.device = DEV
			get_viewport().push_input(kf, true)
		_click(Vector2(620, 190), MOUSE_BUTTON_LEFT if z == 1 else MOUSE_BUTTON_RIGHT)
		_check("one marker at the click", not c.move_mark.is_empty() and c.to_screen(game.map.g2s(c.move_mark["g"])).distance_to(Vector2(620, 190)) < 4.0 and c.move_mark["attack"] == (z == 1))
		await get_tree().create_timer(0.2).timeout
		await _snap("marker_zoom%d" % z)
	await get_tree().create_timer(1.0).timeout
	await _frames(2)
	_check("marker gone after a second", c.move_mark.is_empty())
	c._zoom(zoom0 - c._zoom_i)
	sq.order_move(to, false)
	for i in 90:
		await _sim(1.0)
		if sq.centre().distance_to(to) < 1.5:
			break
	c.center_on(to)
	await _shot("4_fog_visible")
	_check("squad reached unexplored ground", sq.centre().distance_to(to) < 3.0, str(sq.centre()))
	sq.order_move(mid, false)
	await _sim(25.0)
	await _shot("5_fog_explored")
	# ---- enemies: hidden, then spotted
	var g0: Vector2 = sq.centre()
	var sight: float = float(sq.alive()[0].sight)
	var dir := (to - g0).normalized()
	var hid := Vector2(game.map.nearest_passable("foot", game.map.cell_of(g0 + dir * (sight + 5.0))))
	var esq: RefCounted = game.spawn_squad(foe_uid, other, hid)
	for e in esq.alive():
		e.weapon = null
		e.max_hp = 4000.0
		e.hp = 2600.0
	game._do_fog()
	c._zoom(1 - c._zoom_i)
	c.center_on(g0 + dir * sight * 0.6)
	await _shot("6_enemy_in_fog")
	_check("enemy hidden under fog", esq.alive().all(func(e: Node) -> bool: return not e.visible))
	# open ground in sight, 4 to 5 cells from the squad, as close to the approach line as possible
	var near := g0
	var bs := 1e9
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			var dd: float = Vector2(q).distance_to(g0)
			if dd < 4.0 or dd > 5.0 or not f.sees_cell(q) or not game.map.passable("foot", q) or game.map.terr(q) == "forest":
				continue
			var off: float = Vector2(q).distance_to(g0 + dir * 4.5)
			if off < bs:
				bs = off
				near = Vector2(q)
	esq.order_move(near, false)
	await _sim(20.0)
	for u in sq.alive():
		u.hp = u.max_hp * 0.6
	for e in esq.alive():
		e.hp = 2600.0
	await _shot("7_enemy_spotted")
	var tgt: Node = null
	for e in esq.alive():
		if e.visible:
			tgt = e
	if tgt == null:
		for e in esq.alive():
			print("  hidden: ", e.gpos, e.cell, " vis ", f.vis[e.cell.y * 64 + e.cell.x], " lvl ", e.ground_level(), " ", e.state_name, " ug ", e.underground)
		for y in range(-8, 9):
			var row := ""
			for x in range(-3, 14):
				var q: Vector2i = game.map.cell_of(sq.centre()) + Vector2i(x, y)
				row += "%d%s " % [game.map.lvl(q), "*" if f.vis[q.y * 64 + q.x] != 0 else "."]
			print(row)
	_check("faint outline on spotted enemies, none on own", esq.alive().all(func(e: Node) -> bool: return e.outline == 1) and sq.alive().all(func(u: Node) -> bool: return u.outline == 0))
	_check("enemy spotted", tgt != null, "enemy %s, squad %s, sight %.1f, wanted %s" % [str(esq.centre()), str(sq.centre()), sight, str(near)])
	if tgt == null:
		get_tree().quit()
		return
	c.center_on(sq.centre().lerp(esq.centre(), 0.5))
	await _shot("7b_enemy_and_own")
	# ---- hover, right-click, chase
	c._select(sq.alive(), false)
	var at: Vector2 = c.to_screen(tgt.body_pos()) + Vector2(14, -10)      # a sloppy aim, about 17 px off
	_move_mouse(at)
	await _frames(3)
	_check("hover finds the enemy", c.hover_foe != null and c.hover_foe.faction == other)
	await _shot("8_hover")
	_check("hover brightens the enemy squad", esq.alive().all(func(e: Node) -> bool: return e.outline == 2))
	_click(at, MOUSE_BUTTON_RIGHT)
	await _frames(3)
	await _snap("9_attack_marker")
	var n := 0
	for u in sq.alive():
		n += 1 if u.state_name == "attack" else 0
	_check("right-click: squad attacks", sq.focus == esq and n > 0, "%d of %d attacking" % [n, sq.size()])
	var hp0 := 0.0
	for e in esq.alive():
		hp0 += e.hp
	await _sim(4.0)
	var s0: Vector2 = sq.centre()
	esq.order_move(Vector2(game.map.nearest_passable("foot", game.map.cell_of(sq.centre() + (near - g0).normalized() * 11.0))), false)
	await _sim(9.0)
	c.center_on(sq.centre())
	await _shot("10_chase")
	var hp1 := 0.0
	for e in esq.alive():
		hp1 += e.hp
	_check("attackers deal damage", hp1 < hp0, "%.0f -> %.0f" % [hp0, hp1])
	var far := 0.0
	for u in sq.alive():
		far = maxf(far, u.gpos.distance_to(sq.centre()))
	_check("attackers chase and stay together", sq.centre().distance_to(s0) > 1.5 and far < 7.0, "moved %.1f, farthest member %.1f" % [sq.centre().distance_to(s0), far])
	print("UICHECK DONE")
	get_tree().quit()

## Double right-click combines squads: 3 + the starting squad into one, then a check that one click only moves.
func _join_check(f: RefCounted) -> void:
	await _sim(40.0)
	var uid: String = Data.factions[game.player_faction]["units"][0]
	var sqs: Array = f.squads.filter(func(s: RefCounted) -> bool: return s.uid == uid)
	var into: RefCounted = sqs[0]
	var spot := Vector2(game.map.nearest_passable("foot", game.map.cell_of(f.hq.gpos + Vector2(7, 1))))
	into.order_move(spot, false)
	await _sim(12.0)
	c.center_on(into.centre())
	for s in sqs.slice(1):
		c._select(s.alive(), true)
	var men := 0
	for s in sqs:
		men += s.size()
	print("squads %d, men %d" % [sqs.size(), men])
	await _frames(3)
	var at: Vector2 = c.to_screen(into.alive()[0].body_pos()) + Vector2(8, -6)
	_move_mouse(at)
	await _frames(3)
	_check("hover shows the squad as a join target", c.hover_join == into and into.alive()[0].outline == 3)
	await _shot("join_1_hover")
	_click(at, MOUSE_BUTTON_RIGHT)
	_check("one right-click is a normal move", not c.move_mark.is_empty())
	await get_tree().create_timer(0.6).timeout
	_click(at, MOUSE_BUTTON_RIGHT)
	_check("two slow clicks do not combine", not c.move_mark.is_empty())
	await get_tree().create_timer(0.1).timeout
	_click(at, MOUSE_BUTTON_RIGHT)
	_check("a double click orders the join", c.move_mark.is_empty() and not c._marks.is_empty())
	await _frames(3)
	await _snap("join_2_ordered")
	for i in 60:
		await _sim(1.0)
		if into.size() == men:
			break
	await _frames(3)
	_check("one squad holds everyone", into.size() == men and c.sel_squads() == [into] and c.sel_units().size() == men, "%d of %d, squads left %d" % [into.size(), men, f.squads.size()])
	c.fake_mouse = Vector2(480, 60)
	c.center_on(into.centre())
	await _shot("join_3_combined")
	_check("still selected as one squad", c.sel_squads() == [into] and c.sel_units().size() == men, "%d squads, %d men selected" % [c.sel_squads().size(), c.sel_units().size()])
	c._order_move(into.centre() + Vector2(6, 0), false)
	await _sim(14.0)
	c.center_on(into.centre())
	await _shot("join_4_moved")

## Land: the two halves, conversion order and progress (the ground alone shows it), base placement, minimap.
func _land_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	var pf: String = game.player_faction
	var other := Data.other(pf)
	var wid := "ub_worker" if pf == "unbound" else "cc_worker"
	c._zoom(6 - c._zoom_i)
	c.fake_mouse = Vector2(480, 60)
	for side in 2:
		game.fac(other).hq.seen_by[pf] = false
		c.center_on(Vector2(16, 49) if side == 0 else Vector2(47, 15))
		if game.fog_view != null:
			game.fog_view.visible = false
		await _shot("land_%d_%s_side" % [side + 1, ["unbound", "concord"][side]])
	if game.fog_view != null:
		game.fog_view.visible = true
	# hand over a patch on the far bank, so that the lands meet on dry ground
	var ford: Vector2i = Vector2i(43, 43)
	var mine := 1 if pf == "unbound" else 2
	var spot := Vector2i(-1, -1)
	var bd := 1e9
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			var dd := Vector2(q).distance_to(Vector2(ford))
			if m.biome[m.idx(q)] == 3 - mine and m.passable("foot", q) and dd > 3.0 and dd < bd:
				bd = dd
				spot = q
	var patch: Array = []
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			if dx * dx + dy * dy <= 16:
				patch.append(spot + Vector2i(dx, dy))
	game.territory.set_owner(patch, pf)
	var sq: RefCounted = game.spawn_squad(wid, pf, Vector2(spot))
	for i in 3:
		game.spawn_squad(Data.factions[pf]["units"][0], pf, Vector2(spot) + Vector2(i - 1, 2))
	await _sim(1.0)
	c._zoom(4 - c._zoom_i)
	c.center_on(Vector2(spot))
	await _shot("land_3_border")
	c._select(sq.alive(), false)
	var goal := Vector2i(-1, -1)
	bd = 1e9
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			var dd := absf(Vector2(q).distance_to(Vector2(spot)) - 5.5)
			if dd < bd and m.passable("foot", q) and f.sees_cell(q) and game.territory.can_convert(pf, q) == "":
				var sp: Vector2 = c.to_screen(m.g2s(Vector2(q)))
				if Rect2(200, 60, 560, 320).has_point(sp):
					bd = dd
					goal = q
	var at: Vector2 = c.to_screen(m.g2s(Vector2(goal)))
	_move_mouse(at)
	await _frames(3)
	await _shot("land_4_worker_hover")
	_click(at, MOUSE_BUTTON_RIGHT)
	await _frames(2)
	_check("right-click orders the conversion", not game.territory.progress(sq.alive()[0]).is_empty(), str(game.territory.progress(sq.alive()[0])))
	c.fake_mouse = Vector2(480, 60)
	var v0: int = game.territory.version
	var wk: Node = sq.alive()[0]
	for i in 9:
		if i > 0 and wk.worker.state == "walk":
			print("  walking: at %s, path %s, near %s" % [wk.gpos, wk.path.slice(0, 3), m.cover_near(wk.gpos, 1.0).map(func(p: Dictionary) -> String: return "%s r%.2f %s" % [p["model"], p["radius"], p["pos"]])])
		await _sim(5.0)
	var pg: Dictionary = game.territory.progress(sq.alive()[0])
	_check("land turns", game.territory.version > v0, str(pg))
	await _shot("land_5_working")
	c._select([], false)
	c.mode = "post"
	await _frames(2)
	await _shot("land_6_placing")
	c.mode = ""
	var post := ""
	for bid in Data.buildings:
		if Data.buildings[bid] is Dictionary and game.is_base(bid) and Data.buildings[bid].get("faction", "") == pf and not bid.ends_with("hq"):
			post = bid
	if post != "":
		f.supply = 5000.0
		print("post on foreign land: ", game.can_place(pf, post, goal + (goal - spot)))

func gr_item(id: String) -> Dictionary:
	for it in game.hud.grid.items:
		if it["id"] == id:
			return it
	return {}

func _key(k: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = k
	e.pressed = true
	e.device = DEV
	get_viewport().push_input(e, true)

## F2 test mode: work in progress and new orders finish at once, the other side is untouched, off restores all.
func _test_check(f: RefCounted) -> void:
	var foe: RefCounted = game.fac(Data.other(game.player_faction))
	var uid: String = Data.factions[game.player_faction]["units"][0]
	var foe_id: String = Data.factions[foe.id]["units"][0]
	f.supply = 777.0
	var foe_supply: float = foe.supply
	foe.hq.enqueue(foe_id)
	foe_supply = foe.supply
	var foe_t: float = foe.hq.queue[0]["t"]
	var squads: int = f.squads.size()
	var waiting: int = f.hq.queue.size()
	_check("off at the start, squads in progress", not game.test_mode and waiting > 0, "%d queued" % waiting)
	_key(KEY_F2)
	await get_tree().create_timer(0.7).timeout       # the top bar refreshes on a timer
	_check("F2 switches it on", game.test_mode and game.hud.top.text.contains("TEST MODE") and game.hud.top.text.contains("∞"), game.hud.top.text)
	for i in 5 - waiting:
		f.hq.enqueue(uid)
	var spot := Vector2i(-1, -1)
	var pid := ""
	for bid in Data.buildings:
		if Data.buildings[bid] is Dictionary and game.is_base(bid) and Data.buildings[bid].get("faction", "") == f.id and not bid.ends_with("hq"):
			pid = bid
	for y in 64:
		for x in 64:
			if spot.x < 0 and pid != "" and game.can_place(f.id, pid, Vector2i(x, y)) == "":
				spot = Vector2i(x, y)
	_check("a place for a post", spot.x >= 0, "%s %s" % [pid, spot])
	var err: Variant = game.place(f.id, pid, spot)
	for i in 6:
		game.sim_step(0.05)
	var post: Node = f.buildings[-1]
	_check("post stands at once", post.id == pid and post.build_left <= 0.0 and post.active, str(err))
	_check("five squads in 0.3 s", f.hq.queue.is_empty() and f.squads.size() == squads + 5, "%d -> %d" % [squads, f.squads.size()])
	_check("supply stays full", f.supply > 900000.0)
	_check("the other side is untouched", foe.supply < foe_supply + 10.0 and foe.hq.queue.size() == 1 and absf(foe_t - foe.hq.queue[0]["t"] - 0.3) < 0.01, "%.1f -> %.1f" % [foe_supply, foe.supply])
	await _shot("test_mode")
	_key(KEY_F2)
	await get_tree().create_timer(0.7).timeout       # the top bar refreshes on a timer
	_check("off gives the supply back", not game.test_mode and is_equal_approx(f.supply, 777.0) and not game.hud.top.text.contains("TEST"), "%.1f" % f.supply)
	f.hq.enqueue(uid)
	for i in 6:
		game.sim_step(0.05)
	_check("training takes its time again", f.hq.queue.size() == 1 and f.hq.queue[0]["t"] > 1.0)
	# the strikes: locked at the start, open in test mode, unlocked with one event line
	var strike: String = "napalm" if game.player_faction == "unbound" else "orbital"
	var it: Dictionary = gr_item(strike)
	game.time = 200.0
	f.cds[strike] = 280.0
	_move_mouse(_grid_point(strike))
	_check("strike locked", game.ability_ready(f.id, strike).contains("unlocks in 4:40") and game.hud.grid.tip(it).contains("4:40"), game.hud.grid.tip(it))
	await _shot("strike_locked")
	_key(KEY_F2)
	await _frames(3)
	_check("test mode opens it, not for the other side", game.unlock_left(f.id, strike) == 0.0 and game.unlock_left(foe.id, "orbital" if strike == "napalm" else "napalm") > 0.0 and game.ability_ready(f.id, strike) == "", game.ability_ready(f.id, strike))
	f.cds[strike] = 100.0
	_check("a cooldown after use stays in test mode", game.ability_ready(f.id, strike).contains("ready in 100s"))
	_key(KEY_F2)
	await _frames(3)
	_check("off locks it again", is_equal_approx(game.unlock_left(f.id, strike), 280.0))
	game.time = 479.9
	f.cds[strike] = 0.1
	await _frames(3)
	for i in 4:
		game.sim_step(0.05)
	await _frames(4)
	_check("unlocks once, with one event", game.stats.get("unlock", 0) == 1 and game.ability_ready(f.id, strike).find("unlock") < 0 and game.hud.grid._flash.has(strike))
	await _snap("strike_unlocked")

func _act_point(id: String) -> Vector2:
	var ab: Control = game.hud.actions
	for i in ab.shown.size():
		if ab.shown[i]["id"] == id:
			return ab.global_position + ab._rect(i).get_center()
	return Vector2(-1, -1)

func _ids() -> Array:
	return game.hud.actions.shown.map(func(it: Dictionary) -> String: return it["id"])

## Action row and tunnels, by clicks alone: dig, come out, send a second squad through, extra exit, refusals.
func _tunnel_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	f.supply = 2000.0
	var rifles: RefCounted = null
	var shamans: RefCounted = null
	for sq in f.squads:
		if sq.uid == "ub_rifleman":
			rifles = sq
		elif sq.uid == "ub_shaman":
			shamans = sq
	if shamans == null:
		shamans = game.spawn_squad("ub_shaman", "unbound", rifles.centre() + Vector2(2, 0))
	await _sim(1.0)
	c._zoom(4 - c._zoom_i)
	c.center_on(rifles.centre())
	await _frames(3)
	_click(c.to_screen(rifles.alive()[0].body_pos()), MOUSE_BUTTON_LEFT)
	await _frames(3)
	_check("rifle squad selected, its orders shown", c.sel_squads() == [rifles] and _ids() == ["attack_move", "hold_fire", "stop", "dig", "tunnel", "enter"], str(_ids()))
	_check("enter is grey with a reason", c.why_not("enter") != "", c.why_not("enter"))
	_move_mouse(_act_point("tunnel"))
	await _shot("act_1_rifles")
	# aim: a usable cell, a cell that cannot hold an exit, far beyond the longest tunnel
	_click(_act_point("tunnel"), MOUSE_BUTTON_LEFT)
	_check("tunnel button aims", c.mode == "tunnel")
	var from: Vector2i = rifles.alive()[0].cell
	var goal := Vector2i(-1, -1)
	var bad := Vector2i(-1, -1)
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			var sp: Vector2 = c.to_screen(m.g2s(Vector2(q)))
			if not Rect2(330, 100, 480, 340).has_point(sp) or c.map.cell_of(c.ground_at(sp)) != q:
				continue
			var n: int = maxi(absi(q.x - from.x), absi(q.y - from.y))
			var p: Dictionary = game.tunnels.preview_dig("unbound", rifles.alive(), q)
			if n >= 7 and n <= 10 and p["err"] == "" and goal.x < 0:
				goal = q
			if n >= 6 and p["bad_spot"] and not m.buildable(q) and game.tunnels.aim_dig("unbound", rifles.alive(), q)["err"] == "":
				bad = q
	var at: Vector2 = c.to_screen(m.g2s(Vector2(goal)))
	if bad.x >= 0:
		_move_mouse(c.to_screen(m.g2s(Vector2(bad))))
		await _frames(2)
		var sn: Dictionary = c.tunnel_aim()
		_check("exit snaps to usable ground", sn["err"] == "" and sn["to"] != bad and Vector2(sn["to"]).distance_to(Vector2(bad)) < 4.3, "%s -> %s" % [bad, sn["to"]])
		await _shot("act_2_aim_snapped")
	else:
		print("no unusable cell in view to test snapping")
	var far: Dictionary = game.tunnels.aim_dig("unbound", rifles.alive(), Vector2i(from.x + 1, 0))
	_check("too far: the farthest point that way", far["err"] == "" and far["cells"].size() <= 45 and far["cells"].size() > 8, "%d tiles to %s" % [far["cells"].size(), far["to"]])
	f.supply = 10.0
	_move_mouse(at)
	await _frames(3)
	_check("no money: the preview says so", c.tunnel_aim()["err"].contains("supply"), c.tunnel_aim()["err"])
	await _shot("act_3_aim_refused")
	f.supply = 2000.0
	await _frames(3)
	_check("valid preview at the cursor", c.tunnel_aim()["err"] == "" and c.tunnel_aim()["to"] == goal, "from %s to %s, cost %d" % [from, goal, int(c.tunnel_aim()["cost"])])
	await _shot("act_4_aim_valid")
	_click(at, MOUSE_BUTTON_LEFT)
	_check("one click starts the dig", c.mode == "" and game.tunnels.jobs.size() == 1 and is_equal_approx(f.supply, 1950.0), "supply %.0f" % f.supply)
	c.fake_mouse = Vector2(480, 60)
	for i in 30:
		await _sim(1.0)
		if not game.tunnels.jobs.is_empty() and game.tunnels.jobs[0]["progress"] > 3.0:
			break
	_check("progress on the button", game.hud.actions._progress("tunnel") > 0.2, "%.2f" % game.hud.actions._progress("tunnel"))
	await _shot("act_5_digging")
	var out := 0
	for i in 60:
		await _sim(1.0)
		out = rifles.alive().filter(func(u: Node) -> bool: return not u.underground and u.gpos.distance_to(Vector2(goal)) < 5.0).size()
		if out == rifles.size():
			break
	_check("the whole squad comes out at the new exit", out == rifles.size(), "%d of %d, %s" % [out, rifles.size(), str(rifles.alive().map(func(u: Node) -> String: return "%s %s" % [u.state_name, u.gpos]))])
	# a second squad goes through with one button
	c._select(shamans.alive(), false)
	await _frames(3)
	_check("shaman party: its orders shown", _ids() == ["attack_move", "hold_fire", "stop", "dig", "tunnel", "enter", "plant"], str(_ids()))
	c.center_on(shamans.centre())
	_move_mouse(_act_point("plant"))
	await _shot("act_6_shaman")
	_click(_act_point("enter"), MOUSE_BUTTON_LEFT)
	c.fake_mouse = Vector2(480, 60)
	for i in 90:
		await _sim(1.0)
		out = shamans.alive().filter(func(u: Node) -> bool: return not u.underground and u.gpos.distance_to(Vector2(goal)) < 5.0).size()
		if out == shamans.size():
			break
	_check("enter: in at the near end, out at the far end", out == shamans.size(), "%d of %d" % [out, shamans.size()])
	# right-click on the entrance next to them: back to the other end
	c.center_on(Vector2(goal))
	await _frames(3)
	var ent: Node = game.tunnels.own_entrance_near("unbound", Vector2(goal), 1.0)
	_click(c.to_screen(ent.body_pos()), MOUSE_BUTTON_RIGHT)
	for i in 90:
		await _sim(1.0)
		out = shamans.alive().filter(func(u: Node) -> bool: return not u.underground and u.gpos.distance_to(Vector2(from)) < 5.0).size()
		if out == shamans.size():
			break
	_check("right-click on the near entrance goes through as well", out == shamans.size(), "%d of %d" % [out, shamans.size()])
	# an entrance shows its own actions, and opens an extra exit
	c._select([ent], false)
	await _frames(3)
	_check("entrance: its actions", _ids() == ["tunnel", "unload", "send", "close"], str(_ids()))
	var way: Array = game.tunnels.bores.filter(func(b: Dictionary) -> bool: return b["pts"].size() > 4)[0]["pts"]
	var mid: Vector2i = m.cell_of(way[way.size() / 2])
	_click(_act_point("tunnel"), MOUSE_BUTTON_LEFT)
	_move_mouse(c.to_screen(m.g2s(Vector2(mid))))
	await _shot("act_7_extra_exit")
	_click(c.to_screen(m.g2s(Vector2(mid))), MOUSE_BUTTON_LEFT)
	await _sim(8.0)
	_check("extra exit opened", game.tunnels.entrances.filter(func(e: Node) -> bool: return e.faction == "unbound").size() == 3, "%s %s" % [mid, c.tunnel_aim()["err"]])
	c._select([f.hq], false)
	await _frames(3)
	_check("HQ: rally point", _ids() == ["rally"], str(_ids()))

## Until every one of `men` is above ground and near `at`; false when that does not happen in time.
func _arrive(men: Array, at: Vector2, seconds: float = 100.0) -> bool:
	for i in int(seconds):
		await _sim(1.0)
		if men.all(func(u: Node) -> bool: return u.alive and not u.underground and u.state_name != "tunnel" and u.gpos.distance_to(at) < 4.5):
			return true
	for u in men:
		print("   late: %s %s at %s, route %d, underground %s, path %d" % [u.id, u.state_name, u.gpos, u.route.size(), u.underground, u.path.size()])
	return false

func _rclick_at(e: Node) -> void:
	c.center_on(e.gpos)
	await _frames(3)
	_click(c.to_screen(e.body_pos()), MOUSE_BUTTON_RIGHT)

## A finished tunnel is used again and again, by the player's own clicks, until it is closed.
func _trips_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	var tn: RefCounted = game.tunnels
	f.supply = 5000.0
	f.hq.queue.clear()
	var base := Vector2(-1, -1)
	var goal := Vector2i(-1, -1)
	# the busiest place that works: most trees around both mouths
	var best := -1
	for y in range(40, 62):
		for x in range(2, 24):
			var a := Vector2i(x, y)
			var b := a + Vector2i(9, 0)
			if not m.buildable(a) or not m.buildable(b) or m.find_path("foot", m.cell_of(f.hq.gpos), b).is_empty() or m.find_path("foot", m.cell_of(f.hq.gpos), a).is_empty():
				continue
			var n: int = m.cover_near(Vector2(a), 1.5).size() + m.cover_near(Vector2(b), 1.5).size()
			if n > best and tn.line(a, b).all(func(q: Vector2i) -> bool: return m.terr(q) != "mountain"):
				best = n
				base = Vector2(a)
				goal = b
	print("mouths %s and %s with %d trees, rocks and ruins within 1.5 cells" % [base, goal, best])
	var dig: RefCounted = game.spawn_squad("ub_rifleman", "unbound", base)
	_check("dug", tn.start_dig("unbound", dig.alive(), goal) == "")
	_check("the diggers come out", await _arrive(dig.alive(), Vector2(goal)))
	var A: Node = tn.own_entrance_near("unbound", base, 1.5)
	var B: Node = tn.own_entrance_near("unbound", Vector2(goal), 1.5)
	# barricades on three sides of the far mouth
	for d in [Vector2i(1, 0), Vector2i(1, 1), Vector2i(1, -1)]:
		if m.buildable(B.cell + d):
			game.spawn_building("ub_barricade", "unbound", B.cell + d, true)
	_check("nothing can be built on a mouth", game.can_place("unbound", "ub_barricade", A.cell) != "" and game.can_place("unbound", "ub_post", A.cell + Vector2i(1, 1)) != "", game.can_place("unbound", "ub_post", A.cell + Vector2i(1, 1)))
	var mort: RefCounted = game.spawn_squad("ub_mortar", "unbound", A.gpos + Vector2(-2, 1))
	var hex: RefCounted = game.spawn_squad("ub_hexer", "unbound", A.gpos + Vector2(1, 2))
	await _sim(1.0)
	c._select(mort.alive(), false)
	await _rclick_at(A)
	_check("mortar team, right-click on the near entrance", await _arrive(mort.alive(), B.gpos))
	c._select(hex.alive(), false)
	await _rclick_at(B)
	_check("hexer, right-click on the far entrance", await _arrive(hex.alive(), B.gpos))
	c._select(hex.alive(), false)
	await _frames(3)
	_click(_act_point("enter"), MOUSE_BUTTON_LEFT)
	_check("hexer back with the enter button", await _arrive(hex.alive(), A.gpos))
	c._select(mort.alive(), false)
	await _rclick_at(B)
	_check("mortar team back, right-click on the near entrance", await _arrive(mort.alive(), A.gpos))
	# two squads at once from opposite ends
	c._select(dig.alive(), false)
	await _rclick_at(B)
	c._select(mort.alive(), false)
	await _rclick_at(A)
	_click(c.to_screen(A.body_pos()), MOUSE_BUTTON_RIGHT)      # an impatient second click
	var one: bool = await _arrive(dig.alive(), A.gpos)
	_check("two squads at once from opposite ends", one and await _arrive(mort.alive(), B.gpos))
	# a large combined squad and a crowded exit
	var big: RefCounted = dig
	for i in 3:
		var more: RefCounted = game.spawn_squad("ub_rifleman", "unbound", big.centre() + Vector2(i - 1, 1))
		more.merge_into(big)
	for i in 40:
		await _sim(1.0)
		if big.size() == 24:
			break
	for i in 2:
		game.spawn_squad("ub_rifleman", "unbound", B.gpos + Vector2(0, i - 0.5))
	c._select(big.alive(), false)
	await _rclick_at(A)
	_check("24 men in one squad, exit crowded", await _arrive(big.alive(), B.gpos, 160.0), "%d men" % big.size())
	c._select(big.alive(), false)
	await _rclick_at(B)
	_check("and back", await _arrive(big.alive(), A.gpos, 160.0))
	# a worker
	var wd: Dictionary = Data.units["ub_worker"]
	print("workers may use tunnels in the data: ", wd.get("tunnel", false))
	wd["tunnel"] = true
	var wk: RefCounted = game.spawn_squad("ub_worker", "unbound", A.gpos + Vector2(-1, 2))
	c._select(wk.alive(), false)
	await _rclick_at(A)
	_check("a worker goes through", await _arrive(wk.alive(), B.gpos))
	var jeep: RefCounted = game.spawn_squad("ub_technical", "unbound", A.gpos + Vector2(-2, 2))
	c._select(jeep.alive(), false)
	await _frames(3)
	_check("a jeep has no tunnel button", not _ids().has("enter") and not _ids().has("tunnel"), str(_ids()))
	# waiting people do not get stuck when their entrance is closed
	for u in hex.alive():
		u.order_tunnel(A, null)
	await _sim(12.0)
	_check("hexer waits inside at the near mouth", tn.waiting_at(A, "unbound").size() == 1)
	c._select([A], false)
	await _frames(3)
	_click(_act_point("close"), MOUSE_BUTTON_LEFT)
	await _sim(5.0)
	_check("one click only asks", A.alive and not tn.is_closing(A) and c.confirming_close())
	_click(_act_point("close"), MOUSE_BUTTON_LEFT)
	_check("the second click closes", tn.is_closing(A))
	await _sim(5.0)
	_check("the hexer below is not disturbed", not is_instance_valid(A) and hex.alive().all(func(u: Node) -> bool: return u.underground))
	c._select(hex.alive(), false)
	c.command("unload")
	_check("he leaves by the other mouth", await _arrive(hex.alive(), B.gpos))
	await _sim(4.0)
	_check("entrance gone, nobody inside", tn.entrances.size() == 1 and tn.component(B) == [B] and tn.inside.is_empty() and f.buildings.filter(func(b: Node) -> bool: return b.is_tunnel) == [B])
	# the last one: whoever is inside comes out there first
	for u in hex.alive():
		u.order_tunnel(B, null)
	await _sim(12.0)
	_check("last mouth closes", tn.waiting_at(B, "unbound").size() == 1 and tn.close_entrance("unbound", B) == "")
	_check("he comes out before it seals", await _arrive(hex.alive(), Vector2(goal)))
	await _sim(4.0)
	_check("no entrance left", tn.entrances.is_empty() and tn.inside.is_empty() and hex.size() == 1)
	# closing a middle exit leaves the tunnel through
	var again: RefCounted = game.spawn_squad("ub_rifleman", "unbound", base)
	tn.start_dig("unbound", again.alive(), goal)
	await _arrive(again.alive(), Vector2(goal))
	tn.open_exit("unbound", tn.jobs[0]["cells"][5] if not tn.jobs.is_empty() else m.cell_of(base.lerp(Vector2(goal), 0.5)))
	await _sim(7.0)
	var mid: Node = tn.entrances[-1]
	tn.close_entrance("unbound", mid)
	await _sim(5.0)
	c._select(again.alive(), false)
	await _frames(3)
	_click(_act_point("enter"), MOUSE_BUTTON_LEFT)
	_check("closing a middle exit leaves the tunnel through", tn.entrances.size() == 2 and tn.component(tn.entrances[0]).size() == 2 and await _arrive(again.alive(), base), "%d entrances" % tn.entrances.size())

## Presses at cell a, moves over the cells between and lets go at b.
func _drag(a: Vector2i, b: Vector2i, shot: String = "", release: bool = true) -> void:
	var pa: Vector2 = c.to_screen(game.map.g2s(Vector2(a)))
	var pb: Vector2 = c.to_screen(game.map.g2s(Vector2(b)))
	_button(pa, MOUSE_BUTTON_LEFT, true)
	for i in 6:
		_move_mouse(pa.lerp(pb, (i + 1) / 6.0))
		await get_tree().process_frame
	if shot != "":
		await _shot(shot)
	if release:
		_button(pb, MOUSE_BUTTON_LEFT, false)
		await _frames(2)

func _walls(cells: Array) -> int:
	return cells.filter(func(q: Vector2i) -> bool: return game.map.blocked.has(q)).size()

## Lines of barricades and foxholes drawn with the mouse.
func _lines_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	var w: RefCounted = game.works
	f.supply = 5000.0
	# open own ground in the explored area near the HQ: 11 x 9 cells, as free as it gets
	var hq: Vector2i = f.hq.cell
	var o := Vector2i(-1, -1)
	var best := -1
	for y in range(1, 54):
		for x in range(1, 52):
			var n := 0
			for dy in 9:
				for dx in 11:
					var q := Vector2i(x + dx, y + dy)
					if f.sees_cell(q) and game.can_place(game.player_faction, w.barricade_of(game.player_faction), q) == "":
						n += 1
			if n > best:
				best = n
				o = Vector2i(x, y)
	print("site %s: %d of 99 cells free (HQ %s)" % [o, best, hq])
	c.center_on(Vector2(o) + Vector2(5, 4))
	await _frames(3)
	var fa: String = game.player_faction
	var L := func(a: Vector2i, b: Vector2i) -> Array: return w.line(a, b)
	var plan0: Dictionary = w.plan(fa, "barricade", o, o + Vector2i(6, 0))
	var why := func(p: Dictionary) -> String: return str(p["cells"].map(func(e: Dictionary) -> String: return "%s %s" % [e["cell"], e["why"]]))
	print("site plan: ", why.call(plan0))
	_key(KEY_V)
	_check("hotkey starts placing", c.mode == "barricade")
	var before: float = f.supply
	await _drag(o, o + Vector2i(6, 0), "line_1_preview")
	_check("straight line, bad cells skipped", _walls(L.call(o, o + Vector2i(6, 0))) == plan0["count"] and plan0["count"] >= 3 and is_equal_approx(before - f.supply, plan0["cost"]), "%d of 7, cost %d" % [plan0["count"], int(before - f.supply)])
	_check("no box selection, placing over", not c.dragging and c.mode == "" and c.selection.is_empty())
	await _frames(3)
	_click(_grid_point(w.barricade_of(fa)), MOUSE_BUTTON_LEFT)
	_check("button starts placing", c.mode == "barricade")
	var plan1: Dictionary = w.plan(fa, "barricade", o + Vector2i(0, 2), o + Vector2i(4, 6))
	print("site plan, diagonal: ", why.call(plan1))
	await _drag(o + Vector2i(0, 2), o + Vector2i(4, 6))
	var dg: Array = L.call(o + Vector2i(0, 2), o + Vector2i(4, 6))
	var touching := true
	for i in dg.size() - 1:
		touching = touching and maxi(absi(dg[i].x - dg[i + 1].x), absi(dg[i].y - dg[i + 1].y)) == 1
	_check("diagonal line", _walls(dg) == plan1["count"] and _walls(dg) >= 2 and touching, "%d of %d" % [_walls(dg), dg.size()])
	var gap := false
	for i in dg.size() - 1:
		if m.blocked.has(dg[i]) and m.blocked.has(dg[i + 1]):
			var p1 := Vector2i(dg[i + 1].x, dg[i].y)
			var p2 := Vector2i(dg[i].x, dg[i + 1].y)
			for cls in ["walk", "wheeled", "tracked"]:      # on foot only by climbing over ("walk" is without)
				if m.passable(cls, p1) and m.passable(cls, p2):
					gap = gap or m.find_path(cls, p1, p2).size() <= 2
	_check("nobody slips between diagonal neighbours", not gap)
	_key(KEY_V)
	var plan2: Dictionary = w.plan(fa, "barricade", o + Vector2i(5, 2), o + Vector2i(10, 4))
	print("site plan, bent: ", why.call(plan2))
	await _drag(o + Vector2i(5, 2), o + Vector2i(10, 4))
	var bent: Array = L.call(o + Vector2i(5, 2), o + Vector2i(10, 4))
	_check("bent line", _walls(bent) == plan2["count"] and _walls(bent) >= 3, "%d of %d" % [_walls(bent), bent.size()])
	await _shot("line_2_built")
	# into an obstacle: across the HQ
	_key(KEY_V)
	c.center_on(Vector2(hq))
	await _frames(3)
	# (the start snaps to a neighbour of an existing piece when its own cell is not free)
	var start: Vector2i = w.snap(fa, "barricade", Vector2(hq + Vector2i(-4, 0)))
	print("obstacle line starts at %s, wanted %s: '%s'" % [start, hq + Vector2i(-4, 0), w.why_no_barricade(fa, hq + Vector2i(-4, 0))])
	var into: Dictionary = w.plan(fa, "barricade", start, hq + Vector2i(4, 0))
	await _drag(hq + Vector2i(-4, 0), hq + Vector2i(4, 0), "line_3_obstacle", false)
	var n0: int = m.blocked.size()
	_click(Vector2(480, 200), MOUSE_BUTTON_RIGHT)
	_check("right-click cancels everything", c.mode == "" and c.line_from == null and m.blocked.size() == n0)
	_button(Vector2(480, 200), MOUSE_BUTTON_LEFT, false)
	_key(KEY_V)
	await _drag(hq + Vector2i(-4, 0), hq + Vector2i(4, 0))
	_check("obstacle: the rest is built", into["count"] < 9 and into["count"] > 0 and m.blocked.size() == n0 + into["count"], "%d of 9" % into["count"])
	# longer than the supply
	c.center_on(Vector2(o) + Vector2(5, 4))
	await _frames(3)
	f.supply = 40.0
	var poor: Dictionary = w.plan(fa, "barricade", o + Vector2i(0, 8), o + Vector2i(8, 8))
	n0 = m.blocked.size()
	_key(KEY_V)
	await _drag(o + Vector2i(0, 8), o + Vector2i(8, 8), "line_4_poor")
	_check("as many as the supply covers", m.blocked.size() - n0 == 2 and poor["poor"] > 0 and f.supply >= 0.0 and f.supply < 15.0, "%d built, %d more wanted, %d supply left" % [m.blocked.size() - n0, poor["poor"], int(f.supply)])
	_key(KEY_V)
	f.supply = 500.0
	var near := Vector2i(-1, -1)
	for q in L.call(o, o + Vector2i(6, 0)):
		var g := Vector2(q) + Vector2(0.1, 0.35)
		if m.blocked.has(q) and w.snap(fa, "barricade", g) != q:
			near = w.snap(fa, "barricade", g)
			break
	_check("snaps beside an existing piece", near.x >= 0, str(near))
	_key(KEY_ESCAPE)
	await _seal_check(f)
	if fa != "unbound":
		return
	# foxholes: more cells than men
	var site: Dictionary = {}
	var a := Vector2i.ZERO
	for y in range(o.y - 6, o.y + 14):
		for x in range(maxi(1, o.x - 4), o.x + 10):
			var pl: Dictionary = w.plan(fa, "dig", Vector2i(x, y), Vector2i(x + 8, y))
			if site.is_empty() or pl["count"] > site["count"]:
				site = pl
				a = Vector2i(x, y)
	var sq: RefCounted = game.spawn_squad("ub_rifleman", fa, Vector2(a) + Vector2(3, 1))
	await _sim(1.0)
	c.center_on(Vector2(a) + Vector2(4, 0))
	await _frames(3)
	c._select(sq.alive(), false)
	await _frames(3)
	_click(_act_point("dig"), MOUSE_BUTTON_LEFT)
	await _drag(a, a + Vector2i(8, 0), "line_5_foxholes")
	_check("each man has a cell, the rest waits", w.orders.size() == 1 and w.orders[0]["men"].size() == mini(6, site["count"]) and w.orders[0]["todo"].size() == maxi(0, site["count"] - 6), "%d cells for %d men" % [site["count"], sq.size()])
	var dug := func() -> int: return L.call(a, a + Vector2i(8, 0)).filter(func(q: Vector2i) -> bool: return m.feature[m.idx(q)] == 1).size()
	for i in 120:
		await _sim(1.0)
		if w.orders.is_empty():
			break
	_check("the whole line is dug", dug.call() == site["count"] and site["count"] > 6, "%d of %d" % [dug.call(), site["count"]])
	await _shot("line_6_dug")
	# a new order drops the rest
	c._select(sq.alive(), false)
	w.dig(sq.alive(), [a + Vector2i(0, 3), a + Vector2i(1, 3), a + Vector2i(2, 3)])
	_key(KEY_X)
	_check("a new order cancels what is left", w.orders.is_empty())

## Defence mode, farms and datacenters, zoom, tunnel view.
func _orders_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	f.supply = 2000.0
	var sq: RefCounted = f.squads[0]
	c._zoom(0)
	c.center_on(sq.centre())
	await _frames(3)
	print("lines rendered: %d x %.2f" % [get_viewport().get_visible_rect().size.y, get_viewport().scaling_3d_scale])
	_click(c.to_screen(sq.alive()[0].body_pos()), MOUSE_BUTTON_LEFT)
	await _frames(3)
	_check("a squad can be clicked", c.sel_squads() == [sq])
	_check("fires at will at first", not sq.hold_fire and not c.holding())
	_click(_act_point("hold_fire"), MOUSE_BUTTON_LEFT)
	_check("button: holds fire", sq.hold_fire and c.holding())
	await _shot("hold_fire")
	var two: Array = f.squads.filter(func(s: RefCounted) -> bool: return s != sq and s.alive().any(func(u: Node) -> bool: return u.weapon != null and not u.d.has("kamikaze")))
	if not two.is_empty():
		c._select(sq.alive() + two[0].alive(), false)
		_key(KEY_P)
		_check("mixed selection: on for all", sq.hold_fire and two[0].hold_fire)
	_key(KEY_P)
	_check("again: off", not sq.hold_fire)
	# zoom keeps the ground under the cursor
	var at := Vector2(700, 200)
	var g0: Vector2 = c.ground_at(at)
	for b in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_button(at, b, true)
	_check("zoom goes to the cursor", c.ground_at(at).distance_to(g0) < 0.4, "%.2f cells off, size %.0f" % [c.ground_at(at).distance_to(g0), c.cam.size])
	# farm or datacenter
	c._select([], false)
	c.center_on(f.hq.gpos)
	await _frames(3)
	var eco: String = f.economy_id
	var spot := Vector2i(-1, -1)
	c._zoom(5 - c._zoom_i)
	await _frames(2)
	var tally := {}
	for dy in range(-11, 12):
		for dx in range(-11, 12):
			var t: String = game.can_place(fa, eco, f.hq.cell + Vector2i(dx, dy))
			tally[t] = int(tally.get(t, 0)) + 1
	print("site tally around the HQ: ", tally)
	for r in range(3, 11):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var q: Vector2i = f.hq.cell + Vector2i(dx, dy)
				if spot.x < 0 and game.can_place(fa, eco, q) == "" and Rect2(320, 90, 480, 340).has_point(c.to_screen(game.map.g2s(Vector2(q)))):
					spot = q
	_click(_grid_point(eco), MOUSE_BUTTON_LEFT)
	_check("build button", c.mode == "economy")
	_move_mouse(c.to_screen(game.map.g2s(Vector2(spot))))
	await _shot("economy_ghost")
	print("site for %s: %s, cursor on %s, %s" % [eco, spot, game.map.cell_of(c.ground_at(c.mouse)), game.can_place(fa, eco, spot)])
	var cost: float = f.build_cost(eco)
	var had: float = f.supply
	var inc: float = f.income()
	_click(c.to_screen(game.map.g2s(Vector2(spot))), MOUSE_BUTTON_LEFT)
	_check("placed for its price", f.economy().size() == 1 and is_equal_approx(had - f.supply, cost), "%d, the next costs %d" % [int(cost), int(f.build_cost(eco))])
	if f.economy().is_empty():
		return
	await _sim(16.0)
	_check("income rises when it is finished", f.income() > inc + 0.5, "%.1f -> %.1f" % [inc, f.income()])
	await _shot("economy_built")
	f.economy()[0].die("test")
	_check("and falls when it is lost", is_equal_approx(f.income(), inc))
	_key(KEY_TAB)
	_check("Tab without tunnels does nothing", game.xray == null or not game.xray.active)

## Rings the HQ with barricades: the piece that would close the ring is refused, for a single click and in a line.
func _seal_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	var fa: String = game.player_faction
	var bid: String = game.works.barricade_of(fa)
	var cls := "wheeled" if fa == "unbound" else "tracked"      # people on foot climb over the ring
	f.supply = 50000.0
	var hq: Vector2i = f.hq.cell
	var ring: Array = []
	var r := 4
	for k in range(-r, r):
		ring.append_array([hq + Vector2i(k, -r), hq + Vector2i(r, k), hq + Vector2i(-k, r), hq + Vector2i(-r, -k)])
	ring = ring.filter(func(q: Vector2i) -> bool: return m.in_bounds(q) and m.passable(cls, q))
	var refused: Array = []
	var why := ""
	for q in ring:
		var e: String = game.place(fa, bid, q)
		if e != "":
			refused.append(q)
			why = e if e.contains("wall off") else why
	var foe: Vector2i = m.hq_cells[Data.other(fa)]
	var out: Vector2i = m.nearest_passable(cls, hq + Vector2i(2, 0))
	_check("the last gap around the own HQ is refused", why != "" and refused.size() < ring.size() / 2, "%d of %d refused: %s" % [refused.size(), ring.size(), why])
	_check("there is still a way out", not m.find_path(cls, out, m.nearest_passable(cls, foe)).is_empty())
	var gap: Vector2i = Vector2i(-1, -1)
	for q in refused:
		if game.works.why_no_barricade(fa, q).contains("wall off"):
			gap = q
	c.set_mode("barricade")
	c.center_on(Vector2(gap))
	await _frames(3)
	var n: int = m.blocked.size()
	_move_mouse(c.to_screen(m.g2s(Vector2(gap))))
	var pl: Dictionary = game.works.plan(fa, "barricade", gap, gap)
	_check("shown red with the reason", pl["cells"][0]["state"] == 1 and str(pl["cells"][0]["why"]).contains("wall off"), pl["cells"][0]["why"])
	await _drag(gap, gap)
	# the click may snap to a free cell beside the gap; what counts is that the way out stays
	_check("a click there does not close it", not m.find_path(cls, out, m.nearest_passable(cls, foe)).is_empty(), "%d built beside it" % (m.blocked.size() - n))
	c.set_mode("")

func _select_and_aim(units: Array, at: Vector2) -> void:
	c._select(units, false)
	c.center_on(at)
	await _frames(3)

func _press(id: String) -> void:
	var p := _act_point(id)
	if p.x < 0:
		_check("button '%s' is there" % id, false, str(_ids()))
	_click(p, MOUSE_BUTTON_LEFT)

func _at_ground(g: Vector2, b: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	_click(c.to_screen(game.map.g2s(g)), b)

## Two squads of one type joined to one.
func _joined(uid: String, at: Vector2) -> RefCounted:
	var a: RefCounted = game.spawn_squad(uid, game.player_faction, at)
	var b: RefCounted = game.spawn_squad(uid, game.player_faction, at + Vector2(0.5, 0.5))
	b.merge_into(a)
	for i in 40:
		await _sim(0.5)
		if b.size() == 0:
			break
	return a

## Every ability and order button of the side, pressed with the mouse, for single and for combined squads.
func _abilities_check(f: RefCounted) -> void:
	var m: Node3D = game.map
	var fa: String = game.player_faction
	var other: String = Data.other(fa)
	f.supply = 20000.0
	c._zoom(4 - c._zoom_i)
	c.fake_mouse = Vector2(480, 60)
	var hq: Vector2 = f.hq.gpos
	var site := Vector2(m.nearest_passable("foot", Vector2i(hq) + (Vector2i(7, -5) if fa == "unbound" else Vector2i(-7, 5))))
	if fa == "unbound":
		for combined in [false, true]:
			var tag := "combined" if combined else "single"
			var sh: RefCounted = await _joined("ub_shaman", site) if combined else game.spawn_squad("ub_shaman", fa, site)
			await _sim(1.0)
			await _select_and_aim(sh.alive(), sh.centre())
			var spot := Vector2(m.nearest_passable("foot", Vector2i(sh.centre().round()) + Vector2i(1, 1)))
			_press("plant")
			_check("%s shaman party: plant aims" % tag, c.mode == "plant")
			_at_ground(spot)
			var had: int = f.buildings.filter(func(b: Node) -> bool: return b.is_crystal).size()
			var planted := func() -> int: return f.buildings.filter(func(b: Node) -> bool: return b.is_crystal and b.alive and b.gpos.distance_to(spot) < 1.5).size()
			for i in 25:
				await _sim(0.5)
				if planted.call() > 0:
					break
			_check("%s shaman party: crystal stands" % tag, planted.call() == 1, "%d men, %d crystals before" % [sh.size(), had])
			await _frames(3)
			var second: Variant = sh.ready_specialist("plant")
			_check("%s shaman party: %s" % [tag, "the second shaman is ready" if combined else "button on cooldown"], (c.why_not("plant") == "") == combined, "%s, next %s" % [c.why_not("plant"), second.ability_cd["plant"] if second != null else "-"])
			var hx: RefCounted = await _joined("ub_hexer", site + Vector2(-1, 1)) if combined else game.spawn_squad("ub_hexer", fa, site + Vector2(-1, 1))
			await _sim(1.0)
			await _select_and_aim(hx.alive(), hx.centre())
			_press("elixir")
			_check("%s hexer: elixir works at once" % tag, hx.alive().any(func(u: Node) -> bool: return u.elixir_t > 0.0 and u.ability_cd["elixir"] > 0.0), "%d of %d used theirs" % [hx.alive().filter(func(u: Node) -> bool: return u.ability_cd["elixir"] > 0.0).size(), hx.size()])
			# someone alive to curse, in sight (left to himself a Hexer curses at once)
			hx.set_hold_fire(true)
			var foe: RefCounted = game.spawn_squad("cc_commander", other, hx.centre() + Vector2(3, -2))
			await _sim(0.4)
			await _select_and_aim(hx.alive(), hx.centre())
			var t: Node = null
			for u in foe.alive():
				if u.living:
					t = u
			_press("curse")
			_check("%s hexer: curse aims" % tag, c.mode == "curse")
			var hp: float = t.hp
			_click(c.to_screen(t.body_pos()), MOUSE_BUTTON_LEFT)
			await _sim(1.5)
			_check("%s hexer: the curse bites" % tag, not t.alive or t.hp < hp, "%.0f -> %.0f, mode '%s'" % [hp, t.hp if is_instance_valid(t) else 0.0, c.mode])
			for u in foe.alive() + sh.alive() + hx.alive():
				u.die("test")
			await _sim(0.2)
		return
	# every unit icon queues its own squad
	c._select([], false)
	c.center_on(hq)
	c._select([f.hq], false)
	for uid in Data.factions[fa]["units"]:
		f.hq.queue.clear()
		await _frames(3)
		_click(_grid_point(uid), MOUSE_BUTTON_LEFT)
		_check("icon queues %s" % uid, f.hq.queue.size() == 1 and str(f.hq.queue[0]).contains(uid), "%s" % [f.hq.queue])
	f.hq.queue.clear()
	# --- Concord: sensor
	var sensors := func() -> int: return f.buildings.filter(func(b: Node) -> bool: return b.is_sensor and b.alive).size()
	c._select([], false)
	c.center_on(hq)
	await _frames(3)
	var cell := Vector2i(-1, -1)
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			if cell.x < 0 and game.can_place(fa, "cc_seismic_sensor", q) == "" and Rect2(330, 100, 480, 330).has_point(c.to_screen(m.g2s(Vector2(q)))):
				cell = q
	var price: float = f.build_cost("cc_seismic_sensor")
	var sup: float = f.supply
	_click(_grid_point("cc_seismic_sensor"), MOUSE_BUTTON_LEFT)
	_check("sensor button aims", c.mode == "sensor")
	_at_ground(Vector2(cell))
	_check("sensor placed", sensors.call() == 1 and is_equal_approx(sup - f.supply, price), "cost %.0f, next %.0f" % [price, f.build_cost("cc_seismic_sensor")])
	# post, farm and barricade buttons
	for b in [["post", str(Data.factions[fa]["post"])], ["economy", f.economy_id], ["barricade", str(Data.factions[fa]["barricade"])]]:
		c._zoom(5 - c._zoom_i)
		c.center_on(hq)
		await _frames(3)
		var pc := Vector2i(-1, -1)
		for y in 64:
			for x in 64:
				var q := Vector2i(x, y)
				if pc.x < 0 and game.can_place(fa, b[1], q) == "" and Rect2(330, 100, 480, 330).has_point(c.to_screen(m.g2s(Vector2(q)))):
					pc = q
		var n0: int = f.buildings.size() + m.blocked.size()
		_click(_grid_point(b[1]), MOUSE_BUTTON_LEFT)
		var aims: bool = c.mode == b[0]
		_at_ground(Vector2(pc))
		_check("%s button places" % b[0], aims and f.buildings.size() + m.blocked.size() > n0, "at %s" % pc)
	c._zoom(4 - c._zoom_i)
	# orbital strike: locked, then unlocked
	c.center_on(hq)
	await _frames(3)
	_click(_grid_point("orbital"), MOUSE_BUTTON_LEFT)
	_check("orbital strike is locked at first", c.mode == "", game.ability_ready(fa, "orbital"))
	game.time = 481.0
	f.cds["orbital"] = 0.0
	await _frames(3)
	var foe2: RefCounted = game.spawn_squad("ub_rifleman", other, site + Vector2(1, 1))
	game.spawn_squad("cc_recon_drone", fa, site)
	await _sim(0.3)
	c.center_on(foe2.centre())
	await _frames(3)
	_click(_grid_point("orbital"), MOUSE_BUTTON_LEFT)
	_check("unlocked: orbital strike aims", c.mode == "orbital")
	var men: int = foe2.size()
	_at_ground(foe2.centre())
	_check("strike is under way", c.mode == "" and f.cds["orbital"] > 0.0, "cooldown %.0f" % f.cds["orbital"])
	await _sim(3.0)
	_check("it hits", foe2.size() < men, "%d -> %d men" % [men, foe2.size()])
	for u in foe2.alive():
		u.die("test")
	# every kind of squad, single and combined: each button it shows does what it says
	for uid in Data.factions[fa]["units"]:
		for combined in [false, true]:
			var sq: RefCounted = await _joined(uid, site) if combined else game.spawn_squad(uid, fa, site)
			await _sim(0.5)
			await _select_and_aim(sq.alive(), sq.centre())
			var ids := _ids()
			var bad: Array = []
			var to := Vector2(m.nearest_passable("foot", Vector2i(sq.centre().round()) + Vector2i(-2, 2)))
			for b in ["hold_fire", "dive"]:
				if ids.has(b):
					var was: bool = sq.hold_fire
					_press(b)
					if sq.hold_fire == was:
						bad.append(b)
					_press(b)
			if ids.has("attack_move"):
				_press("attack_move")
				_at_ground(to)
				if c.mode != "" or not sq.alive().any(func(u: Node) -> bool: return u.state_name != "idle"):
					bad.append("attack_move")
			await _frames(3)
			_press("stop")
			await _sim(0.1)
			if sq.alive().any(func(u: Node) -> bool: return u.state_name == "move"):
				bad.append("stop")
			if ids.has("refuel"):
				for u in sq.alive():
					u.fuel = u.max_fuel * 0.4
				_press("refuel")
				if not sq.alive().all(func(u: Node) -> bool: return u.state_name == "refuel"):
					bad.append("refuel order")
				for i in 40:
					await _sim(0.5)
					if sq.alive().all(func(u: Node) -> bool: return u.fuel > u.max_fuel * 0.6):
						break
				if not sq.alive().all(func(u: Node) -> bool: return u.fuel > u.max_fuel * 0.5):
					bad.append("refuelling")
			if sq.max_size > 1:
				sq.alive()[-1].die("test")
				for u in sq.alive():
					u.order_stop()
				game.fac(fa).hq.build_left = 0.0
				for u in sq.alive():
					u.gpos = Vector2(m.nearest_passable("foot", Vector2i(hq) + Vector2i(-2, 2)))
				await _sim(0.3)
				await _select_and_aim(sq.alive(), sq.centre())
				var n1: int = sq.size()
				if _ids().has("reinforce"):
					_press("reinforce")
					await _sim(0.2)
					if sq.size() != n1 + 1:
						bad.append("reinforce (%s)" % c.why_not("reinforce"))
				else:
					bad.append("no reinforce button")
			_check("%s%s: every button works" % [uid, " combined" if combined else ""], bad.is_empty(), "%s  %s" % [str(ids), "FAILED: " + str(bad) if not bad.is_empty() else ""])
			for u in sq.alive():
				u.die("test")
			await _sim(0.1)
	# worker: convert
	var wk: RefCounted = game.spawn_squad("cc_worker", fa, site)
	await _sim(0.5)
	var goal := Vector2i(-1, -1)
	var bd := 1e9
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			if Vector2(q).distance_to(site) < bd and m.passable("foot", q) and game.territory.can_convert(fa, q) == "":
				bd = Vector2(q).distance_to(site)
				goal = q
	await _select_and_aim(wk.alive(), Vector2(goal))
	_press("convert")
	_check("worker: convert aims", c.mode == "convert")
	_at_ground(Vector2(goal))
	_check("worker: conversion ordered", not game.territory.progress(wk.alive()[0]).is_empty(), str(goal))
	# combine button
	var s1: RefCounted = game.spawn_squad("cc_android", fa, site)
	var s2: RefCounted = game.spawn_squad("cc_android", fa, site + Vector2(2, 2))
	await _sim(0.3)
	await _select_and_aim(s1.alive() + s2.alive(), site)
	_press("combine")
	for i in 30:
		await _sim(0.5)
		if s1.size() == 0 or s2.size() == 0:
			break
	_check("combine button", maxi(s1.size(), s2.size()) == 8, "%d and %d men" % [s1.size(), s2.size()])
	# a known tunnel mouth: androids may enter
	var e1: Node = game.spawn_building("ub_tunnel_entrance", other, m.nearest_passable("foot", Vector2i(site) + Vector2i(2, -1)), true)
	var e2: Node = game.spawn_building("ub_tunnel_entrance", other, m.nearest_passable("foot", Vector2i(site) + Vector2i(-6, 3)), true)
	game.tunnels.bore_now(other, e1.gpos, e2.gpos)
	e1.seen_by[fa] = true
	e2.seen_by[fa] = true
	var s3: RefCounted = game.spawn_squad("cc_android", fa, e1.gpos + Vector2(1, 1))
	for q in f.squads:
		q.set_hold_fire(true)      # firing at will they shoot the tunnel mouth down
	await _sim(0.3)
	await _select_and_aim(s3.alive(), s3.centre())
	_press("enter")
	_check("androids go through a found tunnel", await _arrive(s3.alive(), e2.gpos))
	c._select([f.hq], false)
	c.center_on(hq)
	await _frames(3)
	_press("rally")
	_at_ground(hq + Vector2(-3, 3))
	_check("HQ: rally point", f.hq.rally != null and f.hq.rally.distance_to(hq + Vector2(-3, 3)) < 1.0, str(f.hq.rally))

## The squad circle follows the men on the way, rests on the ground they hold, and losses do not move it.
func _circle_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	var ov: Node = null
	for n in game.hud.find_children("*", "Control", true, false):
		if n.get("circles") != null:
			ov = n
	c.set_mode("")
	c._zoom(3 - c._zoom_i)
	var from := Vector2(game.map.nearest_passable("foot", Vector2i(f.hq.gpos) + Vector2i(4, -4)))
	if fa != "unbound":
		from = Vector2(game.map.nearest_passable("foot", Vector2i(f.hq.gpos) + Vector2i(-4, 4)))
	var uid: String = Data.factions[fa]["units"][0]
	var sq: RefCounted = await _joined(uid, from)
	await _sim(2.0)
	await _select_and_aim(sq.alive(), sq.centre())
	var to := Vector2(game.map.nearest_passable("foot", Vector2i(from.lerp(Vector2(32, 32), 0.35))))
	sq.order_move(to)
	var worst := 0.0
	var jump := 0.0
	var last: Vector2 = ov.circles[sq]["at"]
	for i in 240:
		game.sim_step(1.0 / 60.0 * 4.0)
		await get_tree().process_frame
		var at: Vector2 = ov.circles[sq]["at"]
		jump = maxf(jump, at.distance_to(last))
		last = at
		if i > 60 and not ov.circles[sq]["rest"]:
			worst = maxf(worst, at.distance_to(sq.centre()))
	for i in 40:
		await _sim(0.5)
		if ov.circles[sq]["rest"] and sq.alive().all(func(u: Node) -> bool: return u.state_name == "idle"):
			break
	await _frames(120)
	_check("circle: with the men on the way", worst < 0.3, "at most %.2f cells off, biggest step in a frame %.2f" % [worst, jump])
	var at0: Vector2 = ov.circles[sq]["at"]
	_check("circle: on the held point after arriving", at0.distance_to(sq.hold_point()) < 0.05 and at0.distance_to(to) < 0.05, "men's middle is %.2f away" % sq.centre().distance_to(at0))
	c.center_on(at0)
	await _shot("circle_1_arrived")
	var was: Vector2 = sq.centre()
	var ms: Array = sq.alive()
	ms.sort_custom(func(a: Node, b: Node) -> bool: return a.gpos.x < b.gpos.x)
	for i in 3:
		ms[i].die("test")
	await _sim(1.0)
	await _frames(60)
	_check("circle: losses do not move it", ov.circles[sq]["at"].distance_to(at0) < 0.02, "the men's middle moved %.2f" % sq.centre().distance_to(was))
	await _shot("circle_2_losses")
	# stop: every man holds his own spot, the circle stays in their middle, also when the first man dies
	sq.order_stop()
	await _frames(120)
	var at1: Vector2 = ov.circles[sq]["at"]
	_check("circle: around all men after a stop", at1.distance_to(sq.centre()) < 0.6)
	sq.alive()[0].die("test")
	await _sim(0.5)
	await _frames(60)
	_check("circle: and it stays there", ov.circles[sq]["at"].distance_to(at1) < 0.02)

func _hover(g: Vector2, up: float = 0.1) -> Vector2:
	var p: Vector2 = c.cam.unproject_position(game.map.g2s(g) + Vector3(0, up, 0))
	c.fake_mouse = p
	await _frames(3)
	return p

## Cover on order, manual guns, growing buildings: what the cursor announces and what the right-click does.
func _cover_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	var side := 1 if fa == "unbound" else -1
	var m: Node3D = game.map
	f.hq.queue.clear()
	for sq in f.squads.duplicate():
		for u in sq.alive():
			u.die("test")
	var id := "ub" if fa == "unbound" else "cc"
	var o := Vector2i(-1, -1)
	for r in range(6, 50):
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				var q := Vector2i(f.hq.gpos) + Vector2i(dx, dy)
				if o.x < 0 and Rect2i(6, 6, 52, 52).has_point(q) and [Vector2(2.4, 2.4), Vector2(0, -1.6), Vector2(1, 2)].all(func(v: Vector2) -> bool: return m.cover_near(Vector2(q) + v, 1.2).is_empty()) and range(-2, 4).all(func(x: int) -> bool: return range(-2, 4).all(func(y: int) -> bool: return m.in_bounds(q + Vector2i(x, y)) and m.passable("tracked", q + Vector2i(x, y)) and m.lvl(q + Vector2i(x, y)) == m.lvl(q) and not m.is_dug(q + Vector2i(x, y)))):
					o = q
	_check("a free field", o.x >= 0, str(o))
	for i in 3:
		game.spawn_building(id + "_barricade", fa, o + Vector2i(i - 1, 0), true)
	m.set_feature(o + Vector2i(-2, 3), m.F_FOXHOLE)
	var u0: String = Data.factions[fa]["units"][0]
	var sq: RefCounted = game.spawn_squad(u0, fa, Vector2(o) + Vector2(1, 3))
	c.center_on(Vector2(o) + Vector2(0, 1))
	c.cam.size = 34.0
	await _sim(1.0)
	c._select(sq.alive(), false)
	await _hover(Vector2(o) + Vector2(2.4, 2.4))
	_check("open ground says nothing", c.hover_cover.is_empty() and c.hover_foe == null, "%s %s" % [c.hover_cover.get("g"), m.cover_near(c.ground_at(c.mouse), 1.6)])
	var p: Vector2 = await _hover(Vector2(o), 0.6)
	_check("own barricade: take cover, no target", not c.hover_cover.is_empty() and c.hover_foe == null)
	var want: Array = c.hover_cover["squads"][0][2].map(func(x: Dictionary) -> Vector2: return x["g"]) if not c.hover_cover.is_empty() else []
	_check("a place for every man", want.size() == sq.size(), str(want.size()))
	await _shot("cover_1_hover")
	_click(p, MOUSE_BUTTON_RIGHT)
	_check("the click orders cover", sq.in_cover)
	await _sim(9.0)
	var off := 0
	for u in sq.alive():
		if not want.any(func(w: Vector2) -> bool: return w.distance_to(u.gpos) < 0.4):
			off += 1
	_check("the men are where the rings were", off == 0, "%d elsewhere" % off)
	await _hover(Vector2(o) + Vector2(3, 3))
	await _shot("cover_2_taken")
	p = await _hover(Vector2(o) + Vector2(0, -1.6))
	_check("the ground behind the barricade is ordinary", c.hover_cover.is_empty(), "%s from %s %s" % [c.hover_cover.get("g"), o, m.cover_near(c.ground_at(c.mouse), 1.6)])
	_click(p, MOUSE_BUTTON_RIGHT)
	_check("the click there is a move", not sq.in_cover and sq.goal.distance_to(Vector2(o) + Vector2(0, -1.6)) < 0.6)
	await _sim(8.0)
	_check("they are on the other side", sq.centre().y < o.y, str(sq.centre() - Vector2(o)))
	p = await _hover(Vector2(o) + Vector2(-2, 3))
	_check("a foxhole: take cover", not c.hover_cover.is_empty())
	# a manual gun
	var gun: Node = game.spawn_building(id + "_gun", fa, o + Vector2i(3, 3), true)
	game.guns.add(gun, Vector2(1, -1) * side)
	await _sim(0.5)
	await _hover(Vector2(o) + Vector2(-1, 2))
	await _shot("gun_1_near")
	p = await _hover(gun.gpos, 0.6)
	_check("a free gun: man it", c.hover_gun == gun and c.hover_cover.is_empty() and c.hover_foe == null)
	await _shot("gun_2_hover")
	_click(p, MOUSE_BUTTON_RIGHT)
	_check("the click orders it", sq.gun == gun)
	await _sim(9.0)
	_check("a man is at it", gun.manned)
	await _hover(gun.gpos, 0.6)
	_check("taken: the cursor says nothing about it", c.hover_gun == null)
	await _hover(Vector2(o) + Vector2(-1, 2))
	await _shot("gun_3_manned")
	var other: RefCounted = game.spawn_squad("ub_worker" if fa == "unbound" else "cc_worker", fa, Vector2(o) + Vector2(-1, 1)) if Data.units.has(id + "_worker") else null
	_click(await _hover(Vector2(o) + Vector2(1, 2)), MOUSE_BUTTON_RIGHT)
	_check("a move order leaves the gun", sq.gun == null and not gun.manned)
	if other != null:
		await _sim(0.3)
		c._select(other.alive(), false)
		await _hover(gun.gpos, 0.6)
		_check("workers cannot man it: nothing is said", c.hover_gun == null)
	# a growing post
	var at := o + Vector2i(0, 6) * side
	at = m.nearest_passable("tracked", at)
	var post: Node = game.spawn_building(str(Data.factions[fa]["post"]), fa, at, true)
	c.center_on(post.gpos)
	c._select([post], false)
	await _sim(1.0)
	_click(await _hover(post.gpos + Vector2(3, 0)), MOUSE_BUTTON_RIGHT)
	await _frames(10)
	print("post: ", game.forts.info(post))
	_check("the post shows step and time", game.hud._sel_text().contains("Fortified"), game.hud._sel_text().replace("\n", " | "))
	await _shot("grow_1_post")

## The button that goes to squads with nothing to do.
func _idle_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	var m: Node3D = game.map
	var ib: Control = game.hud.idle
	f.hq.queue.clear()
	for sq in f.squads.duplicate():
		for u in sq.alive():
			u.die("test")
	await _sim(0.2)
	await get_tree().create_timer(0.5).timeout
	_check("hidden without squads", ib.shown.is_empty())
	var u0: String = Data.factions[fa]["units"][0]
	var hq := Vector2i(f.hq.gpos)
	var way := 1 if fa == "unbound" else -1
	var sqs: Array = []
	for d in [Vector2i(5, -6), Vector2i(12, -12), Vector2i(14, -2)]:
		sqs.append(game.spawn_squad(u0, fa, Vector2(m.nearest_passable("foot", hq + d * way))))
	await _sim(12.0)
	await get_tree().create_timer(0.5).timeout
	_check("three squads stand about", ib.idle.size() == 3, str(ib.idle.size()))
	var seen: Array = []
	for i in 4:
		_click(ib.global_position + Vector2(17, 17), MOUSE_BUTTON_LEFT)
		await _frames(2)
		var s: RefCounted = c.sel_squads()[0]
		_check("click %d selects one and goes there" % (i + 1), c.sel_squads().size() == 1 and c.target_g().distance_to(s.centre()) < 1.0)
		seen.append(sqs.find(s))
	_check("one after the other, then again from the start", seen == [0, 1, 2, 0], str(seen))
	c.fake_mouse = Vector2(480, 60)
	await _shot("idle_1_three")
	sqs[1].order_move(sqs[1].centre() + Vector2(8, -8) * way)
	await _sim(0.5)
	await get_tree().create_timer(0.5).timeout
	_check("a squad on the move does not count", ib.idle.size() == 2)
	_key(KEY_COMMA)
	_check("the key does the same and skips it", c.sel_squads() == [sqs[2]])
	if fa == "unbound":
		var a: Vector2i = m.nearest_passable("foot", Vector2i(sqs[2].centre().round()))
		var tn: RefCounted = game.tunnels
		var e1: Node = game.spawn_building("ub_tunnel_entrance", fa, a + Vector2i(1, 1), true)
		var e2: Node = game.spawn_building("ub_tunnel_entrance", fa, m.nearest_passable("foot", a + Vector2i(-7, 2)), true)
		tn.bore_now(fa, e1.gpos, e2.gpos)
		var mid: Vector2 = e1.gpos.lerp(e2.gpos, 0.5)
		sqs[2].order_move(mid, false, [], true)
		await _sim(0.5)
		await get_tree().create_timer(0.5).timeout
		_check("on the way through a tunnel is busy", not ib.idle.has(sqs[2]))
		for i in 80:
			await _sim(0.5)
			if sqs[2].below() and not ib.busy(sqs[2], game.time):
				break
		ib.count()
		await _sim(2.0)
		await get_tree().create_timer(0.5).timeout
		c._select([], false)
		if c.below():
			game.xray.toggle()
		ib._last = null
		var found := false
		for i in 3:
			_key(KEY_COMMA)
			if c.sel_squads() == [sqs[2]]:
				found = true
				break
		_check("a squad waiting below: the view goes down to it", found and c.below(), "found %s, %s" % [found, sqs[2].alive().map(func(u: Node) -> Array: return [u.state_name, u.underground])])
		c.fake_mouse = Vector2(480, 60)
		await _shot("idle_2_below")
		_key(KEY_COMMA)
		_check("and up again for the next one", not c.below() and c.sel_squads() != [sqs[2]])
	c._select([f.hq], false)
	await get_tree().create_timer(0.5).timeout
	_check("clear of the build icons", range(game.hud.grid.shown.size()).all(func(i: int) -> bool: return not Rect2(game.hud.grid.global_position + game.hud.grid._rect(i).position, game.hud.grid._rect(i).size).intersects(ib.get_global_rect())))
	c.center_on(f.hq.gpos)
	await _shot("idle_3_hq")

func _menu_button(text: String) -> Button:
	for b in game.hud.menu.find_children("*", "Button", true, false):
		if b.text == text or b.text.begins_with(text):
			return b
	return null

func _menu_click(text: String) -> void:
	var p: Vector2 = _menu_button(text).get_global_rect().get_center()
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.position = p
		e.global_position = p
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.device = DEV
		get_viewport().push_input(e, true)
	await _frames(2)

## The first screen: each level is clicked and a match started; F5 after it brings the screen back with the same level.
## Run without --faction.
func _menu_check() -> void:
	DirAccess.remove_absolute("user://settings_check.cfg")
	game.hud.menu.queue_free()
	game.hud.show_menu()
	await _frames(3)
	_check("the first time Easy is chosen", game.hud.level == "easy" and _menu_button("Easy").button_pressed)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://shots/ui_menu.png")
	for id in ["hard", "normal", "easy"]:
		var side: String = "concord" if id == "normal" else "unbound"
		await _menu_click(Data.difficulty["levels"][id]["name"])
		await _menu_click("Play " + str(Data.factions[side]["name"]))
		_check("%s: the match starts with it" % id, game.started and game.player_faction == side and game.difficulty == id, "%s, %s" % [game.player_faction, game.difficulty])
		_check("%s: the opponent plays it" % id, game.level(Data.other(side)) == Data.difficulty["levels"][id])
		game.hud.toggle_help()
		_check("%s: the help names it" % id, game.hud.help.text.ends_with(Data.difficulty["levels"][id]["name"]))
		await _frames(5)
		game.over = true
		_key(KEY_F5)
		await _frames(5)
		game = get_tree().current_scene
		_check("%s: F5 keeps it" % id, not game.started and game.hud.level == id and _menu_button(Data.difficulty["levels"][id]["name"]).button_pressed)

## Pictures of a wood before and after a farm, a barricade line and a tunnel mouth are built in it. The rules are in --probe=map.
func _woods_shots(f: RefCounted) -> void:
	var at := Vector2i(21, 32)
	f.supply = 5000.0
	game.fog_view.visible = false
	f.explored.fill(1)
	f.vis.fill(1)
	game.spawn_building(Data.factions[f.id]["post"], f.id, at + Vector2i(6, 0), true).active = true
	c._zoom(3 - c._zoom_i)
	c.center_on(Vector2(at))
	c.fake_mouse = Vector2(480, 60)
	var seen := func() -> int: return game.map.world.veg.trees.filter(func(t: Array) -> bool: return t[2] >= 1.0 and maxf(absf(t[1].x / 4.0 - 0.5 - at.x), absf(t[1].z / 4.0 - 0.5 - at.y)) < 1.5).size()
	var n0: int = seen.call()
	await _shot("woods_1_before")
	_check("farm in a wood", game.place(f.id, f.economy_id, at) == "")
	f.vis.fill(1)
	print("barricades: %d" % game.works.build(f.id, at + Vector2i(-2, 3), at + Vector2i(2, 3)))
	game.spawn_building("ub_tunnel_entrance", f.id, at + Vector2i(-3, 0), true)
	_check("no tree left on its ground", n0 > 0 and seen.call() == 0, "%d -> %d" % [n0, seen.call()])
	await _sim(16.0)
	await _shot("woods_2_after")

## Several squads ordered to one point: their circles lie side by side, near the point, on the same bank and not past it.
func _group_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	var m: Node3D = game.map
	var uid: String = Data.factions[fa]["units"][0]
	var foe: Vector2 = game.fac(Data.other(fa)).hq.gpos
	var hq: Vector2 = f.hq.gpos
	var sqs: Array = []
	for i in 4:
		sqs.append(game.spawn_squad(uid, fa, Vector2(m.nearest_passable("foot", Vector2i(hq.lerp(foe, 0.14)) + Vector2i(i % 2, i / 2) * 2))))
	await _sim(1.0)
	# all over the map
	var tried := 0
	var lapped := 0
	var bad: Array = []
	var worst := 0.0
	var ms := 0.0
	for y in range(3, 62, 4):
		for x in range(3, 62, 4):
			var q := Vector2i(x, y)
			if not m.passable("foot", q):
				continue
			tried += 1
			var g := Vector2(q)
			var t0 := Time.get_ticks_usec()
			var at: Array = game.squad_spots(g, sqs)
			ms = maxf(ms, (Time.get_ticks_usec() - t0) / 1000.0)
			var lap := false
			for i in at.size():
				worst = maxf(worst, at[i].distance_to(g))
				if not m.passable("foot", m.cell_of(at[i])) or (at[i] - g).dot((foe - g).normalized()) > 0.7 and foe.distance_to(g) > 1.0:
					bad.append([q, at[i], "ground or past the point"])
				if m.find_path("foot", q, m.cell_of(at[i])).size() > at[i].distance_to(g) * 1.3 + 3.0:
					bad.append([q, at[i], "a long way round"])
				for k in i:
					lap = lap or at[i].distance_to(at[k]) < 6.8
			lapped += int(lap)
			if not at.any(func(p: Vector2) -> bool: return p == g):
				bad.append([q, "nobody on the point"])
	_check("4 squads, points all over the map", bad.is_empty(), "%d points, farthest squad %.1f cells, circles overlap at %d, slowest %.1f ms %s" % [tried, worst, lapped, ms, str(bad.slice(0, 6))])
	# with the mouse
	c._zoom(5 - c._zoom_i)
	var men: Array = []
	for sq in sqs:
		men.append_array(sq.alive())
	c._select(men, false)
	var to := Vector2(m.nearest_passable("foot", Vector2i(hq.lerp(foe, 0.3))))
	c.center_on(to)
	await _frames(3)
	_at_ground(to, MOUSE_BUTTON_RIGHT)
	for i in 80:
		await _sim(0.5)
		if men.all(func(u: Node) -> bool: return u.state_name == "idle"):
			break
	await _frames(60)
	c.fake_mouse = Vector2(480, 60)
	await _shot("group_1_arrived")
	var near := 1e9
	var out := 0
	for sq in sqs:
		for o in sqs:
			if o != sq:
				near = minf(near, sq.hold_point().distance_to(o.hold_point()))
		for u in sq.alive():
			out += int(u.gpos.distance_to(sq.hold_point()) > sq.area() + 0.1)
	# where the next free place is far (Concord's point: 12.5 cells), the circles may overlap a little instead
	_check("they stand side by side, every man in his circle", near > (6.8 if fa == "unbound" else 4.8) and out == 0, "closest circles %.1f apart, %d outside, on the point: %s" % [near, out, sqs.any(func(s: RefCounted) -> bool: return s.hold_point().distance_to(to) < 0.7)])
	# combining from there
	_press("combine")
	for i in 60:
		await _sim(0.5)
		if sqs.any(func(s: RefCounted) -> bool: return s.size() == men.size()):
			break
	_check("they still combine", sqs.any(func(s: RefCounted) -> bool: return s.size() == men.size()), str(sqs.map(func(s: RefCounted) -> int: return s.size())))

## Training at the HQ or a post: picking, queues, where squads appear, refusals, refund, hotkeys, strongholds.
func _train_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	var fd: Dictionary = Data.factions[fa]
	var u0: String = fd["units"][0]
	var ov: Vector2 = Vector2(480, 60)
	c.fake_mouse = ov
	f.supply = 20000.0
	f.hq.queue.clear()
	c._zoom(3 - c._zoom_i)
	# a post toward the enemy, with a squad standing in front of it
	var post: Node = null
	var bd := 1e9
	var at := Vector2i(-1, -1)
	var foe: Vector2 = game.fac(Data.other(fa)).hq.gpos
	for y in 64:
		for x in 64:
			var q := Vector2i(x, y)
			if game.can_place(fa, fd["post"], q) == "" and Vector2(q).distance_to(foe) < bd:
				bd = Vector2(q).distance_to(foe)
				at = q
	post = game.spawn_building(fd["post"], fa, at, false)
	c.center_on(post.gpos)
	await _sim(0.2)
	_click(c.to_screen(post.body_pos()), MOUSE_BUTTON_LEFT)
	await _frames(3)
	_check("a post under construction can be selected", c.trainer() == post)
	_key(KEY_1)
	_check("it refuses with the reason", post.queue.is_empty() and game.hud._msgs[-1]["t"].contains("construction"), game.hud._msgs[-1]["t"])
	post.build_left = 0.01
	await _sim(0.2)
	_check("the post works", post.working())
	var guard: RefCounted = game.spawn_squad(u0, fa, post.gpos + Vector2(1.0, 1.0))
	await _sim(1.0)
	c._select([], false)
	# the whole body of the building answers, also between the men
	for spot in [["foot", post.position], ["middle", post.body_pos()], ["roof", post.position + Vector3(0, post.bar_h * 0.7, 0)]]:
		c._select([], false)
		var w: Vector2 = c.to_screen(spot[1])
		_click(w, MOUSE_BUTTON_LEFT)
		var first: bool = c.trainer() == post
		if not first:
			_click(w, MOUSE_BUTTON_LEFT)
		_check("post picked at its %s with men in front" % spot[0], c.trainer() == post, "first click" if first else "second click")
	c._select([], false)
	_click(c.to_screen(guard.alive()[0].body_pos()), MOUSE_BUTTON_LEFT)
	_check("a man in front can still be picked", c.sel_squads() == [guard])
	# hotkeys
	_key(KEY_H)
	var seen: Vector2 = c.target_g()
	_check("H selects the HQ, the view stays", c.trainer() == f.hq and c.target_g().distance_to(post.gpos) < 1.5)
	_key(KEY_H)
	_check("H again goes there", c.target_g().distance_to(f.hq.gpos) < 1.5, "from %s" % seen)
	_key(KEY_PERIOD)
	_check("the next key steps to the post and shows it", c.trainer() == post and c.target_g().distance_to(post.gpos) < 1.5)
	await _frames(3)
	# own queue for each building
	_click(_grid_point(u0), MOUSE_BUTTON_LEFT)
	_key(KEY_1)
	_check("icon and number key train at the post", post.queue.size() == 2 and f.hq.queue.is_empty())
	_key(KEY_H)
	await _frames(3)
	_click(_grid_point(fd["units"][1]), MOUSE_BUTTON_LEFT)
	_check("the HQ has its own queue", f.hq.queue.size() == 1 and post.queue.size() == 2 and game.hud.grid._queue(u0)[1] == 0)
	await _sim(float(Data.units[u0]["build_time"]) * 0.6)
	_key(KEY_PERIOD)
	c.center_on(post.gpos)
	await _shot("train_1_post")
	c._select([], false)
	await _shot("train_2_unselected")
	var known: Array = f.squads.duplicate()
	await _sim(float(Data.units[u0]["build_time"]) * 0.5)
	var fresh: Array = f.squads.filter(func(q: RefCounted) -> bool: return not known.has(q) and q.uid == u0)
	_check("the squad appears at the post", fresh.size() == 1 and fresh[0].centre().distance_to(post.gpos) < 3.5, "%.1f cells away" % (fresh[0].centre().distance_to(post.gpos) if not fresh.is_empty() else -1.0))
	# beside the building, for both kinds
	for b in [f.hq, post]:
		var inside := 0
		for i in 6:
			var sq: RefCounted = game.spawn_squad(u0, fa, game.exit_spot(b, u0))
			var r: float = float(b.d["footprint"]) + 0.6
			for u in sq.alive():
				if absf(u.gpos.x - b.gpos.x) < r and absf(u.gpos.y - b.gpos.y) < r:
					inside += 1
			for u in sq.alive():
				u.die("test")
		_check("%s: nobody appears inside it" % b.d["name"], inside == 0, "%d men" % inside)
	# rally point of this building only
	c._select([post], false)
	c.center_on(post.gpos)
	await _frames(3)
	var goal := Vector2(game.map.nearest_passable("foot", Vector2i(post.gpos) + Vector2i(4, -3)))
	_click(c.to_screen(game.map.g2s(goal)), MOUSE_BUTTON_RIGHT)
	_check("rally point at the post", post.rally != null and post.rally.distance_to(goal) < 0.6 and f.hq.rally == null)
	await _shot("train_3_rally")
	known = f.squads.duplicate()
	await _sim(float(Data.units[u0]["build_time"]) + 12.0)
	fresh = f.squads.filter(func(q: RefCounted) -> bool: return not known.has(q) and q.uid == u0)
	_check("the next squad gathers there", not fresh.is_empty() and fresh[0].centre().distance_to(goal) < 3.0)
	# boats
	if fd["units"].has("ub_patrol_boat"):
		for b in [f.hq, post]:
			var wet: bool = game.map.nearest_water(b.cell, 7).x >= 0
			var no: String = b.train_problem("ub_patrol_boat")
			_check("boats at the %s: %s" % [b.d["name"], "water near" if wet else "refused"], (no == "") == wet, no)
		var bank := Vector2i(-1, -1)
		for y in 64:
			for x in 64:
				if bank.x < 0 and game.map.buildable(Vector2i(x, y)) and game.map.nearest_water(Vector2i(x, y), 3).x >= 0:
					bank = Vector2i(x, y)
		var dock: Node = game.spawn_building(fd["post"], fa, bank, true)
		dock.active = true
		_check("boats at a post on the river", dock.train_problem("ub_patrol_boat") == "" and game.map.passable("boat", game.map.cell_of(game.exit_spot(dock, "ub_patrol_boat"))), dock.train_problem("ub_patrol_boat"))
		dock.die("test")
		c._select([post], false)
	# cut off, then lost: refund
	_key(KEY_1)
	var q0: int = post.queue.size()
	post.active = false
	_key(KEY_1)
	_check("a post that is cut off refuses", post.queue.size() == q0 and q0 == 1 and game.hud._msgs[-1]["t"].contains("cut off"), game.hud._msgs[-1]["t"])
	await _shot("train_4_cut_off")
	_check("the AI's call skips it", game.trainer_near(fa, post.gpos, u0) == f.hq)
	post.active = true
	_check("and finds it again", game.trainer_near(fa, post.gpos, u0) == post)
	var had: float = f.supply
	post.die("test")
	await _frames(3)
	_check("a lost post refunds its queue", is_equal_approx(f.supply - had, float(Data.units[u0]["cost"])), "+%d" % int(f.supply - had))
	_check("and its troop icons are gone", c.trainer() == null and _grid_point(u0).x < 0)
	_key(KEY_1)
	_check("number keys without a building only explain", f.hq.queue.is_empty() and game.hud._msgs[-1]["t"].contains("Select your HQ"), game.hud._msgs[-1]["t"])
	for it in ["post", "economy", "barricade"]:
		c.command(it)
		_check("%s can be placed without a selection" % it, c.mode == it)
		c.set_mode("")

## Strongholds: marker on the minimap, claim progress over the building, no troops, no fight with a neutral one.
func _site_check(f: RefCounted) -> void:
	var fa: String = game.player_faction
	_check("three strongholds", game.strongholds.size() == 3)
	if game.strongholds.is_empty():
		return
	c._zoom(3 - c._zoom_i)
	game.hud.toggle_help()
	await _shot("help")
	game.hud.toggle_help()
	var s: Node = game.strongholds[1]
	c._select([], false)
	c.center_on(s.gpos)
	await _shot("site_1_neutral")
	var spot := Vector2(game.map.nearest_passable("foot", Vector2i(s.gpos) + (Vector2i(-3, 1) if fa == "unbound" else Vector2i(3, -1))))
	var sq: RefCounted = game.spawn_squad(Data.factions[fa]["units"][0], fa, spot)
	sq.order_move(spot)
	for i in 80:
		await _sim(0.25)
		if s.claim_part > 0.45:
			break
	_check("claim under way", s.claim_by == fa and s.claim_part > 0.4, "%s %.2f" % [s.claim_by, s.claim_part])
	await _shot("site_2_claiming")
	var full: float = s.hp
	s.hp = s.max_hp * 0.6
	c._zoom(2 - c._zoom_i)
	await _shot("site_2b_both_bars")
	s.hp = full
	c._zoom(3 - c._zoom_i)
	for i in 80:
		await _sim(0.5)
		if s.faction == fa:
			break
	_check("claimed", s.faction == fa)
	await _shot("site_3_claimed")
	_check("seen on the minimap as own", game.hud.mini._held.get(s, "") == fa)
	c._select([s], false)
	await _shot("site_4_selected")
	_check("no troops are trained there", c.trainer() == null and _grid_point(Data.factions[fa]["units"][0]).x < 0)

## Pictures of the Unbound land without fog and interface (--tag=before): everything, both halves of it, and places near by.
func _map_shots(tag: String) -> void:
	game.fog_view.visible = false
	game.hud.root.visible = false
	for v in [["all", Vector2(17, 47), -1], ["130_north", Vector2(12, 34), 7], ["130_south", Vector2(28, 52), 7],
			["46_hq", Vector2(11, 52), 5], ["46_main", Vector2(20, 42), 5], ["46_ford", Vector2(18, 24), 5], ["46_middle", Vector2(33, 36), 5], ["46_south", Vector2(34, 53), 5],
			["26_hq", Vector2(10, 53), 2], ["26_main", Vector2(22, 41), 2], ["26_west", Vector2(9, 28), 2], ["26_ford", Vector2(43, 47), 2]]:
		c._zoom((v[2] if v[2] >= 0 else 7) - c._zoom_i)
		c.center_on(v[1])
		if v[2] < 0:
			c.cam.size = 210.0
		game.hud.root.visible = false
		await _frames(20)
		await _snap("map_%s_%s" % [tag, v[0]])
