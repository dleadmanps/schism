extends "res://scripts/world/bench.gd"
## Real AI-against-AI match in a fixed 1920x1080 viewport (owner: world): fast-forwards the simulation to --minute=N, looks at
## the busiest fight the viewing side can see, then measures at normal speed and with one part switched off at a time.
## --fight --noai instead stages a big fight (50 units, explosions, land converting) and measures at zoom 26 and 46.
## Run: timeout 400 godot --path . --resolution 1920x1080 scenes/world/match_bench.tscn -- --autoplay --view=unbound --minute=6 [--zoom=2] [--shots_to=shots]
var game: Node

func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	world = get_node("/root/World"); fx = get_node("/root/Fx")
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		o[kv[0]] = kv[1] if kv.size() > 1 else "1"
		if kv[0] == "opt": world.opts[kv[1].split(":")[0]] = str_to_var(kv[1].split(":")[1])
	shots = str(o.get("shots_to", ""))
	await get_tree().process_frame
	svp = SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	svp.msaa_3d = get_viewport().msaa_3d
	add_child(svp)
	var tr := TextureRect.new()
	tr.texture = svp.get_texture(); tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	add_child(tr)
	RenderingServer.viewport_set_measure_render_time(svp.get_viewport_rid(), true)
	game = load("res://scenes/main.tscn").instantiate()
	if game.get("args") == null:
		print("B| ERROR: game.gd does not load")
		get_tree().quit(1)
		return
	game.args["scale"] = "1"          # the controller derives its scale from the window, which is often tiled small; here it is 1080 lines
	svp.add_child(game)
	await _secs(2.0)
	if game.get("controller") == null:
		print("B| ERROR: the game did not start, see the errors above (somebody's file does not parse?)")
		get_tree().quit(1)
		return
	cam = game.controller.cam
	game.controller.fake_mouse = Vector2(960, 540)      # a real mouse at the picture's corner would scroll the view away
	_zoom_to(int(o.get("zoom", "2")))
	await measure("match start", 2.0)
	if o.has("edge"):                 # pictures of the map edge: left corner and top corner of the screen's diamond
		_zoom_to(4)
		for c in [Vector2(0, 63), Vector2(0, 0), Vector2(63, 20)]:
			game.controller.center_on(c)
			await _secs(1.0)
			_snap("edge_%d_%d" % [c.x, c.y])
	if o.has("blood"):
		await _blood(o.blood == "debug")
		return
	if o.has("fight"):
		await _fight(o)
		return
	var until := float(o.get("minute", "6")) * 60.0
	game.paused = true
	while game.time < until and not game.over:
		await _forward(until)
	# up to three more minutes, until the viewing side sees a fight
	var spot := _busiest()
	while spot.enemies < 3 and game.time < until + 180.0 and not game.over:
		await _forward(game.time + 5.0)
		spot = _busiest()
	game.controller.center_on(spot.at)
	print("B| minute %.1f, over %s, looking at %s: %d own units and %d visible enemies within 8 cells, %d %% of the ground there in sight, 3D scale %.2f" % [game.time / 60.0,
		game.over, spot.at, spot.own, spot.enemies, spot.seen * 100.0, svp.scaling_3d_scale])
	if spot.own == 0 or spot.seen < 0.5 or game.over:
		print("B| WARNING: no running match with units in sight, these numbers do not stand for play")
	await _secs(1.5)
	game.paused = false
	await measure("match, all on", 6.0)
	_snap("match")
	game.paused = true
	var sim := 0.0; var worst := 0.0
	for i in 100:
		var t0 := Time.get_ticks_usec(); game.sim_step(0.02)
		var d := (Time.get_ticks_usec() - t0) / 1000.0
		sim += d; worst = maxf(worst, d)
		if i % 5 == 0: await get_tree().process_frame
	print("B| simulation: %.2f ms per step of 0.02 s, worst %.2f" % [sim / 100.0, worst])
	await measure("simulation paused", 2.0)
	var t := toggles()
	t.erase("units"); t.erase("glow"); t.erase("terrain tess")
	t["fog pass"] = func(on): if game.fog_view != null: game.fog_view.visible = on
	t["hud"] = func(on): game.hud.visible = on
	t["units"] = func(on): game.units_layer.visible = on
	t["outlines"] = func(on): for e in game.entities: if is_instance_valid(e) and e.has_method("set_outline") and e.faction != game.view_faction and e.get("squad") != null: e.set_outline(1 if on else 0)
	for k in t:
		t[k].call(false)
		await measure("paused -" + k, 1.2)
		t[k].call(true)
	print("BENCH DONE")
	get_tree().quit()

func _zoom_to(i: int) -> void:
	game.controller._zoom(i - game.controller._zoom_i)

func _forward(until: float) -> void:
	var t := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t < 200 and game.time < until and not game.over: game.sim_step(0.05)
	await get_tree().process_frame

## The place with most fighting that the viewing side can see: around one of its own units, visible enemies count three times.
func _busiest() -> Dictionary:
	var vf: String = game.view_faction if game.view_faction != "" else "unbound"
	var best := {"at": Vector2(game.map.hq_cells[vf]), "own": 0, "enemies": 0, "seen": 0.0}
	var top := -1.0
	var list: Array = game.entities.filter(func(e): return e.alive and e.get("squad") != null and game.visible_to(vf, e))
	for a in list:
		if a.faction != vf: continue
		var own := 0; var foe := 0; var mid := Vector2.ZERO
		for b in list:
			if a.gpos.distance_to(b.gpos) < 8.0:
				mid += b.gpos
				if b.faction == vf: own += 1
				else: foe += 1
		mid /= float(own + foe)
		var seen := _seen(vf, mid)
		var score := own + foe * 3.0
		if seen >= 0.5 and score > top:
			top = score; best = {"at": mid, "own": own, "enemies": foe, "seen": seen}
	return best

func _seen(f: String, at: Vector2) -> float:
	var n := 0; var k := 0
	for y in range(-6, 7):
		for x in range(-6, 7):
			var c := Vector2i(at) + Vector2i(x, y); n += 1
			if c.x >= 0 and c.y >= 0 and c.x < 64 and c.y < 64 and game.factions[f].vis[c.y * 64 + c.x] != 0: k += 1
	return float(k) / n

## A staged big fight with the real units and rules (--fight --noai): 40 to 60 units kept alive around one open place, explosions,
## two workers' worth of land converting. Measured at zoom 26 and 46.
var _spot := Vector2.ZERO
var _staging := false
var _side := 0

func _fight(o: Dictionary) -> void:
	var top := -1e9
	for y in range(10, 54):
		for x in range(10, 54):
			var n := 0.0
			for dy in range(-6, 7):
				for dx in range(-7, 8):
					if game.map.passable("foot", Vector2i(x + dx, y + dy)): n += 1.0
			n -= Vector2(x - 32, y - 32).length() * 0.8
			if n > top:
				top = n; _spot = Vector2(x, y)
	for i in 60:
		if _here() >= 50: break
		_reinforce()
	for f in ["unbound", "concord"]:
		game.spawn_unit("ub_worker" if f == "unbound" else "cc_worker", f, Vector2(game.map.nearest_passable("foot", Vector2i(_spot) + Vector2i(0, 5 if f == "unbound" else -5))))
	if o.has("kami"):             # the kamikaze's blast between real units, beside a shell of size 1 for comparison
		_zoom_to(2)
		game.controller.center_on(_spot)
		await _secs(2.5)
		for k in ["hit", "air"]:
			var at: Vector3 = game.map.g2s(_spot + Vector2(1.1, 1.6))
			fx.kamikaze_blast(at + Vector3.UP * (4.0 if k == "air" else 0.0), k == "air")
			if k == "hit": fx.explosion(game.map.g2s(_spot + Vector2(3.6, -0.6)), 1.0)
			var t0 := 0.0
			for t in [0.07, 0.3, 0.9, 2.2]:
				await _secs(t - t0)
				t0 = t
				_snap("kami_%s_%d" % [k, int(t * 100)])
			await _secs(3.0)
		get_tree().quit()
		return
	_staging = true
	_run_fight()
	for z in [2, 4]:
		_zoom_to(z)
		game.controller.center_on(_spot)
		await _secs(3.0)
		var n0 := _here()
		await measure("fight, zoom %d m" % int(cam.size), 8.0)
		print("B|   units %d to %d, 3D scale %.2f, ground in sight %d %%" % [n0, _here(), svp.scaling_3d_scale, _seen(game.view_faction, _spot) * 100.0])
		_snap("fight_%d" % int(cam.size))
	# what each part costs: every line is measured between two of "all on", because a fight is never twice the same
	var um: GDScript = load("res://scripts/art/unit_model.gd")
	var passes := {}
	for path in um._mats: for src in um._mats[path]: passes[um._mats[path][src]] = um._mats[path][src].next_pass
	var living := func(c: Callable): for e in game.entities: if e.alive and e.get("squad") != null and e.get("model") != null: c.call(e)
	var bodies := func(c: Callable): for b in fx._bodies: if is_instance_valid(b): c.call(b)
	var t := {
		"simulation": func(on): game.paused = not on,
		"fx node": func(on): fx.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED,
		"units: _process": func(on): living.call(func(e): e.set_process(on)),
		"units: animation": func(on): living.call(func(e): if e.model.get("player") != null: e.model.player.active = on),
		"units: ragdolls": func(on):
			if not on: bodies.call(func(b): if b.has_method("_freeze_ragdoll") and b.ragdolled: b._freeze_ragdoll())
			um._slots = 0 if on else (1 << um.RAG_SLOTS) - 1,
		"units: living drawn": func(on): living.call(func(e): e.model.visible = on),
		"units: bodies drawn": func(on): bodies.call(func(b): b.visible = on),
		"units: contour + hidden pass": func(on): for m in passes: m.next_pass = passes[m] if on else null,
		"units: contact shadows": func(on): living.call(func(e): if e.model.get("_shadow") != null: e.model._shadow.visible = on),
		"fog pass": func(on): game.fog_view.visible = on,
	}
	if o.has("quick"): t = {}
	# at a quarter of the resolution each way the graphics card never limits, so these are processor milliseconds, and another program on the
	# card (somebody playing the game from the editor, say) does not spoil them
	game.controller.render_scale = 0.25
	for z in [2, 4]:
		_zoom_to(z)
		game.controller.center_on(_spot)
		await _secs(1.0)
		await measure("%d m, low res: all on" % int(cam.size), 2.5)
		var before := main_ms
		_load()
		for k in t:
			t[k].call(false)
			await measure("%d m: -%s" % [int(cam.size), k], 2.0)
			var without := main_ms
			t[k].call(true)
			await _secs(0.4)
			await measure("%d m: all on" % int(cam.size), 2.0)
			var after := main_ms
			print("D| %d m  %-30s costs %5.2f ms of the main thread" % [int(cam.size), k, (before + after) * 0.5 - without])
			before = after
		await _parts()
	print("BENCH DONE")
	get_tree().quit()

## --blood: a match's worth of marks (1000 deaths) over the map, a fresh killing ground in the middle, fresh and dried, on grass, on
## Concord soil and on the bridge; then what the layer costs with the marks shown and not, and what stamping costs.
func _blood(o_debug := false) -> void:
	var art: Node = get_node("/root/Art")
	var st: Node = world.stains
	var view: String = game.view_faction
	if o_debug:
		await _blood_checks()
		get_tree().quit()
		return
	game.view_faction = ""
	game.fog_view.visible = false
	var spots := {"grass": Vector2(20, 40), "concord": Vector2(44, 20)}
	var best := {"grass": -1, "concord": -1}
	for y in range(8, 56):
		for x in range(8, 56):
			var n := 0
			for dy in range(-3, 4): for dx in range(-3, 4): n += int(world.kind_cell(x + dx, y + dy) == world.K.GRASS)
			var land := "concord" if world.biome.concord_cell(x, y) else "grass"
			if n > best[land]: best[land] = n; spots[land] = Vector2(x, y)
	for c in world._decks: spots["bridge"] = Vector2(c)
	for i in 1000:              # old marks everywhere
		var p: Vector3 = world.cell_pos(Vector2(rng.randf_range(4, 59), rng.randf_range(4, 59)))
		st.pool(st.BLOOD if i % 2 else st.OIL, "blood%d" % (i % 3), p, 2.0, i, 0.1)
		for k in 6: st.mark(st.BLOOD if i % 2 else st.OIL, "blood%d" % (k % 3), p + Vector3(rng.randf_range(-3, 3), 0, rng.randf_range(-3, 3)), Vector2.ONE * rng.randf_range(0.3, 0.8), k, 0.95)
	var peak := 0.0
	while not st._queue.is_empty() or not st._pools.is_empty():
		var t0 := Time.get_ticks_usec()
		await get_tree().process_frame
		peak = maxf(peak, (Time.get_ticks_usec() - t0) / 1000.0)
	print("B| stamping %d marks: longest frame %.1f ms" % [st.count, peak])
	fx._now += 200.0
	for k in spots:
		var at: Vector3 = game.map.g2s(spots[k])
		for i in 8:
			var u: Node3D = art.unit("ub_rifleman" if i % 3 else "cc_android", i)
			game.units_layer.add_child(u)
			u.position = at + Vector3((i % 4) * 2.6 - 4.0, 0, (i / 4) * 3.0 - 1.5) * (0.4 if k == "bridge" else 1.0)
			u.position.y = world.height_at(u.position)
			fx.gore_death(u.position, Vector3(1, 0, 0.4).rotated(Vector3.UP, i), u, 1.0 if i % 2 else 2.5)
	await _secs(8.0)
	for age in ["fresh", "dry"]:
		if age == "dry": fx._now += 100.0
		await _secs(0.5)
		for k in spots:
			for z in [0, 2, 4]:
				_zoom_to(z)
				game.controller.center_on(spots[k])
				await _secs(0.4)
				_snap("blood_%s_%s_%d" % [k, age, int(cam.size)])
	for z in [2, 4]:
		_zoom_to(z)
		game.controller.center_on(spots.grass)
		for i in 3:
			for on in [true, false]:
				for m in st._mats + [st.overlay]: st._set_param(m, &"stain_on", on)
				await measure("%d m, marks %s" % [int(cam.size), "shown" if on else "off"], 2.0)
	game.view_faction = view
	get_tree().quit()

## --blood=debug: reads the stain texture back and checks the rules (fog, craters, conversion, a new match).
func _blood_checks() -> void:
	var st: Node = world.stains
	var fs: RefCounted = game.factions[game.view_faction]
	game.paused = true
	var c := Vector2i(-1, -1)
	for y in range(10, 54):
		for x in range(10, 54):
			if c.x < 0 and world.kind_cell(x, y) == world.K.GRASS and fs.vis[y * 64 + x] == 0: c = Vector2i(x, y)
	var p: Vector3 = world.cell_pos(Vector2(c))
	var read := func() -> Vector2i:
		var by: PackedByteArray = RenderingServer.get_rendering_device().texture_get_data(st._rids.cover, 0)
		var i := (int(p.z * 32.0) * 8192 + int(p.x * 32.0)) * 2
		return Vector2i(by[i], by[i + 1])
	var say := func(what: String, ok: bool) -> void: print("B| %s %s" % ["ok  " if ok else "ERROR", what])
	say.call("starts clean", read.call() == Vector2i.ZERO)
	st.mark(st.BLOOD, "blood0", p, Vector2(1, 1), 0.0)
	await _secs(0.6)
	say.call("blood in the dark waits", read.call().x == 0 and st._hidden.size() == 1)
	fs.vis[c.y * 64 + c.x] = 1
	await _secs(0.6)
	say.call("and shows once seen", read.call().x > 200 and st._hidden.is_empty())
	fs.vis[c.y * 64 + c.x] = 0
	await _secs(0.6)
	say.call("stays when out of sight again", read.call().x > 200)
	fs.vis[c.y * 64 + c.x] = 1
	world.set_biome([c], "concord")
	await _secs(1.0)
	say.call("stays when the land changes", read.call().x > 200)
	st.mark(st.OIL, "blood0", p, Vector2(1, 1), 0.0)
	fx._now += 5.0
	world.carve(p, 1.3, 0.5)
	st.mark(st.BLOOD, "blood0", p + Vector3(0.2, 0, 0), Vector2(1, 1), 0.0)
	await _secs(0.6)
	say.call("a crater takes the old marks, not the new blood (%s)" % read.call(), read.call().y < 40 and read.call().x > 200)
	st.mark(st.BLOOD, "blood0", Vector3(0.1, 0, 0.1), Vector2(2, 2), 0.0)
	await _secs(0.3)
	print("B| marks %d" % st.count)
	# the tunnels' own layer
	var down := Vector3(p.x, -150.0, p.z)
	var low := func() -> Vector2i:
		if not st.below._rids.has("set"): return Vector2i(-1, -1)
		var by: PackedByteArray = RenderingServer.get_rendering_device().texture_get_data(st.below._rids.cover, 0)
		var i := (int(p.z * 16.0) * 4096 + int(p.x * 16.0)) * 2
		return Vector2i(by[i], by[i + 1])
	var above: Vector2i = read.call()
	say.call("below: nothing is made before the first mark", low.call().x == -1)
	st.mark(st.BLOOD, "blood0", down, Vector2(1, 1), 0.0)
	await _secs(0.8)
	say.call("below: blood nobody sees waits", low.call().x == 0 and st.below._hidden.size() == 1)
	var vf: String = game.view_faction
	game.view_faction = ""
	await _secs(0.8)
	say.call("below: and shows once seen", low.call().x > 200 and st.below._hidden.is_empty())
	say.call("below: the surface above stays as it was", read.call() == above)
	fx._now += 5.0
	st.erase(down, 1.5)
	await _secs(0.5)
	say.call("below: a cave-in takes it", low.call().x < 40)
	st.pool(st.OIL, "blood0", down, 2.0, 0.0, 0.5)
	await _secs(1.2)
	say.call("below: a pool of oil spreads", low.call().y > 200)
	st.bind(ShaderMaterial.new(), true)
	fx._decal("blood1", down + Vector3(3, 0, 0), Vector2.ONE, 0.0, fx.BLOOD, 0.0)
	say.call("below: fx draws no decals of its own", st.below.count == 3 and fx._decals.is_empty())
	game.view_faction = vf

func _load() -> void:
	print("B|   units %d, over %s, bodies %d, process %.2f ms, physics %.2f ms" % [_here(), game.over, fx._bodies.size(),
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0])

## Cost of single parts, called on top of the running fight, averaged over 40 frames.
func _parts() -> void:
	var sum := {}; var worst := {}
	var parts := {
		"simulation step, whole": func(): game.sim_step(0.02),
		"  _separate": func(): game._separate(0.02),
		"  _do_fog (4 a second)": func(): game._do_fog(),
		"  squads (2 a second)": func(): for f in game.factions: for sq in game.factions[f].squads.duplicate(): sq.tick(0.02),
		"fog mask (3 a second)": func(): game._update_fog_tex(),
		"units _process": func(): for e in game.entities: if is_instance_valid(e) and e.has_method("_process"): e._process(0.0),
		"controller": func(): game.controller._process(0.0),
		"hud": func(): game.hud._process(0.0),
		"fx": func(): fx._process(0.0),
		"world, biome": func(): world._process(0.0); world.biome._process(0.0),
	}
	for i in 40:
		await get_tree().process_frame
		for k in parts:
			var t0 := Time.get_ticks_usec(); parts[k].call()
			var d := (Time.get_ticks_usec() - t0) / 1000.0
			sum[k] = sum.get(k, 0.0) + d; worst[k] = maxf(worst.get(k, 0.0), d)
	for k in parts: print("P| %-28s avg %6.2f ms, worst %6.2f" % [k, sum[k] / 40.0, worst[k]])
	print("P| nodes %d, objects drawn %d, fx: flips %d, tracers %d, gibs %d, timers %d" % [Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME), fx._flips.size(), fx._beams.size(), fx._gibs.size(), fx._timers.size()])
	var by := {}
	for e in game.entities.duplicate():
		if not is_instance_valid(e) or not e.alive: continue
		var k := str(e.d.get("name", "?")); var t0 := Time.get_ticks_usec()
		for i in 5: if is_instance_valid(e) and e.alive: e.tick(0.004)
		if not by.has(k): by[k] = [0, 0]
		by[k][0] += (Time.get_ticks_usec() - t0) / 5; by[k][1] += 1
	for k in by: print("P| tick %-20s x%2d  %5d us each, %5.2f ms per step" % [k, by[k][1], by[k][0] / by[k][1], by[k][0] / 1000.0])

func _count(f: String) -> int:
	return game.entities.filter(func(e): return e.alive and e.get("squad") != null and e.faction == f and e.gpos.distance_to(_spot) < 9.0).size()

func _here() -> int:
	return game.entities.filter(func(e): return e.alive and e.get("squad") != null and e.gpos.distance_to(_spot) < 9.0).size()

## Brings a squad for the weaker side, so that the fight never ends.
func _reinforce() -> void:
	_side += 1
	var n := {"unbound": 0, "concord": 0}
	for e in game.entities:
		if e.alive and e.get("squad") != null and e.gpos.distance_to(_spot) < 9.0: n[e.faction] += 1
	var ub: bool = n.unbound < n.concord
	var ids: Array = ["ub_rifleman", "ub_rifleman", "ub_hexer", "ub_technical"] if ub else ["cc_android", "cc_android", "cc_sentinel", "cc_strike_drone"]
	var g := _spot + Vector2(-4.5 if ub else 4.5, rng.randf_range(-5.0, 5.0))
	var sq: RefCounted = game.spawn_squad(ids[(_side / 2) % 4], "unbound" if ub else "concord", Vector2(game.map.nearest_passable("foot", Vector2i(g))))
	sq.order_move(_spot + Vector2(rng.randf_range(-2.0, 2.0), rng.randf_range(-3.0, 3.0)), true)

func _run_fight() -> void:
	var n := 0
	while _staging:
		await _secs(0.5)
		n += 1
		for i in 3:
			if _here() < 50 or absi(_count("unbound") - _count("concord")) > 12: _reinforce()
		while _count("unbound") + _count("concord") > 62:      # the winning side sends men home
			var f := "unbound" if _count("unbound") > _count("concord") else "concord"
			var l: Array = game.entities.filter(func(e): return e.alive and e.get("squad") != null and e.faction == f)
			game.remove_silent(l[0])
		var p: Vector3 = game.map.g2s(_spot + Vector2(rng.randf_range(-5, 5), rng.randf_range(-4, 4)))
		if n % 2 == 0: fx.explosion(p, rng.randf_range(0.6, 1.6))
		if n % 4 == 0:              # two patches of land, one for each side, change hands every two seconds
			for side in 2:
				var f: String = ["concord", "unbound"][(side + n / 40) % 2]
				var c := Vector2i(_spot) + Vector2i((n / 4) % 5 + (1 if side == 1 else -6), 0)
				var cells: Array = [c, c + Vector2i(0, 1), c + Vector2i(0, -1)]
				var ch: Dictionary = game.map.convert_cells(cells, f)
				world.set_biome(cells, f, ch.get("added", []), ch.get("removed", []), ch.get("craters", []))
