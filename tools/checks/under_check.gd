extends RefCounted
## --uicheck=under: the underground played with clicks: dig, stand, widen, dig on, open an exit from below, fight. Pictures shots/ui_*_under_*.png

var ui: Node
var c: Node
var game: Node

func _at(g: Vector2) -> Vector2:
	return c.to_screen(c.ground.g2s(g))

func _wait(f: Callable, seconds: float) -> bool:
	for i in int(seconds * 2.0):
		await ui._sim(0.5)
		if f.call():
			return true
	return false

func run(ui_: Node, f: RefCounted) -> void:
	ui = ui_
	c = ui.c
	game = ui.game
	var m: Node3D = game.map
	var tn: RefCounted = game.tunnels
	var lv: Node3D = tn.level
	if str(game.args.get("part", "")) == "plan":
		await _plan(f)
		return
	var t0 := Time.get_ticks_usec()
	for i in 200:
		tn.tick(0.05)
	var t1 := Time.get_ticks_usec()
	for i in 200:
		game.xray._process(0.016)
	print("COST with nobody below, surface shown: tunnels.tick %.4f ms a step, the view %.4f ms a frame" % [(t1 - t0) / 200000.0, (Time.get_ticks_usec() - t1) / 200000.0])
	f.supply = 5000.0
	f.hq.queue.clear()
	var base := Vector2i(-1, -1)
	var goal := Vector2i(-1, -1)
	for y in range(40, 60):
		for x in range(3, 24):
			var a := Vector2i(x, y)
			var b := a + Vector2i(11, -3)
			if base.x < 0 and m.buildable(a) and m.buildable(b) and game.can_build_field("unbound", a) == "" and game.can_build_field("unbound", b) == "" and not m.find_path("foot", a, b).is_empty() and tn.line(a, b).all(func(q: Vector2i) -> bool: return m.terr(q) != "mountain"):
				base = a
				goal = b
	print("tunnel from %s to %s" % [base, goal])
	var one: RefCounted = game.spawn_squad("ub_rifleman", "unbound", Vector2(base) + Vector2(1, 1))
	c.center_on(Vector2(base))
	c._select(one.alive(), false)
	await ui._sim(0.5)
	c.set_mode("tunnel")
	c.center_on(Vector2(goal))
	await ui._frames(3)
	ui._click(_at(Vector2(goal)), MOUSE_BUTTON_LEFT)
	c.center_on(Vector2(base))
	ui._check("the dig starts", tn.jobs.size() == 1)
	ui._check("the view follows the diggers down", await _wait(func() -> bool: return c.below(), 25.0))
	await _wait(func() -> bool: return tn.jobs.is_empty() or tn.jobs[0]["progress"] > 6.0, 40.0)
	if not tn.jobs.is_empty():
		c.center_on(tn.jobs[0]["head"])
	await ui._shot("under_1_dig")
	c._zoom(-1)
	await ui._shot("under_1_dig_close")
	print("heaps ", game.xray._spoil.map(func(h: Node3D) -> String: return "%s %s %s" % [h.visible, h.position, h.scale]), " head ", tn.jobs[0]["head"] if not tn.jobs.is_empty() else null)
	c._zoom(1)
	ui._check("the squad comes out, the view with it", await _wait(func() -> bool: return tn.jobs.is_empty() and one.alive().all(func(u: Node) -> bool: return not u.underground) and not c.below(), 60.0), str(one.alive().map(func(u: Node) -> String: return "%s %s" % [u.state_name, u.underground])))
	c.set_mode("")
	await _plan(f)
	# down there by a click into the tunnel
	var mid := Vector2(base).lerp(Vector2(goal), 0.5)
	c._select(one.alive(), false)
	ui._key(KEY_TAB)
	c.center_on(mid)
	await ui._frames(3)
	ui._check("Tab shows the underground", c.below())
	ui._click(_at(mid), MOUSE_BUTTON_RIGHT)
	var there := func() -> bool: return one.alive().all(func(u: Node) -> bool: return u.underground and u.state_name == "idle" and u.gpos.distance_to(mid) < 3.0)
	ui._check("right-click in the tunnel: they go down and stand there", await _wait(there, 60.0), str(one.alive().map(func(u: Node) -> String: return "%s %s" % [u.state_name, u.gpos])))
	await ui._sim(2.0)
	var close := 9.0
	for u in one.alive():
		for w in one.alive():
			if u != w:
				close = minf(close, u.gpos.distance_to(w.gpos))
	ui._check("every man has his own place on the floor", close > 0.3 and one.alive().all(func(u: Node) -> bool: return lv.passable("", u.cell)), "closest %.2f" % close)
	await ui._shot("under_2_stand")
	c._select([], false)
	ui._click(c.to_screen(one.alive()[0].body_pos()), MOUSE_BUTTON_LEFT)
	ui._check("a click selects them", c.sel_squads() == [one])
	# wider, and on from here
	ui._key(KEY_G)
	ui._check("G below: widen", c.mode == "widen", c.mode)
	ui._click(_at(mid), MOUSE_BUTTON_LEFT)
	ui._check("a chamber is dug", tn.jobs.size() == 1 and await _wait(func() -> bool: return tn.jobs.is_empty(), 40.0) and lv.field[lv.idx(lv.cell_of(mid))] < -0.9)
	var side := mid + Vector2(1, 7)
	ui._key(KEY_T)
	c.center_on(side)
	await ui._frames(3)
	ui._move_mouse(_at(side))
	await ui._frames(2)
	await ui._shot("under_3_aim")
	ui._click(_at(side), MOUSE_BUTTON_LEFT)
	ui._check("a gallery is dug on from the chamber", tn.jobs.size() == 1 and await _wait(func() -> bool: return tn.jobs.is_empty(), 60.0) and lv.space(Vector2(m.cell_of(side))) == lv.space(mid), str(tn.jobs.size()))
	ui._check("they stay below", one.alive().any(func(u: Node) -> bool: return u.underground) and c.below())
	# up from below
	var n: int = tn.entrances.size()
	for g in tn.bores[-1]["pts"]:
		var q: Vector2i = m.cell_of(g)
		if tn.preview_exit("unbound", q)["err"] == "":
			ui._key(KEY_T)
			c.center_on(Vector2(q) + Vector2(1, 1))
			await ui._frames(3)
			ui._move_mouse(_at(Vector2(q)))
			await ui._frames(3)
			print("exit at ", q, " aim ", c.tunnel_aim())
			ui._click(_at(Vector2(q)), MOUSE_BUTTON_LEFT)
			break
	await ui._sim(7.0)
	ui._check("an exit is opened from below", tn.entrances.size() == n + 1)
	# the enemy comes in through a mouth he found
	var B: Node = tn.own_entrance_near("unbound", Vector2(goal), 1.5)
	B.seen_by["concord"] = true
	var bots: RefCounted = game.spawn_squad("cc_android", "concord", B.gpos + Vector2(1, 0))
	bots.set_hold_fire(true)      # else they shoot the mouth down
	c._select(one.alive(), false)
	c.center_on(mid)
	await ui._frames(3)
	ui._click(_at(mid), MOUSE_BUTTON_RIGHT)
	await _wait(there, 30.0)
	bots.set_hold_fire(false)
	bots.order_move(mid, true, [], true)
	ui._check("the enemy is seen when he comes into sight", await _wait(func() -> bool: return bots.alive().any(func(u: Node) -> bool: return u.visible and u.underground), 60.0))
	c.center_on(mid + Vector2(1.5, -0.4))
	c._zoom(-1)
	await ui._sim(1.0)
	for i in 3:
		await ui._sim(0.5)
		await ui._frames(2)
	await ui._snap("under_4_fight")
	await ui._sim(2.5)
	await ui._frames(20)
	await ui._snap("under_5_fight")
	ui._check("the fight ends", await _wait(func() -> bool: return bots.size() == 0 or one.size() == 0, 60.0), "%d men, %d androids left" % [one.size(), bots.size()])
	# blood: a layer of its own down here; what lies on the surface right above must not show, nor the other way round
	var st: Node = World.stains
	ui._check("blood below goes into the lasting layer", st.below.count > 0 and get_decals() == 0, "%d marks, %d decals" % [st.below.count, get_decals()])
	var over := Vector2(base).lerp(Vector2(goal), 0.2)
	st.mark(st.BLOOD, "blood0", m.g2s(over), Vector2(4, 4), 0.0)
	print("4 m of blood on the surface only, at ", over, ", marks of the fight below around ", mid)
	await ui._shot("under_6_after")
	c._zoom(2)
	c.center_on(mid)
	await ui._shot("under_7_wide")
	# cost
	for i in 5:
		game.spawn_squad("ub_rifleman", "unbound", Vector2(base) + Vector2(1, 1)).order_move(mid, false, [], true)
	await ui._sim(40.0)
	var t := Time.get_ticks_usec()
	for i in 200:
		tn.tick(0.05)
	var tick := (Time.get_ticks_usec() - t) / 200000.0
	var men: Array = tn.inside.duplicate()
	t = Time.get_ticks_usec()
	for i in 100:
		for u in men:
			u.tick(0.05)
	print("COST with %d below: tunnels.tick %.3f ms, their own ticks %.3f ms a step" % [men.size(), tick, (Time.get_ticks_usec() - t) / 100000.0])
	ui._key(KEY_TAB)
	ui._check("Tab: back to the surface", not c.below())
	await ui._shot("under_8_surface")

## The plan of the surface in the earth: every sign at three zooms. Alone: --uicheck=under --part=plan
func _plan(f: RefCounted) -> void:
	var m: Node3D = game.map
	game.xray.set_active(true)
	var o: Vector2i = m.cell_of(f.hq.gpos) + Vector2i(9, 0)
	var samples: Array = []
	for u in [["ub_farm", Vector2i(-2, 2)], ["cc_post", Vector2i(2, -2)], ["cc_datacenter", Vector2i(5, 9)], ["ub_post", Vector2i(9, 5)]]:
		var e: Node = game.spawn_building(u[0], str(Data.buildings[u[0]]["faction"]), o + u[1], true)
		e.seen_by[game.player_faction] = true
		samples.append(e)
	game.xray._plan_t = 0.0
	var z: int = c._zoom_i
	for u in [["farm_relay", Vector2(o)], ["data_post", Vector2(o + Vector2i(7, 7))], ["hq", f.hq.gpos], ["stronghold", Vector2(m.stronghold_cells[1])]]:
		for k in ([2, 4, 5] if u[0].contains("_") else [2]):
			c._zoom(k - c._zoom_i)
			c.center_on(u[1])
			await ui._frames(20)
			await ui._shot("under_9_plan_%s_%d" % [u[0], int(c.cam.size)])
	c._zoom(z - c._zoom_i)
	for e in samples:
		e.die("closed")
	game.xray.set_active(false)

## Plain decals on the tunnel floors (they would be thrown away beyond a limit).
func get_decals() -> int:
	return ui.get_node("/root/Fx")._decals.filter(func(d: Variant) -> bool: return is_instance_valid(d) and d.position.y < -75.0).size()
