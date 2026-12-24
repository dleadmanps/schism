extends Node3D
## Match orchestrator: owns the map, factions, entities, the fixed-step simulation, combat helpers,
## abilities, fog-of-war application and the event log.

const FxP = preload("res://scripts/core/fxp.gd")
const GameMap = preload("res://scripts/map/game_map.gd")
const UnitS = preload("res://scripts/units/unit.gd")
const BuildingS = preload("res://scripts/units/building.gd")
const WarplaneS = preload("res://scripts/units/warplane.gd")
const FactionState = preload("res://scripts/core/faction_state.gd")
const Tunnels = preload("res://scripts/core/tunnels.gd")
const Opponent = preload("res://scripts/ai/opponent.gd")
const Formation = preload("res://scripts/units/formation.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const Controller = preload("res://scripts/ui/controller.gd")
const Xray = preload("res://scripts/underground/view.gd")
const Cover = preload("res://scripts/units/cover.gd")
const SquadS = preload("res://scripts/units/squad.gd")

signal message(text: String, g: Vector2, alert: bool)
signal ended(winner: String)

var map: Node3D
var world_root: Node3D
var units_layer: Node3D
var fx_layer: Node3D
var xray: Node3D
var fog_view: MeshInstance3D          # full-screen fog of war pass
var _fog_mat: ShaderMaterial
var hud: CanvasLayer
var controller: Node3D
var visuals := true
var _fog_tex: Array[ImageTexture] = []      # the last two masks; the shader eases from [0] to [1]
var _fog_mask := PackedByteArray()          # what [1] holds: `explored` below `vis`, one byte per cell each
var _fog_tex_t := 0.0
var _fog_moving := false                    # [0] and [1] differ
var factions := {}
var entities: Array = []
var tunnels: RefCounted
var works: RefCounted                 # scripts/core/works.gd (lines of barricades and foxholes)
var strongholds: Array = []            # neutral buildings either side can claim (economy); shown on the minimap
var sites: RefCounted                 # scripts/core/strongholds.gd (claiming them)
var forts: RefCounted                 # scripts/core/fortify.gd (defences that grow by themselves)
var guns: RefCounted                  # scripts/core/guns.gd (manual guns and who serves them)
var territory: RefCounted             # scripts/core/territory.gd (who owns which land)
var time := 0.0
var speed := 1.0
var paused := false
var started := false
var over := false
var winner := ""
var player_faction := ""
var view_faction := ""
var difficulty := "easy"              # "easy" | "normal" | "hard", data/difficulty.json; set before start_match, or --difficulty=
var smoke := false
var shots := false
var stats := {}
var last_action_g := Vector2(32, 32)
var args := {}
var _sched: Array = []
var _fog_t := 0.0
var _burn_t := 0.0
var _ai_t := 0.0
var _targets := {}
var _eid := 0
var _smoke_limit := 600.0
var _shot_times: Array = []
var _printed := {}
var _acc := 0.0
var _shooting := false
var _sid := 0
var _squad_t := 0.0
var _xray_shot := false

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	smoke = args.has("smoke") or args.has("probe")
	visuals = not smoke
	get_viewport().scaling_3d_scale = float(args.get("scale", str(Data.rules["render"]["scale_3d"])))
	RenderingServer.set_default_clear_color(Color(0.04, 0.045, 0.06))
	shots = args.has("shots")
	if args.is_empty() and DisplayServer.get_name() != "headless" and not Engine.is_embedded_in_editor():
		get_window().mode = Window.MODE_MAXIMIZED      # played by a person; scripted runs keep their window
	hud = Hud.new()
	hud.game = self
	add_child(hud)
	if smoke or shots or args.has("autoplay") or args.has("faction"):
		var pf := str(args.get("faction", ""))
		if smoke or shots or args.has("autoplay"):
			pf = ""
		start_match(pf)
	else:
		hud.show_menu()
		if args.get("uicheck") == "menu" and not get_tree().root.has_node("MenuCheck"):
			var mc: Node = load("res://tools/checks/ui_check.gd").new()
			mc.name = "MenuCheck"
			mc.game = self
			get_tree().root.add_child.call_deferred(mc)      # outlives the restarts between the matches

func start_match(pf: String) -> void:
	player_faction = pf
	if Data.difficulty["levels"].has(str(args.get("difficulty", ""))):
		difficulty = str(args["difficulty"])
	view_faction = pf
	if args.has("view"):
		view_faction = str(args["view"])
	if smoke:
		FxP.enabled = args.has("fx")
		_smoke_limit = float(args.get("minutes", "12")) * 60.0
	if args.has("speed"):
		speed = float(args["speed"])
	seed(int(args.get("seed", "7")))
	map = GameMap.new()
	map.name = "Map"
	add_child(map)
	map.generate(int(args.get("mapseed", "20261222")))
	world_root = Node3D.new()
	world_root.name = "WorldRoot"
	add_child(world_root)
	if visuals:
		map.build_visuals(world_root)
	units_layer = Node3D.new()
	units_layer.name = "Units"
	add_child(units_layer)
	fx_layer = Node3D.new()
	fx_layer.name = "FxLayer"
	add_child(fx_layer)
	FxP.set_layer(fx_layer)
	if visuals:
		_make_fog()
		xray = Xray.new()
		xray.game = self
		add_child(xray)
	for f in Data.factions:
		factions[f] = FactionState.new(f, self)
	tunnels = Tunnels.new(self)
	guns = preload("res://scripts/core/guns.gd").new(self)
	works = preload("res://scripts/core/works.gd").new(self)
	map.occupied = _standing_at
	for c in map.premade_barricades:
		spawn_building("ub_barricade", "", c, true)
	map.relink_all()
	sites = preload("res://scripts/core/strongholds.gd").new()
	sites.setup(self)
	for f in Data.factions:
		var fd: Dictionary = Data.factions[f]
		var hc: Vector2i = map.hq_cells[f]
		var hq: Node = spawn_building(str(fd["hq"]), f, hc, true)
		factions[f].hq = hq
		hq.seen_by[Data.other(f)] = true
	forts = preload("res://scripts/core/fortify.gd").new(self)
	forts.setup()                  # before the first squads: they stand where there is room, not the other way round
	for f in factions:
		var fd: Dictionary = Data.factions[f]
		var hc: Vector2i = map.hq_cells[f]
		var k := 0
		for uid in fd["start_units"]:
			for i in int(fd["start_units"][uid]):
				var cls := str(Data.units[uid].get("move", "foot"))
				var c2: Vector2i = map.nearest_passable(cls, hc + Vector2i(-3 + (k % 3) * 3, 3 + (k / 3) * 2))
				spawn_squad(uid, f, Vector2(c2))
				k += 1
		factions[f].update_network()
		if f != player_faction and not args.has("probe") and not args.has("noai"):
			var ai := Opponent.new()
			ai.setup(self, f)
			add_child(ai)
			factions[f].ai = ai
	if ResourceLoader.exists("res://scripts/core/territory.gd"):
		territory = load("res://scripts/core/territory.gd").new()
		territory.setup(self)
	map.unseen = func(c: Vector2i) -> bool: return started and map.in_bounds(c) and view_faction != "" and factions[view_faction].vis[map.idx(c)] == 0
	controller = Controller.new()
	controller.game = self
	add_child(controller)
	hud.start()
	started = true
	_do_fog()
	if shots:
		_shot_times = [150.0, 330.0, 520.0]
		if speed <= 1.0:
			speed = 6.0
	if args.has("probe"):
		paused = true
		var ppath := "res://scripts/core/probe_%s.gd" % args["probe"]
		var pr: Node = load(ppath if ResourceLoader.exists(ppath) else "res://scripts/core/probe.gd").new()
		pr.game = self
		add_child(pr)
	if args.has("uicheck") and args["uicheck"] != "menu":
		paused = true
		var uc: Node = load("res://tools/checks/ui_check.gd").new()
		uc.game = self
		add_child(uc)
	event("start", "Match started (player: %s)" % (pf if pf != "" else "none, AI vs AI"), "", Vector2(32, 32))

## Handicap of one side: the chosen level for a computer that faces a human, "hard" (none) for the human and in AI against AI.
func level(f: String) -> Dictionary:
	return Data.difficulty["levels"][difficulty if player_faction != "" and f != player_faction else "hard"]

func fac(f: String) -> RefCounted:
	return factions[f]

# ------------------------------------------------------------------ main loop
func _process(delta: float) -> void:
	if started and visuals and view_faction != "" and fog_view != null:
		_fog_tex_t -= delta
		if _fog_tex_t <= 0.0:
			_fog_tex_t = float(Data.rules["fog"]["texture_interval"])
			_update_fog_tex()
		if _fog_moving:
			_fog_mat.set_shader_parameter("blend", clampf(1.0 - _fog_tex_t / float(Data.rules["fog"]["texture_interval"]), 0.0, 1.0))
	if not started or paused:
		return
	if smoke:
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 30 and not over and time < _smoke_limit:
			sim_step(0.05)
		if over or time >= _smoke_limit:
			_smoke_finish()
		return
	if over:
		if shots and not _shot_times.is_empty():
			_shot_times = [0.0]
			_take_shot()
		return
	if _shooting:
		return
	if shots and not _shot_times.is_empty():
		# fast-forward to the next screenshot regardless of the frame rate
		var t1 := Time.get_ticks_msec()
		var xr_now := false
		while Time.get_ticks_msec() - t1 < 40 and time < _shot_times[0] and not over:
			sim_step(0.05)
			if args.has("xray") and not _xray_shot and not tunnels.jobs.is_empty() and float(tunnels.jobs[0]["progress"]) > 8.0:
				xr_now = true
				break
		if xr_now:
			_shot_times.push_front(time)
		if time >= _shot_times[0]:
			_take_shot()
		return
	_acc += minf(delta, 0.1) * speed
	var n := 0
	while _acc >= 0.02 and n < 12:
		var st := minf(_acc, 0.05)
		sim_step(st)
		_acc -= st
		n += 1
	if n >= 12:
		_acc = 0.0
	if shots and not _shot_times.is_empty() and time >= _shot_times[0]:
		_take_shot()

## F2, for testing: the player's side has endless supply and builds and trains at once. Everything still goes
## through the normal code (building.gd finishes and spawns); caps, land, range and cooldowns stay.
var test_mode := false
var _test_supply := 0.0               # what the player had when it was switched on
const TEST_SUPPLY := 1000000.0

func toggle_test_mode() -> void:
	var fs: RefCounted = factions.get(player_faction)
	if fs == null:
		return
	test_mode = not test_mode
	if test_mode:
		_test_supply = fs.supply
		fs.supply = TEST_SUPPLY
	else:
		fs.supply = _test_supply
	# strikes: the first wait is part of `cds` (faction_state.gd); skip it, or put back what is left of it
	for a in fs.cds:
		var left := float(Data.abilities[a].get("unlock_time", 0.0)) - time
		if left > 0.0:
			fs.cds[a] = 0.0 if test_mode else maxf(float(fs.cds[a]), left)

func _test_tick() -> void:
	var fs: RefCounted = factions[player_faction]
	fs.supply = TEST_SUPPLY
	for b in fs.buildings:
		if b.build_left > 0.0:
			b.build_left = 0.0001
		for q in b.queue:
			q["t"] = 0.0

func sim_step(dt: float) -> void:
	time += dt
	if test_mode:
		_test_tick()
	if not _sched.is_empty():
		for s in _sched.duplicate():
			if s["t"] <= time:
				_sched.erase(s)
				s["c"].call()
	for f in factions:
		var fs: RefCounted = factions[f]
		fs.supply += fs.income() * dt
		for a in fs.cds:
			if fs.cds[a] > 0.0:
				fs.cds[a] -= dt
	for e in entities.duplicate():
		if is_instance_valid(e) and e.alive:
			e.tick(dt)
	tunnels.tick(dt)
	works.tick()
	if territory != null:
		territory.tick(dt)
	sites.tick(dt)
	forts.tick(dt)
	guns.tick(dt)
	_separate(dt)
	_squad_t -= dt
	if _squad_t <= 0.0:
		_squad_t = 0.5
		for f in factions:
			for sq in factions[f].squads.duplicate():
				sq.tick(0.5)
	_burn_t -= dt
	if _burn_t <= 0.0:
		_burn_t = 0.5
		_burn_tick()
	_fog_t -= dt
	if _fog_t <= 0.0:
		_fog_t = float(Data.rules["fog"]["update_interval"])
		_do_fog()
	_ai_t -= dt
	if _ai_t <= 0.0:
		_ai_t = 1.0
		for f in factions:
			if factions[f].ai != null and not over:
				factions[f].ai.think()

func schedule(delay: float, c: Callable) -> void:
	_sched.append({"t": time + delay, "c": c})

# ------------------------------------------------------------------ entities
## Units are bought as squads: spawns every member loosely around `at` and returns the squad.
func spawn_squad(uid: String, f: String, at: Vector2) -> RefCounted:
	var sq: RefCounted = SquadS.new()
	_sid += 1
	sq.setup(self, _sid, uid, f)
	var cls := str(Data.units[uid].get("move", "foot"))
	var rot := randf() * TAU
	for i in sq.max_size:
		var g := at
		if i > 0:
			g = at + Vector2(cos(rot + i * 2.39996), sin(rot + i * 2.39996)) * (0.35 + 0.3 * sqrt(float(i)))
			if cls != "air" and not map.passable(cls, map.cell_of(g)):
				g = at
		sq.add(spawn_unit(sq.member_id(i), f, g))
	factions[f].squads.append(sq)
	factions[f].stats["squads_built"] += 1
	stat("squad_built")
	return sq

## Own HQ or working post nearest to `g` that can train `uid` right now, or null. The AI buys near the front with it.
func trainer_near(f: String, g: Vector2, uid: String) -> Variant:
	var best: Variant = null
	for b in factions[f].buildings:
		if (b.is_hq or b.is_post) and (best == null or b.gpos.distance_to(g) < best.gpos.distance_to(g)) and b.train_problem(uid) == "":
			best = b
	return best

## Where a new squad appears: beside the building, never in it; in front of it as seen on screen when there is room.
func exit_spot(b: Node, uid: String) -> Vector2:
	var ud: Dictionary = Data.units[uid]
	if ud.has("needs_water"):
		var w: Vector2i = map.nearest_water(b.cell, int(ud["needs_water"]))
		return Vector2(w) if w.x >= 0 else b.gpos
	var cls := str(ud.get("move", "foot"))
	var r := float(b.d.get("footprint", 0)) + 1.9
	var best := Vector2(-1, -1)
	var bs := 1e9
	for i in 16:
		var turn := (i - 8) * TAU / 16.0
		var g: Vector2 = b.gpos + Vector2.from_angle(PI * 0.25 + turn) * r
		var c: Vector2i = map.cell_of(g)
		if not map.passable(cls, c):
			continue
		var s := absf(turn) * 0.5 + absf(map.lvl(c) - map.lvl(b.cell)) * 2.0
		for d in map.DIRS8:
			if not map.passable(cls, c + d):
				s += 0.3
		for u in factions[b.faction].units:
			if u.alive and not u.underground and u.gpos.distance_to(g) < 1.2:
				s += 0.4
		if s < bs:
			bs = s
			best = g
	if best.x >= 0.0:
		return best
	var n: Vector2i = map.nearest_passable(cls, b.cell)
	return Vector2(n) if n.x >= 0 else b.gpos

func spawn_unit(uid: String, f: String, at: Vector2) -> Node:
	var u: Node3D = (WarplaneS if Data.units[uid].get("kind", "") == "plane" else UnitS).new()
	_eid += 1
	u.eid = _eid
	units_layer.add_child(u)
	u.setup(self, uid, f, at)
	entities.append(u)
	if u.kind != "plane":
		factions[f].units.append(u)
		factions[f].stats["units_built"] += 1
		if visuals and view_faction != "" and f != view_faction:
			u.set_outline(1)
		if u.d.get("commander", false):
			factions[f].commanders += 1
	_targets.clear()
	_show(u)
	return u

func spawn_building(bid: String, f: String, c: Vector2i, instant: bool) -> Node:
	var b: Node3D = BuildingS.new()
	_eid += 1
	b.eid = _eid
	units_layer.add_child(b)
	b.setup(self, bid, f, Vector2(c))
	if not instant:
		b.build_left = float(b.d.get("build_time", 0))
		b.set_anim("build")
	entities.append(b)
	if b.is_barricade:
		map.set_block(c, b)
	if b.d.has("footprint"):
		var fr := int(b.d["footprint"])
		map.set_solid(c, fr, true)
		map.clear_ground(c, fr, fr + 0.9)
		if map.world != null and map.world.get("veg") != null:
			map.when_seen(c, map.world.veg.clear_area.bind(map.g2s(Vector2(c)), (fr + 0.9) * map.CELL, false))
	if b.is_tunnel:
		tunnels.add_entrance(b)
		map.clear_ground(c, 0, 0.8)
		if map.world != null and map.world.get("veg") != null:
			map.world.veg.clear_area(map.g2s(Vector2(c)), 0.8 * map.CELL, false)
	elif not b.d.has("footprint"):
		map.clear_ground(c, 0, 0.75)
	if f != "":
		factions[f].buildings.append(b)
		if b.is_sensor:
			factions[f].sensors_built += 1
		factions[f].update_network()
	_targets.clear()
	_show(b)
	return b

func on_built(b: Node) -> void:
	factions[b.faction].update_network()
	if b.is_post:
		factions[b.faction].stats["posts_built"] += 1
		event("post_built", "%s operational" % b.d["name"], b.faction, b.gpos)
	elif b.d.get("economy", false):
		event("economy_built", "%s working: +%.1f supply per second" % [b.d["name"], float(b.d["income"])], b.faction, b.gpos)
	elif b.is_sensor:
		event("sensor_built", "Seismic sensor online (next costs %d)" % int(factions[b.faction].sensor_cost()), b.faction, b.gpos)

func on_death(e: Node, cause: String) -> void:
	entities.erase(e)
	_targets.clear()
	last_action_g = e.gpos
	e.set_outline(0)      # bodies and wrecks carry no highlight
	if controller != null:
		controller.forget(e)
	if e.faction == "":
		if e.is_barricade:
			map.broken[e.cell] = true
			map.set_block(e.cell, null)
		return
	var fs: RefCounted = factions[e.faction]
	if e.is_building:
		var back := 0.0
		for q in e.queue:
			back += float(Data.units[q["id"]]["cost"])
		e.queue.clear()
		if back > 0.0:
			fs.supply += back
			event("queue_refund", "Training there is refunded: +%d supply" % int(back), e.faction, e.gpos, true)
		fs.buildings.erase(e)
		if e.d.has("footprint"):
			map.set_solid(e.cell, int(e.d["footprint"]), false)
		if e.is_barricade:
			map.broken[e.cell] = true
			map.set_block(e.cell, null)
		elif e.is_tunnel:
			tunnels.on_entrance_destroyed(e, cause == "closed")
		elif e.is_sensor:
			event("sensor_destroyed", "Seismic sensor destroyed", e.faction, e.gpos)
		elif e.is_post:
			fs.stats["posts_lost"] += 1
			event("post_destroyed", "%s destroyed" % e.d["name"], e.faction, e.gpos)
		elif e.d.get("economy", false):
			event("economy_lost", "%s destroyed" % e.d["name"], e.faction, e.gpos)
		fs.update_network()
		if e.is_hq:
			event("hq_destroyed", "%s destroyed" % e.d["name"], e.faction, e.gpos)
			end_game(Data.other(e.faction))
		return
	if e.kind == "plane":
		if cause != "exit":
			event("plane_down", "Warplane shot down%s" % ("" if e.released else " before it could release"), e.faction, e.gpos)
		return
	fs.units.erase(e)
	fs.stats["units_lost"] += 1
	if e.get("squad") != null:
		var sq: RefCounted = e.squad
		sq.remove(e)
		if sq.size() == 0:
			fs.squads.erase(sq)
			fs.stats["squads_lost"] += 1
			stat("squad_lost")
	factions[Data.other(e.faction)].stats["kills"] += 1
	tunnels.forget(e)
	stat("death_" + e.id)
	if cause == "curse":
		event("curse_kill", "%s dies screaming under the curse" % e.d["name"], e.faction, e.gpos)
	if e.d.get("commander", false):
		fs.commanders -= 1
		var c: Dictionary = Data.abilities["commander_aura"]
		var n := 0
		for u in fs.units:
			if not u.living and u.gpos.distance_to(e.gpos) <= float(c["death_radius"]):
				u.disrupt_t = float(c["death_duration"])
				n += 1
		event("commander_down", "Commander down: %d machines lose their uplink" % n, e.faction, e.gpos)

func remove_silent(e: Node) -> void:
	entities.erase(e)
	_targets.clear()
	e.queue_free()

## A destroyed building's model stays on the map in its "destroyed" state.
func add_wreck(b: Node) -> void:
	if b.model == null or b.is_barricade or not b.model.has_method("set_state"):
		return
	var m: Node3D = b.model
	var xf := m.global_transform
	b.remove_child(m)
	b.model = null
	units_layer.add_child(m)
	m.global_transform = xf
	m.visible = b.visible
	m.call("set_state", "destroyed")

func targets_for(f: String) -> Array:
	if not _targets.has(f):
		var out: Array = []
		for e in entities:
			if e.faction != f and e.faction != "" and e.alive:
				out.append(e)
		_targets[f] = out
	return _targets[f]

## Somebody underground is only ever seen by those who are below themselves (`below`).
func visible_to(f: String, t: Node, below: bool = false) -> bool:
	if t.underground:
		return below and tunnels.visible_below(f, t)
	if t.faction == f:
		return true
	if factions[f].vis[t.cell.y * 64 + t.cell.x] == 0:
		return false
	if t.is_building and t.d.has("stealth_radius"):
		return t.seen_by.get(f, false)
	return true

func entity_at(g: Vector2, r: float, pred: Callable) -> Variant:
	var best: Variant = null
	var bd := r
	for e in entities:
		if e.alive and pred.call(e):
			var dd: float = e.gpos.distance_to(g) - (0.8 if (e.is_building and not e.is_barricade and not e.is_tunnel and not e.is_sensor) else 0.0)
			if dd < bd:
				bd = dd
				best = e
	return best

# ------------------------------------------------------------------ combat helpers
func cover_mult(from: Vector2, t: Node) -> float:
	return Cover.hit_mult(map, from, t)

func explode(g: Vector2, radius: float, damage: float, src: String, opts: Dictionary) -> void:
	var spos: Vector3 = map.g2s(g)
	last_action_g = g
	if float(opts.get("size", 1.0)) > 0.0:
		FxP.fx("explosion", [spos, float(opts.get("size", 1.0))])
	if float(opts.get("size", 1.0)) > 0.0:
		map.clear_trees(g, 0.35 * float(opts.get("size", 1.0)))      # same radius as the crater Fx carves
	for e in entities.duplicate():
		if not is_instance_valid(e) or not e.alive or e.underground or e.is_air:
			continue
		if not opts.get("friendly", false) and e.faction == src:
			continue
		if opts.get("skip") == e:
			continue
		var dist: float = e.gpos.distance_to(g)
		if dist > radius + (0.7 if e.is_building else 0.0):
			continue
		var dmg := damage * (1.0 - 0.6 * minf(1.0, dist / radius))
		if opts.get("heavy", false):
			dmg *= float(e.d.get("strike_mult", 1.0))
		if opts.has("part"):
			dmg *= opts["part"].call(e)      # grenades weigh cover, machines and walls themselves
		elif not opts.get("ignore_cover", false):
			dmg *= Cover.splash_mult(map, g, e)
		e.last_hit_dir = (e.position - spos).normalized() if e.position != spos else Vector3.UP
		e.last_hit_force = 2.5
		e.take_damage(dmg, null, {"pierce": float(opts.get("pierce", 0.0)), "ignore_cover": opts.get("ignore_cover", false)})
	if opts.get("heavy", false) and damage >= float(Data.rules["tunnel"]["cave_in_min_damage"]):
		tunnels.cave_in(g, radius)
	if opts.get("burn", false):
		var r := int(ceil(radius))
		var c0: Vector2i = map.cell_of(g)
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c: Vector2i = c0 + Vector2i(dx, dy)
				if map.in_bounds(c) and Vector2(c).distance_to(g) <= radius and map.terr(c) != "water":
					map.burning[c] = float(Data.rules["burn"]["duration"])

func _burn_tick() -> void:
	if map.burning.is_empty():
		return
	for c in map.burning.keys():
		map.burning[c] -= 0.5
		if map.burning[c] <= 0.0:
			map.burning.erase(c)
	var dps := float(Data.rules["burn"]["dps"])
	for e in entities.duplicate():
		if is_instance_valid(e) and e.alive and not e.is_air and not e.underground and map.burning.has(e.cell):
			e.last_hit_dir = Vector3.UP
			e.last_hit_force = 2.5
			e.take_damage(dps * 0.5, null, {"pierce": 0.7, "ignore_cover": true, "cause": "burned"})

# ------------------------------------------------------------------ abilities / placement
## Seconds until an ability is unlocked in this match (0 = unlocked). Test mode skips the wait for the player.
func unlock_left(f: String, a: String) -> float:
	if test_mode and f == player_faction:
		return 0.0
	return factions[f].unlock_left(a) if factions[f].cds.has(a) else 0.0

func ability_ready(f: String, a: String) -> String:
	var ad: Dictionary = Data.abilities[a]
	var fs: RefCounted = factions[f]
	if not fs.cds.has(a):
		return "Not available to this faction"
	if fs.cds[a] > 0.0:
		return fs.wait_text(a) if unlock_left(f, a) > 0.0 else "%s ready in %ds" % [ad["name"], int(ceil(fs.cds[a]))]
	if fs.supply < float(ad["cost"]):
		return "Not enough supply (%d)" % int(ad["cost"])
	return ""

func cast_orbital(f: String, g: Vector2) -> String:
	var err := ability_ready(f, "orbital")
	if err != "":
		return err
	var ad: Dictionary = Data.abilities["orbital"]
	var c: Vector2i = map.cell_of(g)
	if not factions[f].sees_cell(c):
		return "Orbital strike needs eyes on the target"
	factions[f].cds["orbital"] = float(ad["cooldown"])
	factions[f].supply -= float(ad["cost"])
	FxP.fx("orbital_strike", [map.g2s(g)])
	event("strike", "Orbital strike inbound", f, g)
	schedule(float(ad["delay"]), explode.bind(g, float(ad["radius"]), float(ad["damage"]), f,
		{"friendly": true, "ignore_cover": true, "heavy": true, "size": 3.0, "pierce": 1.0}))
	return ""

func cast_napalm(f: String, g: Vector2) -> String:
	var err := ability_ready(f, "napalm")
	if err != "":
		return err
	var ad: Dictionary = Data.abilities["napalm"]
	var fs: RefCounted = factions[f]
	if fs.hq == null or not is_instance_valid(fs.hq):
		return "No HQ to call it in"
	fs.cds["napalm"] = float(ad["cooldown"])
	fs.supply -= float(ad["cost"])
	var dir: Vector2 = (g - fs.hq.gpos).normalized()
	if dir == Vector2.ZERO:
		dir = Vector2(1, -1).normalized()
	var half := float(ad["line_length"]) * 0.5
	var a := g - dir * half
	var b := g + dir * half
	var p: Node = spawn_unit(str(ad["plane"]), f, a - dir * 30.0)
	p.fly(a, b)
	event("napalm_called", "Napalm run called in", f, g)
	return ""

func release_napalm(plane: Node, a: Vector2, b: Vector2) -> void:
	var ad: Dictionary = Data.abilities["napalm"]
	FxP.fx("napalm", [map.g2s(a), map.g2s(b)])
	event("napalm", "Napalm released", plane.faction, (a + b) * 0.5)
	var n := int(ad["bombs"])
	var sc := float(ad["scatter"])
	for i in n:
		var p := a.lerp(b, (i + 0.5) / n) + Vector2(randf_range(-sc, sc), randf_range(-sc, sc))
		schedule(0.5 + i * 0.12, explode.bind(p, float(ad["radius"]), float(ad["damage"]), plane.faction,
			{"friendly": true, "ignore_cover": true, "burn": true, "size": 0.0, "pierce": 0.5}))

func plant_crystal(shaman: Node) -> void:
	if shaman.crystal != null and is_instance_valid(shaman.crystal) and shaman.crystal.alive:
		shaman.crystal.die("shatter")
	var b: Node = spawn_building(str(Data.abilities["plant"]["crystal"]), shaman.faction, shaman.cell, true)
	shaman.crystal = b
	event("crystal_planted", "Healing crystal planted", shaman.faction, b.gpos, true)

## Something stands within `r` cells of `g` (units, buildings, tunnel mouths): nothing may grow there.
func _standing_at(g: Vector2, r: float) -> bool:
	for e in entities:
		if e.alive and not e.is_air and not e.underground and e.gpos.distance_to(g) < r + (float(e.d.get("footprint", 0)) + 0.8 if e.is_building else 0.25):
			return true
	return false

## M:SS
static func clock(sec: float) -> String:
	var s := int(ceil(sec))
	return "%d:%02d" % [s / 60, s % 60]

func owner_at(c: Vector2i) -> String:
	if territory != null:
		return territory.owner_at(c)
	return ["", "unbound", "concord"][map.biome[map.idx(c)]]

## Land rule for a field structure (barricade, foxhole, sensor, tunnel mouth, crystal): "" or a short reason.
func can_build_field(f: String, c: Vector2i) -> String:
	var near: String = sites.problem([c])
	return near if near != "" or territory == null else territory.can_build_field(f, c)

## Land rule for a base structure covering these cells: "" or a short reason.
func can_build_base(f: String, cells: Array) -> String:
	var near: String = sites.problem(cells)
	if near != "":
		return near
	if territory != null:
		return territory.can_build_base(f, cells)
	return "" if cells.all(func(c: Vector2i) -> bool: return owner_at(c) == f) else "Convert this land first"

func is_base(bid: String) -> bool:
	return bool(Data.buildings[bid].get("base", Data.buildings[bid].has("aura")))

func footprint_cells(bid: String, c: Vector2i) -> Array:
	var r := int(Data.buildings[bid].get("footprint", 0))
	var out: Array = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			out.append(c + Vector2i(dx, dy))
	return out

## `free`: leave the supply out of it. `planned`: cells that would be blocked as well (a line being drawn).
func can_place(f: String, bid: String, c: Vector2i, free: bool = false, planned: Dictionary = {}) -> String:
	var bd: Dictionary = Data.buildings[bid]
	var fs: RefCounted = factions[f]
	var eco: bool = bd.get("economy", false)      # grown walls make room for it
	if not map.in_bounds(c) or not (map.buildable(c) or (eco and forts.gives_way(f, c))):
		return "Cannot build on this ground"
	var land := can_build_base(f, footprint_cells(bid, c)) if is_base(bid) else can_build_field(f, c)
	if land != "":
		return land
	var cost: float = fs.build_cost(bid)
	if not free and fs.supply < cost:
		return "Not enough supply (%d)" % int(cost)
	if bd.get("economy", false):
		var ep: String = fs.economy_problem(bid, c)
		if ep != "":
			return ep
	if bd.has("aura"):
		if not fs.in_link_range(c):
			return "Out of range of the logistics network"
		if fs.explored[map.idx(c)] == 0:
			return "Unexplored ground"
	elif bd.get("sensor", false):
		if not fs.sees_cell(c):
			return "Sensors must be placed in sight"
	elif bd.get("barricade", false):
		if not fs.sees_cell(c):
			return "Barricades must be placed in sight"
	var sp := float(bd.get("min_spacing", 1))
	var fr := int(bd.get("footprint", 0))
	for e in tunnels.entrances:
		# the mouth and one cell around it stay open
		if e.alive and maxi(absi(e.cell.x - c.x), absi(e.cell.y - c.y)) <= fr + (1 if fr > 0 or bd.has("aura") else 0):
			return "Too close to a tunnel entrance"
	for e in entities:
		if e.is_building and e.alive and not (eco and e.grown and e.is_barricade) and e.gpos.distance_to(Vector2(c)) < (sp if (e.d.has("aura") or e.id == bid) else 1.0):
			return "Too close to another structure"
	if bd.get("barricade", false) and works.seals(f, c, planned):
		return "This would wall off your own vehicles"
	return ""

func place(f: String, bid: String, c: Vector2i) -> String:
	var err := can_place(f, bid, c)
	if err != "":
		return err
	var bd: Dictionary = Data.buildings[bid]
	var fs: RefCounted = factions[f]
	fs.supply -= fs.build_cost(bid)
	if bd.get("economy", false):
		forts.make_room(f, footprint_cells(bid, c))
	var b: Node = spawn_building(bid, f, c, float(bd.get("build_time", 0)) <= 0.0)
	if b.is_post:
		event("post_placed", "%s under construction" % bd["name"], f, b.gpos, true)
	elif b.is_barricade:
		event("barricade", "Barricade built", f, b.gpos, true)
	elif b.d.get("economy", false):
		event("economy_placed", "%s under construction" % bd["name"], f, b.gpos, true)
	fs.on_placed(b)
	return ""

## Destination slots for a group: rings around `dest`, spaced so the bodies do not touch, skipping
## ground the group cannot stand on. `units` (optional) sets the spacing and movement class.
func formation(dest: Vector2, n: int, units: Array = [], min_spacing: float = 0.8) -> Array:
	var spacing := min_spacing
	var cls := ""
	for u in units:
		spacing = maxf(spacing, float(u.rad) * 2.6)
		if cls == "" and not u.is_air:
			cls = u.move_cls
	var out: Array = [dest]
	var ring := 1
	while out.size() < n and ring < 12:
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) == ring and out.size() < n:
					var g := dest + Vector2(dx, dy) * spacing
					if cls == "" or map.passable(cls, map.cell_of(g)):
						out.append(g)
		ring += 1
	while out.size() < n:
		out.append(dest)
	return out

## Where squads ordered to one point go: one onto the point, the others beside it and then behind it, circle next to circle, as
## seen from the danger. Nobody is sent past the point, closer to an enemy in sight, over the river or behind a wall; where there is
## no room for that the circles overlap. Who goes where: the shortest ways. Ground troops, boats and aircraft each count for themselves.
func squad_spots(g: Vector2, sqs: Array) -> Array:
	var out: Array = sqs.map(func(_s: RefCounted) -> Vector2: return g)
	if sqs.size() < 2:
		return out
	var side: String = sqs[0].faction
	var mid := Vector2.ZERO
	for sq in sqs:
		mid += sq.centre() / sqs.size()
	var foe: Vector2 = sqs[0].danger(g)["g"]
	var front := ((foe - g) if foe.distance_to(g) > 1.0 else (g - mid)).normalized()
	var foes: Array = targets_for(side).filter(func(e: Node) -> bool: return e.weapon != null and not e.underground and e.gpos.distance_to(g) < 16.0 and visible_to(side, e)).map(func(e: Node) -> Vector2: return e.gpos)
	var others: Array = []        # [layer, point, radius] of own squads that stay where they are
	for sq in factions[side].squads:
		if sq.size() > 0 and not sqs.has(sq) and not sq.below():
			others.append([_spot_layer(sq), sq.hold_point(), sq.area()])
	var order: Array = range(sqs.size())
	order.sort_custom(func(a: int, b: int) -> bool: return sqs[a].area() > sqs[b].area() or (sqs[a].area() == sqs[b].area() and a < b))
	var taken: Array = []
	for i in order:
		var layer := _spot_layer(sqs[i])
		var mine: Array = taken.filter(func(t: Array) -> bool: return t[0] == layer)
		if not mine.is_empty():
			out[i] = _spot_beside(g, front, str(sqs[i].d.get("move", "foot")), sqs[i].area(), mine, others.filter(func(t: Array) -> bool: return t[0] == layer), foes)
		taken.append([layer, out[i], sqs[i].area()])
	var kinds := {}
	for i in sqs.size():
		var key := [str(sqs[i].d.get("move", "foot")), sqs[i].area()]
		if not kinds.has(key):
			kinds[key] = []
		kinds[key].append(i)
	for ids in kinds.values():
		var at: Array = ids.map(func(i: int) -> Vector2: return out[i])
		var who := Formation.share(ids.map(func(i: int) -> Vector2: return sqs[i].centre()), at)
		for k in ids.size():
			out[ids[k]] = at[who[k]]
	return out

func _spot_layer(sq: RefCounted) -> String:
	var cls := str(sq.d.get("move", "foot"))
	return cls if cls == "air" or cls == "boat" else "ground"

## The best free place for one more circle of radius `r` near `g`.
func _spot_beside(g: Vector2, front: Vector2, cls: String, r: float, mine: Array, others: Array, foes: Array) -> Vector2:
	var start: Vector2i = map.nearest_passable(cls, map.cell_of(g))
	if start.x < 0:
		return g
	var best := g
	var bc := 1e9
	for ring in range(2, 45):
		var far := ring * 0.5
		if far > bc:
			break
		for k in 24:
			var p := g + front.rotated(TAU * k / 24.0) * far
			var ahead := (p - g).dot(front)
			if ahead > 0.6 or not map.passable(cls, map.cell_of(p)):
				continue
			var cost := far + maxf(0.0, far - 8.0) * 1.5 - minf(ahead, 0.0) * 0.3
			for t in mine:
				cost += maxf(0.0, r + t[2] - p.distance_to(t[1]) - 0.01) * 2.5
			for t in others:
				cost += maxf(0.0, r + t[2] - p.distance_to(t[1])) * 0.8
			if cost >= bc or foes.any(func(e: Vector2) -> bool: return p.distance_to(e) < minf(g.distance_to(e), 9.0) - 1.0):
				continue
			for j in 8:       # ground in the circle that nobody can stand on
				if not map.passable(cls, map.cell_of(p + Vector2.from_angle(TAU * j / 8.0) * r * 0.6)):
					cost += 0.5
			if cost < bc and _open_way(cls, Vector2(start), p):
				bc = cost
				best = p
	return best

## A straight way over ground this class can walk, without a wall on it and without going into the river.
func _open_way(cls: String, a: Vector2, b: Vector2) -> bool:
	if cls == "air":
		return true
	var wet := true
	var n := int(ceil(a.distance_to(b) / 0.35))
	for i in n + 1:
		var c: Vector2i = map.cell_of(a.lerp(b, i / maxf(1.0, n)))
		if not map.passable(cls, c):
			return false
		var w: bool = cls != "boat" and ["water", "ford", "bridge"].has(map.terr(c))
		if w and not wet:
			return false
		wet = w
	return true

## Local separation: overlapping bodies push each other apart (and away from tree trunks). Pushes never
## move a unit onto ground it cannot enter.
func _separate(dt: float) -> void:
	var sp: Dictionary = Data.rules["separation"]
	var grid := {}
	var movers: Array = []
	for e in entities:
		if e.is_building or not e.alive or e.underground or e.kind == "plane":
			continue
		var key := Vector3i(e.cell.x, e.cell.y, 1 if e.is_air else 0)
		if not grid.has(key):
			grid[key] = []
		grid[key].append(e)
		movers.append(e)
	var k: float = minf(1.0, float(sp["stiffness"]) * dt)
	var cap: float = float(sp["max_speed"]) * dt
	var pushes: Array = []
	for u in movers:
		var push := Vector2.ZERO
		if not u.sep_fixed():
			var layer := 1 if u.is_air else 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var c := Vector2i(u.cell.x + dx, u.cell.y + dy)
					var arr: Variant = grid.get(Vector3i(c.x, c.y, layer))
					if arr != null:
						for o in arr:
							if o == u:
								continue
							var dv: Vector2 = u.gpos - o.gpos
							var rr: float = u.rad + o.rad
							var dl := dv.length()
							if dl >= rr:
								continue
							if dl < 0.001:
								dv = Vector2.RIGHT.rotated(float(u.eid) * 2.399)
								dl = 0.001
							push += dv.normalized() * (rr - dl) * (1.0 if o.sep_fixed() else o.rad / rr)
					if layer == 0 and map.obstacles.has(c):
						for ob in map.obstacles[c]:
							var dv2: Vector2 = u.gpos - ob[0]
							var rr2: float = u.rad + float(ob[1])
							var dl2 := dv2.length()
							if dl2 < rr2 and dl2 > 0.001:
								push += dv2 / dl2 * (rr2 - dl2)
		pushes.append(push)
	for i in movers.size():
		var p: Vector2 = pushes[i]
		if p == Vector2.ZERO:
			continue
		p *= k
		if p.length() > cap:
			p = p.normalized() * cap
		var u2: Node = movers[i]
		var ng: Vector2 = u2.gpos + p
		if u2.is_air or map.passable(u2.move_cls, map.cell_of(ng)):
			u2.gpos = ng
			u2.sync_pos()

# ------------------------------------------------------------------ fog of war
func _do_fog() -> void:
	for f in factions:
		factions[f].update_fog()
	for f in factions:
		var fs: RefCounted = factions[f]
		for e in targets_for(f):
			if not e.is_building or e.seen_by.get(f, false):
				continue
			if fs.vis[e.cell.y * 64 + e.cell.x] == 0:
				continue
			if e.d.has("stealth_radius"):
				var r := float(e.d["stealth_radius"])
				for u in fs.units:
					if not u.underground and u.gpos.distance_to(e.gpos) <= r:
						e.seen_by[f] = true
						break
				if e.seen_by.get(f, false):
					event("found", "%s discovered" % e.d["name"], f, e.gpos)
			else:
				e.seen_by[f] = true
				if e.is_post:
					event("post_spotted", "Enemy %s spotted" % str(e.d["name"]).to_lower(), f, e.gpos)
	if smoke:
		return
	map.show_late()
	refresh_visibility()

func refresh_visibility() -> void:
	for e in entities:
		_show(e)

## Fog of war: one full-screen pass after everything else is drawn. It reads the depth buffer, finds the map
## cell under each pixel and darkens it by the fog mask, so water, foliage, effects and the ground beyond the
## map edge are covered like the terrain. The mask is the viewing faction's fog grid (unexplored / explored /
## visible), eased over time and upscaled with a cubic filter in the shader for soft sight circles.
func _make_fog() -> void:
	_fog_mask = PackedByteArray()
	_fog_mask.resize(4096 * 2)
	_fog_tex = []
	for i in 2:
		_fog_tex.append(ImageTexture.create_from_image(Image.create_from_data(64, 128, false, Image.FORMAT_R8, _fog_mask)))
	_fog_mat = ShaderMaterial.new()
	_fog_mat.shader = load("res://scripts/map/fog.gdshader")
	_fog_mat.render_priority = 120
	_fog_mat.set_shader_parameter("mask0", _fog_tex[0])
	_fog_mat.set_shader_parameter("mask1", _fog_tex[1])
	_fog_mat.set_shader_parameter("explored", float(Data.rules["fog"]["explored"]))
	_fog_mat.set_shader_parameter("span", map.SIZE * map.CELL)
	_fog_mat.set_shader_parameter("outside", float(Data.rules["fog"]["unexplored"]))
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	fog_view = MeshInstance3D.new()
	fog_view.name = "FogOfWar"
	fog_view.mesh = quad
	fog_view.material_override = _fog_mat
	fog_view.custom_aabb = AABB(Vector3(-5000, -5000, -5000), Vector3(10000, 10000, 10000))
	fog_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fog_view.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	fog_view.visible = view_faction != ""
	add_child(fog_view)

## Called every `fog.texture_interval` seconds of real time (windowed runs only): the wanted mask becomes the one the shader
## eases to, over the same time. No loop over the cells here, that took 7 ms ten times a second.
func _update_fog_tex() -> void:
	var fs: RefCounted = factions[view_faction]
	var m: PackedByteArray = fs.explored + fs.vis
	var same := m == _fog_mask
	if same and not _fog_moving:
		return
	_fog_tex.reverse()                 # what was wanted is reached now
	_fog_tex[1].update(Image.create_from_data(64, 128, false, Image.FORMAT_R8, m))
	_fog_mask = m
	_fog_moving = not same
	_fog_mat.set_shader_parameter("mask0", _fog_tex[0])
	_fog_mat.set_shader_parameter("mask1", _fog_tex[1])
	_fog_mat.set_shader_parameter("blend", 0.0)

func _show(e: Node) -> void:
	if xray != null and xray.active:
		e.visible = xray.shows(e)
	elif e.underground:
		e.visible = false
	elif view_faction == "" or e.faction == view_faction:
		e.visible = true
	elif e.is_building:
		if e.faction == "":
			e.visible = factions[view_faction].explored[map.idx(e.cell)] != 0
		else:
			e.visible = e.seen_by.get(view_faction, false)
	else:
		e.visible = visible_to(view_faction, e)

# ------------------------------------------------------------------ events
func stat(k: String) -> void:
	stats[k] = int(stats.get(k, 0)) + 1

func event(kind: String, text: String, f: String, g: Vector2, quiet: bool = false) -> void:
	stat(kind)
	if smoke or shots:
		var n := int(stats[kind])
		if not quiet or n <= 3:
			print("[%6.1fs] %-18s %-8s %s" % [time, kind, f, text])
	if smoke:
		return
	var mine := view_faction == "" or f == view_faction or f == ""
	if mine:
		if not quiet or view_faction != "":
			message.emit(text, g, not quiet)
	elif not quiet and map.in_bounds(map.cell_of(g)) and factions[view_faction].sees_cell(map.cell_of(g)):
		message.emit("Enemy: " + text, g, false)

func end_game(w: String) -> void:
	if over:
		return
	over = true
	winner = w
	event("winner", "%s wins" % Data.factions[w]["name"], w, factions[w].hq.gpos if is_instance_valid(factions[w].hq) else Vector2(32, 32))
	ended.emit(w)

func _smoke_finish() -> void:
	print("==== SMOKE SUMMARY  t=%.0fs  winner=%s" % [time, winner if winner != "" else "none (time limit)"])
	for f in factions:
		var fs: RefCounted = factions[f]
		print("  %-8s supply=%d units=%d posts=%d/%d hq_hp=%d %s" % [f, int(fs.supply), fs.units.size(), fs.posts(true).size(), fs.posts().size(),
			int(fs.hq.hp) if (is_instance_valid(fs.hq) and fs.hq.alive) else 0, str(fs.stats)])
	var keys := stats.keys()
	keys.sort()
	var line := "  events:"
	for k in keys:
		line += " %s=%d" % [k, stats[k]]
	print(line)
	get_tree().quit()

func _take_shot() -> void:
	_shooting = true
	_shot_times.pop_front()
	var is_xr: bool = args.has("xray") and not _xray_shot and not tunnels.entrances.is_empty()
	var idx := 3 - _shot_times.size()
	var at := last_action_g
	if view_faction != "":
		var best := -1e9
		for u in factions[view_faction].units:
			if not u.underground and u.last_combat > best:
				best = u.last_combat
				at = u.gpos
		if _shot_times.size() == 2:
			at = factions[view_faction].hq.gpos + Vector2(2, -2)
	if args.has("xray") and not _xray_shot and not tunnels.entrances.is_empty():
		_xray_shot = true
		at = tunnels.entrances[0].gpos
		if not tunnels.bores.is_empty():
			var pts: PackedVector2Array = tunnels.bores[-1]["pts"]
			at = pts[pts.size() / 2]
		elif not tunnels.jobs.is_empty():
			at = tunnels.jobs[0]["head"]
		xray.set_active(true)
	controller.center_on(at)
	controller._zoom(int(args.get("zoom", str(Data.rules["render"]["zoom_default"]))) - controller._zoom_i)
	for i in 20:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	print("fps at shot: %d" % Engine.get_frames_per_second())
	var img := get_viewport().get_texture().get_image()
	var p := ProjectSettings.globalize_path("res://shots/match_%d.png" % idx)
	if is_xr:
		p = ProjectSettings.globalize_path("res://shots/xray.png")
	img.save_png(p)
	print("SHOT ", p)
	if is_xr:
		xray.set_active(false)
	_shooting = false
	if _shot_times.is_empty() or over:
		_smoke_finish()
