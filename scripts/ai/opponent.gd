extends Node
## Computer opponent. High-level behaviour is a LimboAI behaviour tree (BTPlayer, ticked once per game
## second); the leaves call the ai_* / cond_* / act_* methods below. It plays by the fog of war: it only
## knows enemy posts it has seen (the enemy HQ location is known to both sides from the start).

const BTCall = preload("res://scripts/ai/bt_call.gd")
const AutoCast = preload("res://scripts/units/auto_cast.gd")
const Cover = preload("res://scripts/units/cover.gd")

var game: Node
var f := ""
var fs: RefCounted
var enemy := ""
var efs: RefCounted
var map: Node3D
var bt: BTPlayer

var wave: Array = []
var wave_active := false
var wave_start_v := 0.0
var wave_value := 400.0       # supply a wave must be worth; grows after each lost one
var wave_target: Variant = null
var wave_target_g := Vector2.ZERO
var gather_t := 0.0
var threat_g := Vector2.ZERO
var threat_t := -100.0
var _expand_t := 15.0
var _posts_lost := 0
var _log_t := -1              # smoke runs print the balance of power once a minute
var _post_at := {}            # eid -> place of every living post
var _lost_at: Array = []      # [{g, t}] where posts were lost: not rebuilt there for a while
var _dig_state := 0
var _diggers: Array = []
var _dig_wait := 0.0
var tunnel_in: Variant = null
var tunnel_out: Variant = null
var _posts_fortified := {}
var _sensor_t := 25.0
var _recon_t := -100.0
var _cmd_t := -100.0
var _kami_t := -100.0
var _scout_t := -200.0
var _super_t := 0.0           # last time the superweapon was not ready
var eco_ai: RefCounted = null    # farms and datacenters: scripts/ai/economy_ai.gd
var land_ai: RefCounted = null   # workers and land: scripts/ai/territory_ai.gd
var site_ai: RefCounted = null   # claims, holds and retakes strongholds: scripts/ai/stronghold_ai.gd
var lvl := {}                 # data/difficulty.json: the handicap against a human, "hard" = none
var limited := false          # false on "hard" and in AI against AI: then nothing below changes anything
var sent := {}                # squad id -> true: the squads that may attack the human's ground now
var surplus_army := INF       # army value up to which economy_ai.gd spends what is left over
var attacks := 0              # big attacks launched so far
var _marched := {}            # squad id -> its last order {g, t}
var _cover_t := {}            # squad id -> when it last looked for cover
var _raids := {}              # tunnel entrance eid -> time a squad was sent through

func setup(g: Node, faction: String) -> void:
	game = g
	f = faction
	fs = g.fac(faction)
	enemy = Data.other(faction)
	efs = g.fac(enemy)
	map = g.map
	lvl = g.level(faction)
	limited = int(lvl["first_attack"]) > 0
	if float(lvl["surplus_army"]) >= 0.0:
		surplus_army = float(lvl["surplus_army"])
	name = "Opponent_" + faction
	var root := BTSequence.new()
	for m in ["ai_economy", "ai_expand", "ai_abilities", "ai_special", "ai_wave_plan"]:
		root.add_child(_call(m))
	var sel := BTSelector.new()
	var defend := BTSequence.new()
	defend.add_child(_call("cond_base_threatened"))
	defend.add_child(_call("act_defend"))
	var assault := BTSequence.new()
	assault.add_child(_call("cond_wave_ready"))
	assault.add_child(_call("act_assault"))
	sel.add_child(defend)
	sel.add_child(assault)
	sel.add_child(_call("act_gather_and_scout"))
	root.add_child(sel)
	var tree := BehaviorTree.new()
	tree.set_root_task(root)
	bt = BTPlayer.new()
	bt.update_mode = BTPlayer.MANUAL
	bt.behavior_tree = tree
	bt.set_scene_root_hint(self)
	add_child(bt)

func _call(m: String) -> BTTask:
	var t := BTCall.new()
	t.method = StringName(m)
	return t

func think() -> void:
	if game.smoke and int(game.time) % 60 == 0 and int(game.time) != _log_t:
		_log_t = int(game.time)
		print("LEAD %d %s army=%d income=%.1f posts=%d eco=%d hq=%d" % [_log_t, f, int(_army_value()), fs.income(), fs.posts(true).size(), fs.economy().size(), int(fs.hq.hp) if is_instance_valid(fs.hq) else 0])
	_assign_roles()
	if eco_ai == null and ResourceLoader.exists("res://scripts/ai/economy_ai.gd"):
		eco_ai = load("res://scripts/ai/economy_ai.gd").new(self)
	if eco_ai != null:
		eco_ai.think()
	if land_ai == null and game.territory != null:
		land_ai = load("res://scripts/ai/territory_ai.gd").new(self)
	if land_ai != null:
		land_ai.think()
	if site_ai == null and game.sites != null:
		site_ai = load("res://scripts/ai/stronghold_ai.gd").new(self)
	if site_ai != null:
		site_ai.think()
	bt.update(1.0)
	if limited:
		_stand_down()

func note_attack(u: Node, _attacker: Variant) -> void:
	if not is_instance_valid(fs.hq):
		return
	if u.gpos.distance_to(fs.hq.gpos) < 14.0 or u.is_building:
		threat_g = u.gpos
		threat_t = game.time

func on_tunnel_done(st: Variant, exit: Variant) -> void:
	tunnel_in = st
	tunnel_out = exit
	for u in _diggers:
		if is_instance_valid(u) and u.alive:
			u.role = "army"
	_diggers.clear()
	_dig_state = 3

# ------------------------------------------------------------------ difficulty: how early and with how much it attacks a human
## The human's own land, but not the ground around a stronghold, which is open to both from the start.
func on_human_ground(g: Vector2) -> bool:
	return game.owner_at(map.cell_of(g)) == enemy and not game.strongholds.any(func(b: Node) -> bool: return b.gpos.distance_to(g) <= 7.0)

func quiet() -> bool:
	return limited and game.time < float(lvl["quiet"])

func quiet_at(g: Vector2) -> bool:
	return quiet() and on_human_ground(g)

## The whole way of an armed scout lies on own land: in the quiet time it does not drive past the human's men.
func _own_way(u: Node, c: Vector2i) -> bool:
	return game.owner_at(c) == f and map.find_path(u.move_cls, u.cell, c).all(func(p: Vector2) -> bool: return not on_human_ground(p))

func off_limits(g: Vector2) -> bool:
	return limited and on_human_ground(g)

## True when `u` must leave `t` alone unless shot at: it is on the human's ground and u's squad is not part of an attack.
func barred(u: Node, t: Node) -> bool:
	return limited and not (u.squad != null and sent.has(u.squad.id)) and on_human_ground(t.gpos)

## Squads the present attack may have, small ones between the big ones included.
func attack_size() -> int:
	return int(lvl["first_attack"]) + maxi(0, attacks - 1) * int(lvl["growth"])

## Small raids beside the big attacks: only after the first of those, and they count.
func may_raid() -> bool:
	return not limited or (attacks > 0 and not quiet() and sent.size() < attack_size())

func send_squad(sq: RefCounted) -> void:
	if limited:
		sent[sq.id] = true

## Whoever still goes for something that has moved onto the human's ground lets it go.
func _stand_down() -> void:
	var alive := {}
	for u in fs.units:
		if u.squad != null:
			alive[u.squad.id] = true
		if u.state_name == "attack" and u.ok(u.target) and barred(u, u.target) and not u.provoked_by(u.target):
			if u.squad != null and u.squad.focus != null:
				u.squad.order_stop()
			else:
				u.order_stop()
	for k in sent.keys():
		if not alive.has(k):
			sent.erase(k)

## The squads of the next attack: those of the army nearest to the front, at most as many as the level allows; from three on, every
## third may be a swarm.
func _party() -> Array:
	var goal := _enemy_hq_g()
	var men: Array = []
	var swarms: Array = []
	for sq in fs.squads:
		var ms: Array = sq.alive()
		if ms.is_empty() or ms[0].underground or sq.size() * 2 <= sq.max_size or sent.has(sq.id):
			continue
		if ms[0].role == "army":
			men.append(sq)
		elif ms[0].role == "kamikaze":
			swarms.append(sq)
	men.sort_custom(func(a: RefCounted, b: RefCounted) -> bool: return a.centre().distance_to(goal) < b.centre().distance_to(goal))
	if men.is_empty():
		return []
	var room := attack_size() - sent.size()
	var out: Array = swarms.slice(0, clampi(attack_size() / 3, 0, maxi(0, room - 1)))
	return men.slice(0, maxi(0, room - out.size())) + out

# ------------------------------------------------------------------ helpers
func _count(uid: String) -> int:
	var n := 0
	for sq in fs.squads:
		if sq.uid == uid:
			n += 1
	for b in fs.buildings:
		for q in b.queue:
			if q["id"] == uid:
				n += 1
	return n

func _role_units(r: String) -> Array:
	var out: Array = []
	for u in fs.units:
		if u.role == r and u.alive:
			out.append(u)
	return out

func _enemy_hq_g() -> Vector2:
	return Vector2(map.hq_cells[enemy])

func _forward_post() -> Node:
	var best: Node = fs.hq
	var bd: float = fs.hq.gpos.distance_to(_enemy_hq_g())
	for b in fs.posts(true):
		var dd: float = b.gpos.distance_to(_enemy_hq_g())
		if dd < bd:
			bd = dd
			best = b
	return best

func _known_enemy_buildings() -> Array:
	var out: Array = []
	for b in efs.buildings:
		if b.alive and b.seen_by.get(f, false) and not b.is_barricade and not b.is_turret and not b.is_stronghold:      # turrets are fought on the way, strongholds are stronghold_ai.gd's
			out.append(b)
	return out

func _assign_roles() -> void:
	for u in fs.units:
		if u.role != "":
			continue
		# escorts and crews stay with their specialist (the squad leash keeps them close)
		if u.squad != null and u.squad.escort != "" and u.id != u.squad.uid:
			u.role = "escort"
		elif u.squad != null and u.squad.size() > 1 and u.squad.alive()[0] != u and u.squad.alive()[0].role != "":
			u.role = u.squad.alive()[0].role
		elif u.d.get("worker", false):
			u.role = "worker"      # led by the territory AI
		elif u.id == "cc_recon_drone":
			u.role = "scout"
		elif u.id == "ub_shaman":
			u.role = "shaman"
		elif u.id == "ub_hexer":
			u.role = "hexer"      # behind the men: his elixir reaches 4.5 cells, alone in front he dies after one
		elif u.id == "cc_kamikaze":
			u.role = "kamikaze"
		elif u.id == "ub_technical" and _role_units("scout").is_empty() and game.time - _scout_t > 150.0:
			u.role = "scout"      # one lone jeep at a time, and a lost one is not replaced at once
			_scout_t = game.time
		elif u.d.get("commander", false):
			u.role = "cmd"
		elif u.id == "ub_patrol_boat":
			u.role = "boat"
		elif (u.id == "ub_rifleman" or u.id == "cc_android") and _role_units("guard").is_empty():
			u.role = "guard"
		else:
			u.role = "army"

# ------------------------------------------------------------------ economy / expansion
func ai_economy() -> bool:
	_reinforce()
	if fs.queued() >= 2 or fs.units.size() + fs.queued_men() + 3 >= int(Data.rules["economy"]["unit_cap"]):
		return true
	var want := {}
	if f == "unbound":
		want = {"ub_rifleman": 3.0, "ub_technical": 1.5, "ub_mortar": 1.5, "ub_hexer": 1.0}
		if _count("ub_shaman") < 2:
			want["ub_shaman"] = 1.0
		for b in fs.posts(true):
			if map.nearest_water(b.cell, 7).x >= 0 and _count("ub_patrol_boat") < 1:
				want["ub_patrol_boat"] = 1.0
	else:
		want = {"cc_android": 3.0, "cc_kamikaze": 1.5, "cc_sentinel": 1.5, "cc_strike_drone": 1.0, "cc_recon_drone": 1.0, "cc_commander": 0.8}
		# a commander needs an army to lead, and a lost one is not replaced at once
		if _count("cc_commander") == 0 and game.time - _cmd_t > 150.0 and _army_value() >= 350.0:
			want = {"cc_commander": 1.0}
		else:
			want.erase("cc_commander")
		if _count("cc_recon_drone") >= 1 or game.time - _recon_t < 75.0:
			want.erase("cc_recon_drone")
		# spent swarms are gone, so a head count alone would rebuy them without end
		if game.time - _kami_t < 60.0:
			want.erase("cc_kamikaze")
	var pick := ""
	var best := 1e9
	for uid in want:
		var r: float = (_count(uid) + 0.5) / want[uid]
		if r < best:
			best = r
			pick = uid
	if pick == "":
		return true
	var want_posts := _want_posts()
	var reserve := (float(Data.buildings[str(Data.factions[f]["post"])]["cost"]) + 20.0) if (fs.posts().size() < want_posts and game.time > 25.0 and _army_for_post() and fs.stats["posts_lost"] <= _posts_lost) else 0.0
	if fs.supply < float(Data.units[pick]["cost"]) + reserve + _super_reserve():
		return true
	var where: Node = fs.hq
	if pick == "ub_patrol_boat":
		for b in fs.posts(true):
			if map.nearest_water(b.cell, 7).x >= 0:
				where = b
	elif str(Data.units[pick].get("move", "")) != "air" and randf() < 0.6:
		where = _forward_post()
	if where.train_problem(pick) != "":        # its queue is full, or it was lost: the next one that can
		var other: Variant = game.trainer_near(f, where.gpos, pick)
		if other != null:
			where = other
	if where.enqueue(pick) == "":
		if pick == "cc_recon_drone":
			_recon_t = game.time
		elif pick == "cc_commander":
			_cmd_t = game.time
		elif pick == "cc_kamikaze":
			_kami_t = game.time
	return true

## Depleted squads standing next to an HQ or working post draw one replacement per think.
func _reinforce() -> void:
	var keep := float(Data.buildings[str(Data.factions[f]["post"])]["cost"]) * 0.5
	for sq in fs.squads:
		# expendable swarms and drones are rebought whole; replacements never starve the build queue
		if sq.uid == "cc_kamikaze" or sq.alive().is_empty() or sq.alive()[0].is_air:
			continue
		if sq.size() < sq.max_size and fs.supply > keep + 150.0 + _super_reserve() and sq.reinforce_point() != null:
			if sq.reinforce() == "":
				return

## Sends a unit's squad: those of it with the same task walk in formation; called for each man, the squad gets one order.
func _mv(u: Node, g: Vector2, attack_move: bool, jitter: float) -> void:
	var sq: Variant = u.squad
	if sq == null:
		u.order_move(g + Vector2(randf_range(-jitter, jitter), randf_range(-jitter, jitter)), attack_move)
		return
	var a := float(sq.id) * 2.39996
	var to: Vector2 = g + Vector2(cos(a), sin(a)) * jitter * 0.8
	var last: Dictionary = _marched.get(sq.id, {})
	if not last.is_empty() and game.time - last["t"] < 1.5 and last["g"].distance_to(to) < 1.0:
		return
	_marched[sq.id] = {"g": to, "t": game.time}
	var men: Array = sq.alive().filter(func(m: Node) -> bool: return not m.underground and (m == u or ((m.role == u.role or m.role == "escort") and (m.state_name == "idle" or m.state_name == "move"))))
	sq.order_move(to, attack_move, [] if men.size() == sq.size() else men)

# ------------------------------------------------------------------ cover: squads take it on order only, so the AI has to give that order
## Sends a squad into cover near `g` when at least half of it finds a place there; asks again after `wait` s. `fits`: a test for the point.
func take_cover(sq: Variant, g: Vector2, r: float, wait: float = 15.0, fits: Callable = Callable()) -> bool:
	if sq == null or sq.in_cover or sq.joining != null or float(_cover_t.get(sq.id, -99.0)) > game.time - wait:
		return false
	if not sq.d.has("weapon") or not sq.alive().any(func(m: Node) -> bool: return Cover.seeks(m)) or sq.alive().any(func(m: Node) -> bool: return m.underground or m.role == "digger"):
		return false
	_cover_t[sq.id] = game.time
	var p: Variant = sq.cover_near(g, r)
	if p == null or (fits.is_valid() and not fits.call(sq, p)) or not sq.order_cover(p):
		return false
	game.stat("ai_cover_" + f)
	return true

## Defenders fight from cover when the enemy is about in range from there. True: the squad stays where it is.
func _fights_from_cover(sq: Variant) -> bool:
	if sq == null or not sq.d.has("weapon"):
		return false
	var far: float = sq.centre().distance_to(threat_g)
	var reach := float(sq.d["weapon"]["range"])
	if sq.in_cover:
		return far <= reach + 2.5
	return far <= reach + 1.5 and far > 2.5 and take_cover(sq, sq.centre(), 2.5, 10.0)

func _want_posts() -> int:
	return mini(4, 1 + int(game.time / 110.0))

## What the fighting units in the field are worth in supply. Head counts would favour the side with cheap men.
func _army_value() -> float:
	var v := 0.0
	for sq in fs.squads:
		if sq.d.has("weapon") and sq.uid != "cc_kamikaze":
			v += float(sq.d["cost"]) * sq.packs * sq.size() / float(sq.max_size)
	return v

func _army_for_post() -> bool:
	return _army_value() >= 200.0 * (1 + fs.posts().size())

func _enemy_near(g: Vector2, r: float) -> bool:
	for e in game.targets_for(f):
		if e.weapon != null and e.gpos.distance_to(g) <= r and game.visible_to(f, e):
			return true
	return false

func ai_expand() -> bool:
	_expand_t -= 1.0
	if _expand_t > 0.0:
		return true
	_expand_t = 8.0
	var bid := str(Data.factions[f]["post"])
	# an army comes first: posts that nobody guards are only gifts to the enemy
	var now := {}
	for b in fs.posts():
		now[b.eid] = b.gpos
	for k in _post_at:
		if not now.has(k):
			_lost_at.append({"g": _post_at[k], "t": game.time})
	_post_at = now
	_lost_at = _lost_at.filter(func(l: Dictionary) -> bool: return game.time - l["t"] < 240.0)
	var lost: int = int(fs.stats["posts_lost"])
	if lost > _posts_lost:
		_posts_lost = lost
		_expand_t = 45.0
		return true
	if fs.posts().size() >= _want_posts() or not _army_for_post():
		return true
	if fs.posts().size() >= 6 or fs.supply < float(Data.buildings[bid]["cost"]) + 20.0 + _super_reserve():
		return true
	var eh := _enemy_hq_g()
	var best := Vector2i(-1, -1)
	var bs := 1e9
	for rc in map.road_cells:
		var d_e: float = Vector2(rc).distance_to(eh)
		if d_e < 17.0:
			continue
		for off in [Vector2i(1, 1), Vector2i(-1, -1), Vector2i(2, 0), Vector2i(0, 2)]:
			var c: Vector2i = rc + off
			if not map.in_bounds(c) or map.terr(c) == "road":
				continue
			var near := 1e9
			for b in fs.buildings:
				if b.d.has("aura"):
					near = minf(near, b.gpos.distance_to(Vector2(c)))
			if near < 9.0 or _enemy_near(Vector2(c), 11.0) or _lost_at.any(func(l: Dictionary) -> bool: return l["g"].distance_to(Vector2(c)) < 10.0):
				continue
			var s := d_e - 0.2 * near + randf() * 1.5
			if s < bs and game.can_place(f, bid, c) == "":
				bs = s
				best = c
	if best.x >= 0:
		game.place(f, bid, best)
		_expand_t = 20.0
	return true

# ------------------------------------------------------------------ abilities
func _value(e: Node) -> float:
	if e.is_building:
		if e.is_hq:
			return 120.0
		if e.is_post:
			return 170.0
		if e.d.get("economy", false):
			return 150.0
		if e.is_tunnel:
			return 110.0
		return 20.0
	# what one man is worth, not his whole squad
	return float(e.d.get("man_cost", float(e.d.get("cost", 50)) / float(e.d.get("squad_size", 1)))) * (1.3 if e.living else 1.0)

func _strike_score(g: Vector2, r: float, need_vis: bool) -> float:
	var s := 0.0
	for e in game.entities:
		if not e.alive or e.is_air or e.underground or e.faction == "":
			continue
		if e.gpos.distance_to(g) > r:
			continue
		if e.faction == f:
			s -= _value(e) * 1.5
		elif e.is_building:
			if e.seen_by.get(f, false):
				s += _value(e)
		elif not need_vis or game.visible_to(f, e):
			if game.visible_to(f, e):
				s += _value(e)
	return s

## Supply put aside for the superweapon during the last 90 s before it is ready, and until it is used.
func _super_reserve() -> float:
	var ab := "orbital" if f == "concord" else "napalm"
	return float(Data.abilities[ab]["cost"]) * clampf(1.0 - float(fs.cds[ab]) / 90.0, 0.0, 1.0) + (eco_ai.reserve() if eco_ai != null else 0.0)

func ai_abilities() -> bool:
	if quiet():
		return true
	var ab := "orbital" if f == "concord" else "napalm"
	if game.ability_ready(f, ab) != "":
		_super_t = game.time
		return true
	var ad: Dictionary = Data.abilities[ab]
	var r := float(ad["radius"])
	var best_g := Vector2.ZERO
	var best := 0.0
	var cands: Array = []
	for e in game.targets_for(f):
		if e.is_air or e.underground or e.is_barricade:
			continue
		if e.is_building:
			if e.seen_by.get(f, false) and (ab == "napalm" or fs.sees_cell(e.cell)):
				cands.append(e.gpos)
		elif game.visible_to(f, e):
			cands.append(e.gpos)
	if ab == "orbital":
		for j in game.tunnels.jobs:
			if j["revealed"] > 0 and j["faction"] != f and fs.sees_cell(map.cell_of(j["head"])):
				cands.append(j["head"])
				best = 220.0
				best_g = j["head"]
	for g in cands:
		var s := _strike_score(g, r + (1.5 if ab == "napalm" else 0.0), true)
		if s > best:
			best = s
			best_g = g
	# wait for a target worth the price; settle for less only after holding it for a while
	if best >= maxf(200.0, 340.0 - (game.time - _super_t)):
		if ab == "orbital":
			game.cast_orbital(f, best_g)
		else:
			game.cast_napalm(f, best_g)
	return true

# ------------------------------------------------------------------ faction specials
func ai_special() -> bool:
	if f == "unbound":
		_unbound_special()
	else:
		_concord_special()
	return true

func _group() -> Array:
	var out: Array = []
	var src: Array = wave if wave_active and not limited else fs.units      # below "hard" helpers stay at home
	for u in src:
		if limited and not wave.is_empty() and src != wave and wave.has(u):
			continue
		if is_instance_valid(u) and u.alive and not u.underground and u.living and u.weapon != null and u.role != "guard" and u.role != "digger" and u.role != "hexer":
			out.append(u)
	return out

## Shamans and hexers keep behind the riflemen; when and where they plant is their own decision (auto_cast.gd).
func _shamans() -> void:
	var sh := _role_units("shaman") + _role_units("hexer")
	var grp := _group()
	if sh.is_empty() or grp.is_empty():
		return
	var ctr := Vector2.ZERO
	for u in grp:
		ctr += u.gpos
	ctr /= grp.size()
	var behind: Vector2 = ctr + (fs.hq.gpos - ctr).normalized() * 1.8
	for u in sh:
		if u.state_name == "plant" or u.underground:
			continue
		if u.gpos.distance_to(behind) > 3.5 and (u.state_name == "idle" or u.dest.distance_to(behind) > 4.0):
			u.order_move(behind + Vector2(randf_range(-1, 1), randf_range(-1, 1)))

## Kamikazes wait at the forward post (refuelling) and are thrown at what is worth it, as far as their fuel goes.
func _kamikazes() -> void:
	var fp := _forward_post()
	for u in _role_units("kamikaze"):
		if u.state_name == "attack" or u.state_name == "refuel":
			continue
		var t: Variant = AutoCast.dive_target(u, u.gpos, u.fuel * u.speed * 0.8, float(AutoCast.rules()["dive_least_far"]))
		if t != null:
			u.order_attack(t)
		elif u.state_name == "idle" and u.gpos.distance_to(fp.gpos) > 2.5:
			u.order_move(fp.gpos + Vector2(randf_range(-1.5, 1.5), randf_range(-1.5, 1.5)))

func _unbound_special() -> void:
	_shamans()
	# guards dig in
	for u in _role_units("guard"):
		if u.state_name == "idle" and u.idle_time > 6.0 and not u.underground and not u.post_low and map.feature[map.idx(u.cell)] == 0:
			u.order_dig()
	# sandbags in front of new posts
	for b in fs.posts(true):
		if not _posts_fortified.has(b.eid):
			_posts_fortified[b.eid] = true
			var dir: Vector2 = (_enemy_hq_g() - b.gpos).normalized()
			for k in [-1, 1]:
				var c: Vector2i = map.cell_of(b.gpos + dir * 3.0 + Vector2(-dir.y, dir.x) * k * 1.5)
				if map.terr(c) != "road" and fs.supply > 60.0:
					game.place(f, str(Data.factions[f]["barricade"]), c)
	# flanking tunnel
	match _dig_state:
		0:
			if game.time > 140.0 and not quiet() and fs.posts(true).size() >= 1 and fs.supply >= 60.0:
				for u in fs.units:
					if u.id == "ub_rifleman" and (u.role == "army" or u.role == "guard") and _diggers.size() < 3 and not u.underground:
						u.role = "digger"
						_diggers.append(u)
				if _diggers.size() >= 2:
					var fp := _forward_post()
					var home: Vector2 = (fs.hq.gpos - fp.gpos).normalized()
					var spots: Array = game.formation(fp.gpos + home * 2.5, _diggers.size(), _diggers)
					for i in _diggers.size():
						_diggers[i].order_move(spots[i])
					_dig_state = 1
					_dig_wait = 0.0
				else:
					for u in _diggers:
						u.role = "army"
					_diggers.clear()
		1:
			_dig_wait += 1.0
			_diggers = _diggers.filter(func(u: Variant) -> bool: return is_instance_valid(u) and u.alive)
			if _diggers.is_empty():
				_dig_state = 0
				return
			var ready := true
			for u in _diggers:
				if u.state_name != "idle":
					ready = false
			if ready or _dig_wait > 60.0:
				var lead: Node = _diggers[0]
				var eh := _enemy_hq_g()
				var dir2: Vector2 = (eh - lead.gpos).normalized()
				var side := Vector2(-dir2.y, dir2.x) * (1.0 if randf() < 0.5 else -1.0)
				var want: Vector2 = eh - dir2 * 7.0 + side * 8.0
				var maxl := float(Data.rules["tunnel"]["max_length"]) - 3.0
				if lead.gpos.distance_to(want) > maxl:
					want = lead.gpos + (want - lead.gpos).normalized() * maxl
				var err := "x"
				for k in 10:
					var c2: Vector2i = map.cell_of(want + Vector2(randf_range(-2, 2), randf_range(-2, 2)) * float(k > 0))
					err = game.tunnels.start_dig(f, _diggers, c2)
					if err == "":
						break
				if err == "":
					_dig_state = 2
				else:
					for u in _diggers:
						u.role = "army"
					_diggers.clear()
					_dig_state = 0 if game.time < 500.0 else 4
		2:
			var any := false
			for u in _diggers:
				if is_instance_valid(u) and u.alive:
					any = true
			if not any:
				_diggers.clear()
				_dig_state = 0 if game.time < 500.0 else 4
		3:
			if tunnel_in == null or not is_instance_valid(tunnel_in) or not tunnel_in.alive or not is_instance_valid(tunnel_out) or not tunnel_out.alive:
				tunnel_in = null
				tunnel_out = null
				_dig_state = 0 if game.time < 500.0 else 4

## A found entrance that leads somewhere is used before it is collapsed: one ground squad goes through and
## attacks what it finds at the other end. Returns true while the entrance should be left standing.
func _raid(ent: Node) -> bool:
	if _raids.has(ent.eid):
		return game.time - _raids[ent.eid] < 60.0
	if not may_raid():
		return false
	var out: Variant = null
	var bd: float = ent.gpos.distance_to(_enemy_hq_g()) - 5.0
	for e in game.tunnels.component(ent):
		if e != ent and e.gpos.distance_to(_enemy_hq_g()) < bd:
			bd = e.gpos.distance_to(_enemy_hq_g())
			out = e
	if out == null:
		return false
	for sq in fs.squads:
		var ms: Array = sq.alive()
		if ms.size() < 3 or sq.uid != "cc_android" or sq.centre().distance_to(ent.gpos) > 25.0 or not (ms[0].role == "army" or ms[0].role == "guard"):
			continue
		if wave_active and wave.has(ms[0]):
			continue
		for u in ms:
			u.role = "raider"
			u.order_tunnel(ent, out, out.gpos + (_enemy_hq_g() - out.gpos).normalized() * 2.0)
		_raids[ent.eid] = game.time
		send_squad(sq)
		game.event("tunnel_raid", "%s goes down a found tunnel" % sq.title(), f, ent.gpos)
		return true
	return false

## Raiders above ground go for the nearest known structure within reach, then rejoin the army.
func _raiders() -> void:
	for u in _role_units("raider"):
		if u.underground or u.state_name != "idle":
			continue
		var best: Variant = null
		var bd := 14.0
		for b in _known_enemy_buildings():
			if not b.is_sensor and b.gpos.distance_to(u.gpos) < bd:
				bd = b.gpos.distance_to(u.gpos)
				best = b
		if best != null:
			u.order_attack(best)
		else:
			u.role = "army"
			sent.erase(u.squad.id if u.squad != null else -1)

func _concord_special() -> void:
	_kamikazes()
	_sensor_t -= 1.0
	if _sensor_t <= 0.0:
		_sensor_t = 12.0
		var have := 0
		for b in fs.buildings:
			if b.is_sensor:
				have += 1
		if have < mini(4, 1 + fs.posts().size()) and fs.sensor_cost() < 120.0 and _army_value() >= 250.0 and fs.supply >= fs.sensor_cost() + 30.0:
			var eh := _enemy_hq_g()
			var spots: Array = []
			# chokepoints: our side of the bridge / fords on the roads, then in front of each post
			for rc in map.road_cells:
				var t: String = map.terr(rc)
				if (t == "bridge" or t == "ford") and fs.sees_cell(rc):
					spots.append(Vector2(rc) + (fs.hq.gpos - Vector2(rc)).normalized() * 3.0)
			for b in fs.buildings:
				if b.d.has("aura"):
					spots.append(b.gpos + (eh - b.gpos).normalized() * 4.0)
			spots.shuffle()
			for s in spots:
				var c: Vector2i = map.cell_of(s)
				var covered := false
				for b in fs.buildings:
					if b.is_sensor and b.gpos.distance_to(Vector2(c)) < 8.0:
						covered = true
				if not covered and game.place(f, "cc_seismic_sensor", c) == "":
					break
	# react to pings: send the guards to look; known entrances get collapsed
	if not fs.pings.is_empty():
		var p: Dictionary = fs.pings[-1]
		if game.time - p["t"] < 3.0 and not off_limits(p["g"]):
			threat_g = p["g"]
			threat_t = game.time
	_raiders()
	for b in efs.buildings:
		if b.is_tunnel and b.alive and b.seen_by.get(f, false) and not off_limits(b.gpos) and not _raid(b):
			for u in _role_units("guard"):
				if u.state_name == "idle":
					if game.visible_to(f, b):
						u.order_attack(b)
					else:
						u.order_move(b.gpos, true)

# ------------------------------------------------------------------ defend / assault / gather
func cond_base_threatened() -> bool:
	if game.time - threat_t < 8.0:
		return true
	for e in efs.units:
		if e.underground or not game.visible_to(f, e) or off_limits(e.gpos):
			continue
		for b in fs.buildings:
			if (b.d.has("aura") or b.d.get("economy", false)) and b.gpos.distance_to(e.gpos) < 10.0:
				threat_g = e.gpos
				threat_t = game.time
				return true
	return false

func act_defend() -> bool:
	for u in fs.units:
		if u.weapon == null or u.underground or u.role == "digger" or u.role == "scout" or u.role == "boat":
			continue
		if wave_active and wave.has(u) and u.gpos.distance_to(threat_g) > 18.0:
			continue
		if u.gpos.distance_to(threat_g) > 30.0 or u.role == "hexer":
			continue
		if _fights_from_cover(u.squad):
			continue
		if u.state_name == "idle" or (u.state_name == "move" and u.dest.distance_to(threat_g) > 6.0):
			_mv(u, threat_g, true, 1.5)
	if wave_active:
		act_assault()
	return true

func _pick_target() -> void:
	wave_target = null
	var from: Vector2 = _forward_post().gpos
	var bd := 1e9
	# a wave this strong ends the match instead of clearing side targets
	var finish := _worth(wave) >= 800.0
	for b in _known_enemy_buildings():
		if b.is_hq or b.is_sensor or finish:
			continue
		var dd: float = b.gpos.distance_to(from)
		if dd < bd:
			bd = dd
			wave_target = b
	if wave_target == null and is_instance_valid(efs.hq) and efs.hq.alive:
		wave_target = efs.hq
	if wave_target != null:
		wave_target_g = wave_target.gpos

## Supply value of the armed units in a list. Waves are sized by it, because a head count sends the side
## with cheap men in at half strength.
func _worth(units: Array) -> float:
	var v := 0.0
	for u in units:
		if u.weapon != null:
			v += float(u.d.get("man_cost", float(u.d.get("cost", 50)) / float(u.d.get("squad_size", 1))))
	return v

func cond_wave_ready() -> bool:
	return wave_active

func ai_wave_plan() -> bool:
	_wave_plan()
	return true

func _wave_plan() -> bool:
	wave = wave.filter(func(u: Variant) -> bool: return is_instance_valid(u) and u.alive)
	if wave_active:
		if _worth(wave) < wave_start_v * 0.35:
			wave_active = false
			for u in wave:
				u.role = "army"
			wave.clear()
			for sq in fs.squads:
				if sent.has(sq.id) and sq.alive().any(func(m: Node) -> bool: return m.role == "army" or m.role == "kamikaze"):
					sent.erase(sq.id)
			wave_value = minf(wave_value + 160.0, 1200.0)
			gather_t = 0.0
			return false
		return true
	if limited:
		return _limited_wave()
	var army := _role_units("army")
	var worth := _worth(army)
	gather_t += 1.0
	if game.time > 100.0 and (worth >= wave_value or (worth >= 260.0 and gather_t > 120.0)):
		wave = army
		wave_active = true
		wave_start_v = worth
		_pick_target()
		gather_t = 0.0
		game.event("ai_wave", "%s launches a wave of %d at %s" % [f, wave.size(), wave_target.d["name"] if wave_target != null else "?"], f, wave_target_g, true)
		for u in wave:
			_send(u, true)
		return true
	return false

## Below "hard": the first attack comes when the quiet time ends, with few squads; each later one is bigger, after a pause.
func _limited_wave() -> bool:
	gather_t += 1.0
	if quiet() or (attacks > 0 and gather_t < float(lvl["pause"])):
		return false
	attacks += 1                     # so that _party() knows the size of this one
	var party := _party()
	# a later attack waits for most of its squads, not for ever
	if party.is_empty() or (party.size() * 3 < attack_size() * 2 and gather_t < float(lvl["pause"]) * 2.0):
		attacks -= 1
		return false
	wave = []
	for sq in party:
		send_squad(sq)
		wave.append_array(sq.alive().filter(func(m: Node) -> bool: return m.role == "army"))
	wave_active = true
	wave_start_v = _worth(wave)
	_pick_target()
	gather_t = 0.0
	game.event("ai_wave", "%s launches attack %d with %d squads (%d) at %s" % [f, attacks, party.size(), wave.size(), wave_target.d["name"] if wave_target != null else "?"], f, wave_target_g, true)
	for u in wave:
		_send(u, true)
	return true

func _send(u: Node, fresh: bool) -> void:
	if u.underground:
		return
	var g: Vector2 = wave_target_g + Vector2(randf_range(-2.0, 2.0), randf_range(-2.0, 2.0))
	if fresh and tunnel_in != null and is_instance_valid(tunnel_in) and tunnel_in.alive and is_instance_valid(tunnel_out) and tunnel_out.alive and u.d.get("tunnel", false):
		var direct: float = u.gpos.distance_to(wave_target_g)
		if u.gpos.distance_to(tunnel_in.gpos) + 4.0 < direct and tunnel_out.gpos.distance_to(wave_target_g) < direct:
			u.order_tunnel(tunnel_in, tunnel_out, g)
			return
	_mv(u, wave_target_g, true, 2.0)

func act_assault() -> bool:
	if wave_target == null or not is_instance_valid(wave_target) or not wave_target.alive:
		_pick_target()
		if wave_target == null:
			return true
		for u in wave:
			if u.state_name != "tunnel":
				_send(u, false)
	var ctr := Vector2.ZERO
	var n := 0
	for u in wave:
		if u.underground:
			continue
		ctr += u.gpos
		n += 1
		if u.state_name == "idle" and u.gpos.distance_to(wave_target_g) > 5.0:
			_send(u, false)
		elif u.state_name == "idle" and game.visible_to(f, wave_target) and u.weapon != null:
			u.order_attack(wave_target)
	if n > 0:
		ctr /= n
		for c in ([] if limited else _role_units("cmd")):      # below "hard" the commander leads at home
			var back: Vector2 = ctr + (fs.hq.gpos - ctr).normalized() * 3.5
			if c.gpos.distance_to(back) > 3.0 and (c.state_name == "idle" or c.dest.distance_to(back) > 4.0):
				c.order_move(back)
	_scouts()
	return true

func act_gather_and_scout() -> bool:
	var fp := _forward_post()
	var rally: Vector2 = fp.gpos + (fs.hq.gpos - fp.gpos).normalized() * 2.0 if fp != fs.hq else fs.hq.gpos + (_enemy_hq_g() - fs.hq.gpos).normalized() * 4.0
	for u in fs.units:
		if u.underground:
			continue
		if u.state_name != "idle":
			continue
		var more := 3.0 if u.squad != null and u.squad.in_cover else 0.0
		if u.role == "army" or u.role == "cmd":
			if u.gpos.distance_to(rally) > 6.0 + more:
				_mv(u, rally, u.role == "army", 2.5)
			elif u.idle_time > 2.0:
				take_cover(u.squad, u.squad.hold_point() if u.squad != null else rally, 2.5, 25.0)
		elif u.role == "guard":
			if u.gpos.distance_to(fs.hq.gpos) > 8.0 + more:
				_mv(u, fs.hq.gpos + Vector2(0, 3), true, 2.5)
			elif u.idle_time > 2.0:
				take_cover(u.squad, u.squad.hold_point() if u.squad != null else fs.hq.gpos, 3.0, 25.0)
	_scouts()
	return true

func _scouts() -> void:
	for u in _role_units("scout"):
		if u.state_name != "idle":
			continue
		var best := Vector2(-1, -1)
		var bs := 1e9
		for k in 14:
			var c := Vector2i(randi_range(2, 61), randi_range(2, 61))
			if u.move_cls == "wheeled":
				c = map.road_cells[randi() % map.road_cells.size()]
			if fs.explored[map.idx(c)] != 0 and k < 10:
				continue
			if u.weapon != null and quiet() and u.move_cls != "boat" and not _own_way(u, c):
				continue
			if u.is_air and Vector2(c).distance_to(_enemy_hq_g()) < 11.0:
				continue
			var s: float = Vector2(c).distance_to(_enemy_hq_g()) * 0.6 + Vector2(c).distance_to(u.gpos) * 0.3 + randf() * 6.0
			if u.max_fuel > 0.0 and u.is_air:
				var b: Variant = fs.nearest_refuel(Vector2(c))
				if b != null and b.gpos.distance_to(Vector2(c)) > u.speed * u.max_fuel * 0.36:
					continue
			if s < bs:
				bs = s
				best = Vector2(c)
		if best.x >= 0:
			u.order_move(best, true)
	for u in _role_units("boat"):
		if u.state_name == "idle":
			var i := randi_range(14, 50)
			var off := 3.0 * sin(i * 0.33)
			u.order_move(Vector2(i + off, i - off), true)
