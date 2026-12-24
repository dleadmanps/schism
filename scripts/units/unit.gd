extends "res://scripts/units/entity.gd"
## A mobile unit. Orders are driven by a LimboAI state machine (LimboHSM):
## idle / move / attack / refuel / dig / tunnel / tunnel_dig.

const Brain = preload("res://scripts/units/brain.gd")
const AutoCast = preload("res://scripts/units/auto_cast.gd")
const Climb = preload("res://scripts/units/climb.gd")
const Formation = preload("res://scripts/units/formation.gd")

var move_cls := "foot"
var speed := 1.0
var path: Array = []
var dest := Vector2.ZERO
var moving := false
var fuel := -1.0
var max_fuel := -1.0
var immobile := false
var manning: Variant = null           # the manual gun he serves or walks to (scripts/core/guns.gd)

var hsm: LimboHSM
var state_name := "idle"
var target: Variant = null
var resume_dest: Variant = null       # attack-move destination (Vector2) or null
var anchor := Vector2.ZERO            # the point it holds: set by orders, never by losses
var auto_engage := false
var _foes := {}                       # attackers of a unit without a squad (see Squad.provoke)
var saved_resume: Variant = null
var squad: RefCounted = null
var role := ""                        # used by the computer opponent
var variant := 0

var aura_stacks := 0
var near_refuel := false
var in_cmd_aura := false
var disrupt_t := 0.0
var elixir_t := 0.0
var curse_t := 0.0
var curse_dps := 0.0
var curse_src: Variant = null         # the hexer: his death, or enough distance, breaks the curse
var ability_cd := {}
var pending_curse: Variant = null
# walking in formation (march.gd)
var march := 0                      # number of the squad's march he belongs to, 0 = goes by himself
var lane := false                    # he follows his file along the common way
var lane_off := Vector2.ZERO
var pace := 1.0
var ground := 0.0                    # the best ground under any of them counts for all
var dig_t := 0.0
var idle_time := 0.0
var _status_t := 0.0
var _repath_t := 0.0
# single decisions in a fight: scripts/units/brain.gd
var shifting := false                 # walking to a better place inside its area
var fight_g := Vector2(-99, -99)      # where it stood when this firefight began (attack orders)
var think_t := randf()
var commit_t := 0.0                   # no new place before this time
var alert_t := 0.0
var shot_t := -100.0
var shot_from: Variant = null
var mind := {}                        # what it has looked up lately
var post: Variant = null              # its own place in the squad (Vector2), in cover where there is some (formation.gd)
var post_look: Variant = null         # what it faces there
var post_low := false                 # kneels there
var post_lean := Vector2.ZERO         # tight against a barricade he is drawn this much closer to it; the rules use `gpos`
var lean := Vector2.ZERO
var way_over := {}                    # where the path leads over a barricade, see climb.gd
var climbing := {}                    # he is going over it now
var throw_t := 0.0                    # throwing a grenade (grenade.gd): he does nothing else until it is over
var own_way := false                  # his own decision, not an order: he does not climb for it
var _lost_t := 0.0                    # how long an ordered target has been out of sight
var _was_low := false
var _ability_t := 0.0
var rad := 0.2                        # body radius in cells (separation)
var _stall_t := 0.0
var _stuck_n := 0                     # repaths in a row without getting free
var _last_g := Vector2.ZERO

# tunnels
var underground := false
var route: Array = []                 # entrances still to pass, see Tunnels.route_to
var route_goal := {}                  # what to do after the last one: {g, attack, area, below} or {} (stay there)
var sealed_t := 0.0                   # seconds without any way out
var dig_job: Variant = null
var worker: Variant = null            # scripts/units/worker.gd, on Settlers and Developers only

# crystal shaman / kamikaze
var crystal: Variant = null
var plant_t := -1.0
var plant_at := Vector2.ZERO
var auto_plant := false               # he plants by his own decision: the ground he holds stays the same
var heal_src: Variant = null
var _heal_fx_t := 0.0

func setup(g: Node, uid: String, f: String, at: Vector2) -> void:
	super.setup(g, uid, f, at)
	move_cls = str(d.get("move", "foot"))
	is_air = move_cls == "air"
	speed = float(d.get("speed", 1))
	rad = float(d.get("radius", Data.rules["separation"]["radius"].get(kind, 0.2)))
	if d.has("fuel"):
		max_fuel = float(d["fuel"])
		fuel = max_fuel
	for a in d.get("abilities", []):
		ability_cd[a] = 0.0
	if d.get("worker", false):
		worker = load("res://scripts/units/worker.gd").new(self)
	variant = randi() % 100000
	_status_t = randf() * 0.5
	anchor = at
	if game.visuals:
		var m: Variant = FxP.art("unit", [id, variant]) if FxP.art("has_unit", [id]) != false else null
		if m is Node3D:
			model = m
			add_child(model)
			if model.has_method("top"):
				bar_h = model.top()
				body_h = model.chest()
		else:
			_fallback_model()
		play_anim("idle")
	_build_hsm()

func _build_hsm() -> void:
	hsm = LimboHSM.new()
	hsm.update_mode = LimboHSM.MANUAL
	add_child(hsm)
	var defs := {
		"idle": _up_idle, "move": _up_move, "attack": _up_attack, "refuel": _up_refuel,
		"dig": _up_dig, "tunnel": _up_tunnel, "tunnel_dig": _up_tunnel_dig, "plant": _up_plant, "convert": _up_convert,
	}
	var first: LimboState = null
	for n in defs:
		var st := LimboState.new()
		st.name = n
		st.call_on_enter(_on_enter.bind(n))
		st.call_on_update(defs[n])
		hsm.add_child(st)
		hsm.add_transition(hsm.ANYSTATE, st, StringName(n))
		if first == null:
			first = st
	hsm.initial_state = first
	hsm.initialize(self)
	hsm.set_active(true)

func _on_enter(n: String) -> void:
	state_name = n
	idle_time = 0.0

func _go(n: String) -> void:
	state_name = n
	hsm.dispatch(StringName(n))

# ------------------------------------------------------------------ orders
func _clear() -> void:
	if manning != null:
		game.guns.leave(self)
	march = 0
	pace = 1.0
	ground = 0.0
	target = null
	route.clear()
	route_goal = {}
	resume_dest = null
	auto_engage = false
	shifting = false
	post = null
	pending_curse = null
	plant_t = -1.0
	auto_plant = false
	if worker != null:
		worker.clear()
	if dig_job != null:
		game.tunnels.leave_job(self)

func can_take_orders() -> bool:
	return alive

## `area`: the point the squad was sent to, when `g` is only this member's own place there.
## `below`: g lies in the underground. On the other level than his own he goes there through an entrance.
func order_move(g: Vector2, attack_move: bool = false, area_g: Variant = null, below: bool = false) -> void:
	if not can_take_orders():
		return
	_clear()
	if below or underground:
		area_g = null if below else area_g
		var way: Array = game.tunnels.route_to(self, g, below) if d.get("tunnel", false) else []
		if not way.is_empty():
			_start_route(way, {"g": g, "attack": attack_move, "area": area_g, "below": below})
			return
		if below != underground:       # no way there
			path.clear()
			anchor = gpos
			_go("idle")
			return
	anchor = g if area_g == null else area_g
	if attack_move:
		resume_dest = g
	set_path(g)
	_go("move")

func order_attack(t: Node) -> void:
	if not can_take_orders() or d.get("worker", false):      # workers never fight
		return
	_clear()
	if weapon == null and not d.has("kamikaze"):
		order_move(t.gpos)
		return
	if spares(t) and not provoked_by(t):
		return
	if t.underground != underground:
		order_move(t.gpos, true, null, t.underground)
		return
	target = t
	_repath_t = 0.0
	_lost_t = 0.0
	_go("attack")

func order_stop() -> void:
	if not can_take_orders():
		return
	_clear()
	path.clear()
	anchor = gpos
	_go("idle")

func order_refuel() -> bool:
	if not can_take_orders() or max_fuel <= 0.0 or underground:
		return false
	var b: Variant = game.fac(faction).nearest_refuel(gpos)
	if b == null:
		return false
	var keep: Variant = resume_dest
	_clear()
	saved_resume = keep
	set_path(b.gpos + Vector2(randf_range(-1.2, 1.2), randf_range(-1.2, 1.2)))
	_go("refuel")
	return true

func order_dig() -> bool:
	if not can_take_orders() or not d.get("can_dig", false) or underground:
		return false
	if map.feature[map.idx(cell)] != 0 or not map._ground_ok(cell) or game.can_build_field(faction, cell) != "":
		return false
	_clear()
	path.clear()
	dig_t = float(Data.rules["dig"]["time"])
	FxP.fx("dig", [position])
	_go("dig")
	return true

func order_curse(t: Node) -> void:
	if not can_take_orders() or not ability_cd.has("curse") or underground:
		return
	_clear()
	pending_curse = t
	var r := float(Data.abilities["curse"]["range"])
	if gpos.distance_to(t.gpos) > r:
		set_path(t.gpos)
		_go("move")

## Crystal Shaman: walk to `g`, kneel and channel; a crystal is planted when the channel completes.
func order_plant(g: Vector2) -> String:
	if not can_take_orders() or not ability_cd.has("plant"):
		return "Only a Crystal Shaman can plant"
	if underground:
		return "Not underground"
	if ability_cd["plant"] > 0.0:
		return "Shaman can plant again in %ds" % int(ceil(ability_cd["plant"]))
	var c: Vector2i = map.cell_of(g)
	if not map.passable("foot", c):
		return "Cannot plant a crystal there"
	var land: String = game.can_build_field(faction, c)
	if land != "":
		return land
	_clear()
	plant_at = Vector2(c)
	plant_t = -1.0
	set_path(plant_at)
	_go("plant")
	return ""

## Down at `enter` (skipped by someone who is below already), out at `exit` (null = stay below), then on to `then`.
func order_tunnel(enter: Node, exit: Variant, then: Variant = null) -> void:
	if not can_take_orders() or not d.get("tunnel", false):
		return
	_clear()
	var way: Array = [] if underground else [enter]
	if exit != null and (exit != enter or underground):
		way.append(exit)
	_start_route(way, {} if then == null else {"g": then, "attack": true, "area": null, "below": false})

## Someone below comes up at `exit`.
func order_leave(exit: Node, then: Variant = null) -> void:
	if underground:
		order_tunnel(exit, exit, then)

func _start_route(way: Array, goal_: Dictionary) -> void:
	route = way
	route_goal = goal_
	if route.is_empty():
		return
	if ok(route[0]):              # gone already: _up_tunnel looks for another way
		set_path(route[0].gpos)
	_go("tunnel")

func order_tunnel_dig(job: Dictionary) -> void:
	if not can_take_orders() or not d.get("can_dig", false):
		return
	_clear()
	dig_job = job
	set_path(job["head"] if underground else Vector2(job["from"]))
	_go("tunnel_dig")

## `own`: his own decision, not an order: he goes round barricades, never over them.
func set_path(g: Vector2, own: bool = false) -> void:
	if g != dest:
		_stuck_n = 0
	dest = g
	lane = false
	own_way = own
	way_over = {}
	if is_air:
		path = [g]
		return
	var tc: Vector2i = map.cell_of(g)
	var at: Vector2 = gpos if climbing.is_empty() else climbing["l"]
	var from: Vector2i = map.cell_of(at)
	path = map.find_path("walk" if own and move_cls == "foot" else move_cls, from, tc)
	if not path.is_empty() and map.cell_of(path[-1]) == tc and map.passable(move_cls, tc):
		path[-1] = g
	if move_cls == "foot" and not own and not underground and not map.blocked.is_empty():
		Climb.plan(self, from, at)

# ------------------------------------------------------------------ tick
func tick(dt: float) -> void:
	if not alive:
		return
	if cd > 0.0:
		cd -= dt
	if duck_t > 0.0:
		duck_t -= dt
	if fire_anim_t > 0.0:
		fire_anim_t -= dt
	if disrupt_t > 0.0:
		disrupt_t -= dt
	if elixir_t > 0.0:
		elixir_t -= dt
	for a in ability_cd:
		if ability_cd[a] > 0.0:
			ability_cd[a] -= dt
	if curse_t > 0.0 and (not ok(curse_src) or curse_src.gpos.distance_to(gpos) > float(Data.abilities["curse"]["break_range"])):
		curse_t = 0.0
		game.event("curse_broken", "The curse on %s is broken" % d["name"], faction, gpos, true)
	if curse_t > 0.0:
		curse_t -= dt
		hp -= curse_dps * dt
		if hp <= 0.0:
			die("curse")
			return
	_status_t -= dt
	if _status_t <= 0.0:
		_status_t = 0.5
		_status()
		if not alive:
			return
	if aura_stacks > 0 and hp < max_hp and not underground:
		hp = minf(max_hp, hp + aura_stacks * float(game.fac(faction).aura_def.get("regen", 0)) * dt)
	if heal_src != null and hp < max_hp and is_instance_valid(heal_src) and heal_src.alive:
		hp = minf(max_hp, hp + float(heal_src.d["heal_per_sec"]) * dt)
		_heal_fx_t -= dt
		if _heal_fx_t <= 0.0:
			_heal_fx_t = 1.5
			game.stat("crystal_heal_ticks")
			heal_src.set_anim("heal")
			FxP.fx("crystal_heal", [heal_src.position + Vector3(0, 1.0, 0), body_pos()])
	moving = false
	if throw_t > 0.0:
		throw_t -= dt
	elif climbing.is_empty():
		hsm.update(dt)
	else:
		Climb.tick(self, dt)          # both hands full: no shot, no other decision until he is down
	if not alive:
		return
	_fuel(dt)
	if alive and model != null:
		_ability_t -= dt
		var to_wall := post_lean if at_post() and not moving else Vector2.ZERO
		if lean != to_wall:
			lean = lean.move_toward(to_wall, dt * 0.8)
			sync_pos()
		if model.has_method("set_stance"):
			var hole: bool = map.feature[map.idx(cell)] == map.F_FOXHOLE or map.feature[map.idx(cell)] == map.F_TRENCH
			# behind a barricade, wall, tree or rock he kneels, and shoots from one knee; a hole is deep enough to stand in
			var up := not climbing.is_empty()
			var low: bool = post_low and throw_t <= 0.0 and state_name == "idle" and at_post()
			low = low or (throw_t <= 0.0 and game.time - last_combat < 3.0 and float(mind.get("et", -9.0)) > game.time - 1.5 and float(mind["e"]) <= float(Data.brain["low_cover"]))
			model.set_stance(low and not hole and not up and not moving and not is_air, hole)
			bar_h = model.top()
			body_h = model.chest()
		play_anim("throw" if throw_t > 0.0 else "climb" if Climb.on_top(self) else "ability" if _ability_t > 0.0 or (worker != null and worker.working) else "plant" if plant_t > 0.0 else "dive" if (d.has("kamikaze") and state_name == "attack") else "dig" if (state_name == "dig" or (state_name == "tunnel_dig" and underground and not moving)) else ("fire" if fire_anim_t > 0.0 else ("move" if moving else ("duck" if duck_t > 0.0 else "idle"))))

func _fuel(dt: float) -> void:
	if max_fuel <= 0.0 or underground:
		return
	if near_refuel:
		if fuel < max_fuel:
			fuel = minf(max_fuel, fuel + max_fuel * float(Data.rules["refuel"]["rate_per_sec"]) * dt)
			if fuel >= max_fuel and _was_low:
				_was_low = false
				game.event("refuel", "%s refuelled" % d["name"], faction, gpos, true)
		immobile = false
		return
	fuel -= float(d.get("drain_move" if moving else "drain_idle", 0)) * dt
	if fuel < max_fuel * 0.5:
		_was_low = true
	if fuel <= 0.0:
		fuel = 0.0
		if str(d.get("on_empty", "immobile")) == "crash":
			game.event("crash", "%s ran dry and crashed" % d["name"], faction, gpos, d.has("kamikaze"))
			die("crash")
		else:
			immobile = true

func _status() -> void:
	if underground:
		aura_stacks = 0
		heal_src = null
		near_refuel = false
		return
	var fs: RefCounted = game.fac(faction)
	aura_stacks = fs.aura_stacks(gpos)
	near_refuel = max_fuel > 0.0 and fs.near_refuel(gpos)
	heal_src = fs.crystal_at(gpos) if living else null
	if faction == "concord" and not living:
		in_cmd_aura = fs.commander_near(gpos)
	# automatic return to refuel
	if max_fuel > 0.0 and state_name != "refuel" and not near_refuel and fuel > 0.0:
		var b: Variant = fs.nearest_refuel(gpos)
		if b != null:
			var dist := gpos.distance_to(b.gpos)
			var eff := speed if is_air else speed * 0.55
			var need := dist / eff * float(d.get("drain_move", 1)) * float(Data.rules["refuel"]["return_margin"]) + 3.0
			if fuel <= need and float(d.get("drain_move", 0)) > 0.0:
				order_refuel()
	if climbing.is_empty() and throw_t <= 0.0:
		AutoCast.tick(self)

func speed_now() -> float:
	if immobile:
		return 0.0
	var m: float = maxf(map.speed_mult(move_cls, cell), ground if lane else 0.0)
	if m <= 0.0:
		m = 0.25
	return speed * m * (pace if state_name == "move" else 1.0) * (float(Data.abilities["elixir"]["speed_mult"]) if elixir_t > 0.0 else 1.0)

func step(dt: float) -> void:
	if path.is_empty() or immobile:
		return
	if not is_air and move_cls != "boat" and (map.blocked.has(map.cell_of(path[0])) or map.solid.has(map.cell_of(path[0]))):
		set_path(dest, own_way)
		if path.is_empty():
			return
	var remaining := speed_now() * dt
	# crowding: a unit that is being held back by others settles near its goal or looks for another way
	var sp: Dictionary = Data.rules["separation"]
	if gpos.distance_to(_last_g) < remaining * 0.3:
		_stall_t += dt
	else:
		_stall_t = maxf(0.0, _stall_t - dt)
	_last_g = gpos          # where this step starts: separation pushing it back shows up in the next one
	if _stall_t > float(sp["stall_time"]):
		if path.size() == 1 and gpos.distance_to(path[0]) < float(sp["arrive_radius"]):
			path.clear()
			_stall_t = 0.0
			return
		if _stall_t > 2.5 and not is_air:
			_stall_t = 0.0
			_stuck_n += 1
			if _stuck_n >= 3 and gpos.distance_to(dest) < 3.0:
				path.clear()        # the crowd is in the way and this is close enough
				return
			set_path(dest, own_way)
			if path.is_empty():
				return
	if not way_over.is_empty() and path.size() > 1 and path[0] == way_over["s"] and _stall_t > 0.3 and gpos.distance_to(path[0]) < 0.7:
		path.pop_front()        # comrades stand at the foot of the wall: he goes over from here
	while remaining > 0.0 and not path.is_empty():
		var to: Vector2 = path[0]
		if not way_over.is_empty() and to == way_over["l"]:
			if Climb.begin(self):
				moving = true
				return
			if not way_over.is_empty():      # someone is still on that spot
				_stall_t = 0.0
				return
			if path.is_empty():
				return
			to = path[0]
		var dv := to - gpos
		var dl := dv.length()
		if path.size() > 1 and dl < 0.3:
			path.pop_front()
			continue
		if dl <= remaining:
			gpos = to
			path.pop_front()
			remaining -= dl
		else:
			gpos += dv / dl * remaining
			facing = dv / dl
			remaining = 0.0
	moving = true
	sync_pos()

## Units that hold their spot: others flow around them.
func sep_fixed() -> bool:
	return immobile or state_name == "dig" or plant_t > 0.0 or throw_t > 0.0 or not climbing.is_empty()

# ------------------------------------------------------------------ stance
## Units shoot at whatever comes into range, also while walking, but never leave their ground for it. Told to hold fire
## they shoot on an attack order or an attack-move, and back at whoever attacked their squad.
func may_engage(t: Node) -> bool:
	if spares(t):
		return provoked_by(t)
	if resume_dest != null or (state_name == "attack" and not auto_engage):
		return true
	return fires_freely() or provoked_by(t)

## A computer below "hard" leaves the human's ground alone until its attack is due (opponent.gd, barred). Never true for a human's units.
func spares(t: Node) -> bool:
	var ai: Variant = game.fac(faction).ai
	return ai != null and ai.limited and ai.barred(self, t)

func fires_freely() -> bool:
	return not squad.hold_fire if squad != null else not d.has("kamikaze")

func provoked_by(t: Node) -> bool:
	var foes: Dictionary = squad.foes if squad != null else _foes
	if foes.is_empty():
		return false
	var key: Variant = t.get("squad")
	return float(foes.get(key.id if key != null else -t.eid - 1, -1.0)) > game.time

func provoke(attacker: Variant) -> void:
	if not ok(attacker) or attacker.faction == faction:
		return
	_shot(attacker.gpos)
	var key: Variant = attacker.get("squad")
	var foes: Dictionary = squad.foes if squad != null else _foes
	if squad != null:
		squad.struck_by = attacker
		squad.struck_t = game.time
	foes[key.id if key != null else -attacker.eid - 1] = game.time + float(Data.rules["squad"]["calm_time"])

## Radius (cells) of the ground it holds around `anchor`.
func area() -> float:
	return squad.area() if squad != null else float(Data.brain["area"])

func aimed_at(t: Node) -> float:
	if squad == null or squad.members.size() < 2:
		return 0.0
	var n := 0
	for m in squad.members:
		if is_instance_valid(m) and m != self and m._auto_target == t:
			n += 1
	return n / float(squad.members.size())

## A few steps to a better place, by its own decision. The state stays what it is, and any order ends it.
func shift_to(p: Vector2) -> void:
	set_path(p, true)
	shifting = not path.is_empty()
	take_post({"g": p, "look": null, "low": false})

## Remembers its place (see formation.gd); going there is a separate matter.
func take_post(p: Dictionary) -> void:
	post = p["g"]
	post_look = p["look"]
	post_low = p["low"]
	post_lean = p.get("lean", Vector2.ZERO)

func sync_pos() -> void:
	super.sync_pos()
	if lean != Vector2.ZERO:
		position = map.g2s(gpos + lean) + Vector3(0.0, altitude, 0.0)

func at_post() -> bool:
	return post != null and gpos.distance_to(post) < 0.5

func _face_out() -> void:
	if at_post() and post_look != null:
		facing = (post_look - gpos).normalized()
		sync_pos()

func _shift(dt: float) -> void:
	step(dt)
	if path.is_empty():
		shifting = false
		_face_out()

# ------------------------------------------------------------------ states
func _up_idle(dt: float) -> void:
	idle_time += dt
	if shifting:
		_shift(dt)
	if underground:
		auto_fire(dt)
		return
	if d.has("kamikaze"):
		if squad != null and fires_freely() and _status_t > 0.44:
			var kt: Variant = _kami_acquire(true)
			if kt != null:
				target = kt
				auto_engage = true
				_go("attack")
		return
	auto_fire(dt)
	if fires_freely() or ok(_auto_target) or game.time < alert_t or (squad != null and not squad.foes.is_empty()):
		if worker == null:
			Brain.tick(self, dt)

## `guarding`: only targets inside the leash and worth a drone; else (attack-move) the best one near.
func _kami_acquire(guarding: bool = false) -> Variant:
	return AutoCast.dive_target(self, anchor if guarding else gpos, sight if guarding else sight + 2.0, float(AutoCast.rules()["dive_least"]) if guarding else -10.0)

## Kamikaze: single use. Most hit; some land near (partial damage); some miss completely.
func detonate() -> void:
	if not alive:
		return
	var k: Dictionary = d["kamikaze"]
	var roll := randf()
	var at := gpos
	var outcome := "hit"
	var hit := float(k["hit_chance"])
	var near := hit + float(k["partial_chance"])
	if ok(target):
		at = target.gpos
		if Cover.uses(target):
			hit *= Cover.area_mult(map, target.cell)      # a man in a hole is hard to hit: more dives burst at its rim
	if roll > near:
		outcome = "miss"
		at += Vector2.from_angle(randf() * TAU) * float(k["miss_offset"])
	elif roll > hit:
		outcome = "partial"
		at += Vector2.from_angle(randf() * TAU) * float(k["partial_offset"])
	alive = false
	game.on_death(self, "detonate")
	game.event("kamikaze_" + outcome, "Kamikaze drone: %s" % outcome, faction, at, true)
	FxP.fx("kamikaze_blast", [map.g2s(at), false])
	game.explode(at, float(k["radius"]), float(k["damage"]), faction, {"friendly": true, "pierce": float(k["pierce"]), "size": 0.0})
	queue_free()

func die(cause: String) -> void:
	if alive and d.has("kamikaze"):
		var k: Dictionary = d["kamikaze"]
		alive = false
		game.on_death(self, cause)
		game.event("kamikaze_premature", "Kamikaze drone %s and bursts where it falls" % ("runs dry" if cause == "crash" else "shot down"), faction, gpos, true)
		FxP.fx("kamikaze_blast", [position, true])
		game.explode(gpos, float(k["premature_radius"]), float(k["premature_damage"]), faction, {"friendly": true, "pierce": 0.3, "size": 0.0})
		queue_free()
		return
	super.die(cause)

func take_damage(amount: float, attacker: Variant, opts: Dictionary = {}) -> void:
	var before := hp
	super.take_damage(amount, attacker, opts)
	if alive and plant_t > 0.0 and before - hp >= float(Data.abilities["plant"]["interrupt_damage"]):
		game.event("plant_interrupted", "Shaman's planting interrupted", faction, gpos, true)
		var held := anchor if auto_plant else gpos
		order_stop()
		anchor = held

func _up_plant(dt: float) -> void:
	if plant_t < 0.0:
		step(dt)
		if gpos.distance_to(plant_at) < 0.3 or path.is_empty():
			path.clear()
			plant_t = float(Data.abilities["plant"]["channel"])
		return
	plant_t -= dt
	if plant_t <= 0.0:
		plant_t = -1.0
		ability_cd["plant"] = float(Data.abilities["plant"]["cooldown"])
		game.plant_crystal(self)
		if not auto_plant:
			anchor = gpos
		auto_plant = false
		_go("idle")

func _up_move(dt: float) -> void:
	if underground and game.tunnels.held_up(self):
		auto_fire(dt)
		return
	step(dt)
	auto_fire(dt)
	if resume_dest != null and d.has("kamikaze") and _status_t > 0.44:
		var kt: Variant = _kami_acquire()
		if kt != null:
			target = kt
			_go("attack")
			return
	if resume_dest != null and weapon != null and d.get("chase", true) and _acq_t >= 0.34:
		var t: Variant = acquire(true)
		if t != null and (has_shot(t) or not _wall_to(t)):      # else on along the ordered way, which may lead over
			target = t
			auto_engage = true
			_repath_t = 0.0
			_go("attack")
			return
	if path.is_empty():
		if resume_dest == null or gpos.distance_to(resume_dest) < 2.5 or immobile:
			resume_dest = null
			_arrive()
		else:
			set_path(resume_dest)
			if path.is_empty():
				resume_dest = null
				_arrive()

## A barricade between him and `t`: he does not climb it for a target he picked himself.
func _wall_to(t: Node) -> bool:
	return move_cls == "foot" and not underground and Formation.cross(map, gpos, t.gpos)

## The order is done: it holds the ground it was sent to, or where it stands when it could not get there.
func _arrive() -> void:
	if gpos.distance_to(anchor) > area() + 1.0:
		anchor = gpos
	_face_out()
	_go("idle")

func _end_attack() -> void:
	target = null
	if resume_dest != null:
		var r: Vector2 = resume_dest
		auto_engage = false
		set_path(r)
		_go("move")
	elif auto_engage:
		auto_engage = false
		set_path(post if post != null else anchor, true)
		_go("move")
	else:
		path.clear()
		anchor = gpos
		_go("idle")

func _up_attack(dt: float) -> void:
	if not ok(target) or target.underground != underground:
		_end_attack()
		return
	if not game.visible_to(faction, target, underground):
		# an ordered attack goes on to a building the faction has found, or to where the target was last seen
		var known: bool = target.is_building and target.seen_by.get(faction, false)
		_lost_t += dt
		if auto_engage or (not known and (_lost_t > float(Data.rules["squad"]["lost_time"]) or path.is_empty())):
			_end_attack()
			return
		if known and path.is_empty():
			set_path(target.gpos)
			if path.is_empty() or gpos.distance_to(target.gpos) < 1.5:
				_end_attack()
				return
		step(dt)
		auto_fire(dt)
		return
	_lost_t = 0.0
	if auto_engage and resume_dest == null and (not may_engage(target) or gpos.distance_to(anchor) > sight):
		_end_attack()
		return
	if d.has("kamikaze"):
		path = [target.gpos]
		step(dt)
		if gpos.distance_to(target.gpos) < 0.45:
			detonate()
		return
	if shifting:
		_shift(dt)
		if cd <= 0.0:
			fire_at(target)
		return
	if has_shot(target):
		path.clear()
		if cd <= 0.0:
			fire_at(target)
		if gpos.distance_to(fight_g) > 2.0:
			fight_g = gpos
		if Cover.seeks(self) and not underground:
			Brain.tick(self, dt)
		return
	if auto_engage and _wall_to(target):
		_end_attack()
		return
	var dist := gpos.distance_to(target.gpos)
	if dist < float(weapon.get("min_range", 0)):
		auto_fire(dt)
		return
	_repath_t -= dt
	if _repath_t <= 0.0 or path.is_empty():
		_repath_t = 0.8
		set_path(target.gpos, auto_engage)
	step(dt)
	auto_fire(dt)

func _up_refuel(dt: float) -> void:
	step(dt)
	auto_fire(dt)
	if path.is_empty() and not near_refuel:
		var b: Variant = game.fac(faction).nearest_refuel(gpos)
		if b == null:
			_go("idle")
			return
		if gpos.distance_to(b.gpos) > 1.5:
			set_path(b.gpos + Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)))
	if near_refuel and fuel >= max_fuel * 0.97:
		var r: Variant = saved_resume
		saved_resume = null
		if r != null:
			order_move(r, true)
		else:
			path.clear()
			anchor = gpos
			_go("idle")

## Turning land: all of it is in worker.gd and core/territory.gd.
func _up_convert(dt: float) -> void:
	if worker == null:
		_go("idle")
		return
	worker.tick(dt)

func _up_dig(dt: float) -> void:
	auto_fire(dt)
	dig_t -= dt
	if int(dig_t * 2.0) != int((dig_t + dt) * 2.0):
		FxP.fx("dig", [position])
	if dig_t <= 0.0:
		if map.feature[map.idx(cell)] == 0:
			map.set_feature(cell, map.F_FOXHOLE)
			game.event("foxhole", "Foxhole dug", faction, gpos, true)
			if squad != null:
				squad.in_cover = true          # nobody leaves the hole he has just dug
		anchor = gpos
		_go("idle")

## On the way through one or two entrances (route); after the last one the order in route_goal, or he stays there.
func _up_tunnel(dt: float) -> void:
	var tn: RefCounted = game.tunnels
	if route.is_empty():
		_end_route()
		return
	var e: Variant = route[0]
	if not ok(e):
		# that entrance is gone: another way to the same goal, else he stays where he is
		var to: Dictionary = route_goal
		if to.is_empty() or underground:
			var b: Variant = tn.nearest_way_out(self)
			if b == null:
				_end_route(true)
			else:
				_start_route([b], to)
		else:
			order_move(to["g"], to["attack"], to["area"], to["below"])
		return
	if underground and tn.held_up(self):
		auto_fire(dt)
		return
	step(dt)
	auto_fire(dt)
	if gpos.distance_to(e.gpos) < 0.9:
		route.pop_front()
		if underground:
			tn.go_up(self, e)
		else:
			tn.go_down(self, e)
		anchor = gpos
		if route.is_empty():
			_end_route()
		elif ok(route[0]):        # shot down meanwhile: the next step looks for another way
			set_path(route[0].gpos)
	elif path.is_empty():
		_repath_t -= dt
		if _repath_t <= 0.0:
			_repath_t = 0.4
			set_path(e.gpos)
			if path.is_empty():
				_end_route(true)

func _end_route(give_up: bool = false) -> void:
	var to: Dictionary = route_goal
	route.clear()
	route_goal = {}
	if not give_up and not to.is_empty() and to["below"] == underground:
		order_move(to["g"], to["attack"], to["area"], to["below"])
		return
	path.clear()
	anchor = gpos
	if underground and not give_up:       # make room at the foot of the ladder
		var free: Array = game.tunnels.level.places(gpos, 1, rad * 2.0 + 0.05, game.tunnels.inside.filter(func(u: Node) -> bool: return u != self).map(func(u: Node) -> Vector2: return u.anchor))
		if not free.is_empty():
			order_move(free[0], false, null, true)
			return
	_go("idle")

func _up_tunnel_dig(dt: float) -> void:
	if dig_job == null:
		_go("idle")
		return
	if not underground:
		step(dt)
		auto_fire(dt)
		var at := Vector2(dig_job["from"])
		if gpos.distance_to(at) < 1.2:
			game.tunnels.join_job(self, dig_job)
		elif path.is_empty():
			set_path(at)
			if path.is_empty():
				order_stop()
		return
	auto_fire(dt)
	if ok(_auto_target):
		return
	if not dig_job["diggers"].has(self):
		game.tunnels.join_job(self, dig_job)
		if dig_job == null:
			return
	var to: Vector2 = game.tunnels.work_place(dig_job, self)
	var dv := to - gpos
	if dv.length() > 1.8:
		_repath_t -= dt
		if path.is_empty() or _repath_t <= 0.0:
			_repath_t = 0.8
			set_path(to)
		step(dt)
	elif dv.length() > 0.12:
		path.clear()
		var ng := gpos + dv.limit_length(speed_now() * dt)
		if map.passable(move_cls, map.cell_of(ng)):
			gpos = ng
			sync_pos()
		facing = dv.normalized()
		moving = true
	else:
		var fd: Vector2 = dig_job["head"] - gpos
		facing = dig_job["dir"] if dig_job["kind"] != "room" else (-fd.normalized() if fd != Vector2.ZERO else facing)

func on_attacked(attacker: Variant) -> void:
	if attacker == null:
		_shot(null)
	provoke(attacker)
	if game.fac(faction).ai != null:
		game.fac(faction).ai.note_attack(self, attacker)

## He is being shot at: he looks around at once.
func _shot(from: Variant) -> void:
	shot_t = game.time
	shot_from = from
	alert_t = game.time + float(Data.rules["squad"]["calm_time"])
	think_t = minf(think_t, randf_range(0.1, 0.4))

# ------------------------------------------------------------------ modifiers
func acc_mult() -> float:
	var m := 1.0 + aura_stacks * float(game.fac(faction).aura_def.get("accuracy", 0))
	if elixir_t > 0.0:
		m *= float(Data.abilities["elixir"]["accuracy_mult"])
	if faction == "concord" and not living:
		var c: Dictionary = Data.abilities["commander_aura"]
		if disrupt_t > 0.0:
			m *= float(c["death_accuracy_mult"])
		elif in_cmd_aura:
			m *= float(c["accuracy_mult"])
		elif game.fac(faction).commanders <= 0:
			m *= float(c["no_commander_accuracy_mult"])
	return m

func cd_mult() -> float:
	if faction == "concord" and not living and in_cmd_aura and disrupt_t <= 0.0:
		return float(Data.abilities["commander_aura"]["cooldown_mult"])
	return 1.0

func dmg_taken_mult() -> float:
	var m := 1.0 - aura_stacks * float(game.fac(faction).aura_def.get("damage_resist", 0))
	if elixir_t > 0.0:
		m *= float(Data.abilities["elixir"]["damage_taken_mult"])
	return m

# ------------------------------------------------------------------ abilities
func cast_curse(t: Node) -> String:
	var c: Dictionary = Data.abilities["curse"]
	if ability_cd.get("curse", 1.0) > 0.0:
		return "Curse not ready"
	if not t.living:
		return "The curse finds nothing living in the machine"
	if gpos.distance_to(t.gpos) > float(c["range"]):
		return "Out of range"
	if underground or t.underground:
		return "Not underground"
	if not game.visible_to(faction, t):
		return "No sight of the target"
	ability_cd["curse"] = float(c["cooldown"])
	t.curse_t = float(c["duration"])
	t.set("curse_src", self)
	t.provoke(self)
	t.curse_dps = float(c["damage"]) / float(c["duration"])
	fire_anim_t = 0.6
	facing = (t.gpos - gpos).normalized()
	_ability_t = 0.8
	FxP.fx("hex", [t.position])
	game.event("curse", "Hexer curses %s" % t.d["name"], faction, t.gpos)
	return ""

func cast_elixir() -> String:
	var e: Dictionary = Data.abilities["elixir"]
	if ability_cd.get("elixir", 1.0) > 0.0:
		return "Elixir not ready"
	if underground:
		return "Not underground"
	ability_cd["elixir"] = float(e["cooldown"])
	var n := 0
	for u in game.fac(faction).units:
		if u.living and not u.underground and gpos.distance_to(u.gpos) <= float(e["radius"]):
			u.elixir_t = float(e["duration"])
			n += 1
	_ability_t = 0.8
	FxP.fx("elixir", [position])
	game.event("elixir", "Hexer's elixir emboldens %d" % n, faction, gpos, true)
	return ""

# ------------------------------------------------------------------ fallback visuals
func _fallback_model() -> void:
	var c := fcolor()
	var dk := c.darkened(0.45)
	match kind:
		"infantry":
			var cap := CapsuleMesh.new()
			cap.radius = 0.28
			cap.height = 1.75
			add_shape(cap, Vector3(0, 0.88, 0), c)
			var mark := Color(0.85, 0.7, 0.55)
			if d.get("commander", false):
				mark = Color(1, 1, 0.5)
			elif id == "ub_hexer":
				mark = Color(0.7, 0.3, 0.9)
			elif id == "ub_shaman":
				mark = Color(0.4, 1.0, 0.9)
			var hd := SphereMesh.new()
			hd.radius = 0.2
			hd.height = 0.4
			add_shape(hd, Vector3(0, 1.85, 0), mark)
			box(Vector3(0.08, 0.08, 0.9), Vector3(0.2, 1.2, 0.4), Color(0.1, 0.1, 0.1))
			bar_h = 2.4
		"vehicle", "boat":
			box(Vector3(1.8, 1.0, 3.8), Vector3(0, 0.8, 0), c)
			box(Vector3(1.5, 0.7, 1.4), Vector3(0, 1.6, -0.3), dk)
			box(Vector3(0.12, 0.12, 1.4), Vector3(0, 2.1, 0.6), Color(0.1, 0.1, 0.1))
			bar_h = 3.0
		"robot":
			if id == "cc_android":
				var cap2 := CapsuleMesh.new()
				cap2.radius = 0.3
				cap2.height = 1.9
				add_shape(cap2, Vector3(0, 0.95, 0), c.lightened(0.25))
				box(Vector3(0.36, 0.12, 0.2), Vector3(0, 1.7, 0.22), Color(1, 0.25, 0.25))
				box(Vector3(0.08, 0.08, 0.9), Vector3(0.22, 1.2, 0.4), Color(0.2, 0.2, 0.25))
				bar_h = 2.5
			else:
				box(Vector3(2.2, 1.0, 2.8), Vector3(0, 0.5, 0), dk)
				box(Vector3(1.6, 1.4, 1.8), Vector3(0, 1.7, 0), c)
				box(Vector3(0.2, 0.2, 1.6), Vector3(0, 2.0, 1.2), Color(1, 0.3, 0.3))
				bar_h = 3.4
		"drone":
			var ds := 0.5 if d.has("kamikaze") else 1.0
			box(Vector3(1.6, 0.25, 1.6) * ds, Vector3.ZERO, c if not d.has("kamikaze") else Color(1.0, 0.45, 0.2))
			box(Vector3(0.5, 0.4, 1.0) * ds, Vector3(0, -0.1, 0.2), dk)
			bar_h = 1.2

func _process(_dt: float) -> void:
	if model != null and visible:
		face_model()
