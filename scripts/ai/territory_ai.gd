extends RefCounted
## The computer opponent's land policy: a few workers, sent to where the next command post should stand, lent a squad as
## guard. They never run away: the guard goes to the one in danger. Enemy workers it can see are hunted. Called once a second by opponent.gd.

var ai: Node                 # the Opponent
var game: Node
var map: Node3D
var f := ""
var uid := ""
var _next_buy := 0.0
var _seen := {}              # worker eid -> where it was last (a loss marks the place as dangerous)
var _losses := 0             # in a row, without a worker getting real work done
var _retry := {}             # worker eid -> time of its next look for a goal
var _bad: Array = []         # [{g, t}] places to avoid for a while
var _hunted := {}            # enemy eid -> time a squad was last sent
var _guard: Variant = null   # the lent squad

func _init(opponent: Node) -> void:
	ai = opponent
	game = opponent.game
	map = game.map
	f = opponent.f
	uid = "ub_worker" if f == "unbound" else "cc_worker"

func _cfg(k: String) -> float:
	return float(game.territory.rules["ai"][k])

func think() -> void:
	if game.get("territory") == null or not Data.units.has(uid):
		return
	var ws := _workers()
	var now := {}
	for u in ws:
		now[u.eid] = u.gpos
		if u.worker.done >= int(_cfg("good_work")):
			_losses = 0
	for k in _seen:
		if not now.has(k):
			_losses += 1
			_avoid(_seen[k], 120.0)
			_next_buy = maxf(_next_buy, game.time + _cfg("rebuy_delay") * mini(_losses, 6))
	_seen = now
	_bad = _bad.filter(func(b: Dictionary) -> bool: return b["t"] > game.time)
	_buy()
	for u in ws:
		_run(u)
	_lend_guard(ws)
	_hunt()

func _workers() -> Array:
	var out: Array = []
	for u in ai.fs.units:
		if u.alive and u.get("worker") != null:
			out.append(u)
	return out

func _buy() -> void:
	if game.time < _next_buy:
		return
	var want := 0
	for k in ["first_worker", "second_worker", "third_worker"]:
		if game.time >= _cfg(k):
			want += 1
	if want == 3 and ai.fs.supply < _cfg("third_supply"):
		want = 2
	if ai._count(uid) >= want or ai.fs.supply < float(Data.units[uid]["cost"]) + _cfg("worker_reserve") + _eco_reserve():
		return
	var at: Node = ai._forward_post()
	if at.enqueue(uid) == "" or (at != ai.fs.hq and ai.fs.hq.enqueue(uid) == ""):
		_next_buy = game.time + _cfg("rebuy_delay")

func _eco_reserve() -> float:
	var eco: Variant = ai.get("eco_ai")
	return eco.reserve() if eco != null else 0.0

# ------------------------------------------------------------------ one worker
func _run(u: Node) -> void:
	if u.underground:
		return
	if float(_retry.get(u.eid, 0.0)) > game.time:
		return
	if u.worker.active():
		# it stays and works whoever comes near (user rule): the guard has to help. Only land it can never turn is given up.
		if u.worker.state != "blocked" or u.worker.stalled < _cfg("stall"):
			return
		_avoid(Vector2(u.worker.goal), 60.0)
	_retry[u.eid] = game.time + _cfg("retry")
	var c := _goal(u)
	if c.x < 0:
		if u.worker.active():
			u.order_stop()
		return
	if _in_danger(Vector2(c)):                    # safer cells are chosen before it goes, not by running afterwards
		_avoid(Vector2(c), 30.0)
		return
	if game.territory.order_convert(u, c) != "":
		_avoid(Vector2(c), 40.0)

## More armed enemies in sight around `g` than own men to keep them off.
func _in_danger(g: Vector2) -> bool:
	var foes := _armed_near(ai.efs.units, g, _cfg("danger_range"), true)
	return foes > 0 and _armed_near(ai.fs.units, g, _cfg("guard_range"), false) < foes

func _armed_near(list: Array, g: Vector2, r: float, need_sight: bool) -> int:
	var n := 0
	for e in list:
		if e.alive and not e.underground and (e.weapon != null or e.d.has("kamikaze")) and e.gpos.distance_to(g) <= r:
			if not need_sight or game.visible_to(f, e):
				n += 1
	return n

func _avoid(g: Vector2, sec: float) -> void:
	_bad.append({"g": g, "t": game.time + sec})

func _is_bad(g: Vector2, r: float) -> bool:
	for b in _bad:
		if b["g"].distance_to(g) < r:
			return true
	return false

## Land wanted next: the road spot nearest the enemy where a post would link up, else the front line along the roads.
func _goal(u: Node) -> Vector2i:
	var land: RefCounted = game.territory
	var eh: Vector2 = ai._enemy_hq_g()
	var link := float(Data.buildings[str(Data.factions[f]["post"])]["link_range"]) - 1.0
	var nodes: Array = []
	for b in ai.fs.buildings:
		if b.d.has("aura") and b.alive:
			nodes.append(b.gpos)
	var known: Array = ai._known_enemy_buildings()
	var site := Vector2i(-1, -1)
	var bs := 1e9
	for rc in map.road_cells:
		if land.owner_at(rc) == f or not land.is_land(rc) or ai.quiet_at(Vector2(rc)):
			continue
		var g := Vector2(rc)
		if g.distance_to(eh) < _cfg("site_enemy_hq") or _is_bad(g, 5.0) or _claimed(u, g):
			continue
		var near := 1e9
		for n in nodes:
			near = minf(near, n.distance_to(g))
		if near < _cfg("site_spacing") or near > link:
			continue
		var s: float = g.distance_to(eh) + g.distance_to(u.gpos) * 0.35
		for b in known:
			if b.gpos.distance_to(g) < 8.0:
				s += 12.0
		if s < bs:
			bs = s
			site = rc
	if site.x >= 0:
		var c := _step_towards(u, site)
		if c.x >= 0:
			return c
	bs = 1e9
	var front := Vector2i(-1, -1)
	for rc in map.road_cells:
		if land.owner_at(rc) == f or ai.quiet_at(Vector2(rc)):
			continue
		var g2 := Vector2(rc)
		var s2: float = g2.distance_to(u.gpos) + g2.distance_to(eh) * 0.3
		if s2 >= bs or g2.distance_to(eh) < 14.0 or _is_bad(g2, 5.0) or _claimed(u, g2):
			continue
		if land.can_convert(f, rc) == "":
			bs = s2
			front = rc
	return front

## The farthest cell on the way to `site` that can be ordered now.
func _step_towards(u: Node, site: Vector2i) -> Vector2i:
	if game.territory.can_convert(f, site) == "":
		return site
	var way: Array = map.find_path("foot", u.cell, site)
	for i in range(way.size() - 1, -1, -1):
		var c: Vector2i = map.cell_of(way[i])
		if not _is_bad(way[i], 5.0) and not ai.quiet_at(way[i]) and game.territory.can_convert(f, c) == "":
			return c
	return Vector2i(-1, -1)

func _claimed(u: Node, g: Vector2) -> bool:
	for w in game.territory.workers:
		if w.active() and w.unit != u and w.unit.faction == f and Vector2(w.goal).distance_to(g) < 6.0:
			return true
	return false

# ------------------------------------------------------------------ guard and hunt
func _lend_guard(ws: Array) -> void:
	var lead: Variant = null
	var pressed: Array = ws.filter(func(u: Node) -> bool: return u.worker.active() and _in_danger(u.gpos))
	for u in (pressed if not pressed.is_empty() else ws):
		if u.worker.active() and (lead == null or u.gpos.distance_to(ai._enemy_hq_g()) < lead.gpos.distance_to(ai._enemy_hq_g())):
			lead = u
	if _guard != null and (_guard.size() == 0 or lead == null):
		for m in _guard.alive():
			if m.role == "land_guard":
				m.role = "army"
		_guard = null
	if lead == null:
		return
	if _guard == null:
		_guard = _spare_squad(Vector2(lead.worker.goal), not pressed.is_empty())
		if _guard == null:
			return
		for m in _guard.alive():
			m.role = "land_guard"
	var post: Vector2 = Vector2(lead.worker.goal) + (ai._enemy_hq_g() - Vector2(lead.worker.goal)).normalized() * 2.5
	if _guard.focus == null and _guard.centre().distance_to(post) > 4.0 and (_guard.goal == null or _guard.goal.distance_to(post) > 2.0 or _idle(_guard)):
		_guard.order_move(post, true)

func _idle(sq: RefCounted) -> bool:
	for m in sq.alive():
		if m.state_name != "idle":
			return false
	return true

## The nearest foot squad of the army that is not in a wave, if the army can do without it or a worker is in danger.
func _spare_squad(g: Vector2, urgent: bool) -> Variant:
	var army := 0
	var best: Variant = null
	var bd := 1e9
	for sq in ai.fs.squads:
		var ms: Array = sq.alive()
		if ms.is_empty() or ms[0].role != "army" or ms[0].weapon == null:
			continue
		army += ms.size()
		if (sq.uid != "ub_rifleman" and sq.uid != "cc_android") or ai.wave.has(ms[0]) or ms[0].underground or ms.any(func(m: Node) -> bool: return m.role != "army"):
			continue
		var dd: float = sq.centre().distance_to(g)
		if dd < bd:
			bd = dd
			best = sq
	return best if urgent or army >= int(_cfg("guard_min_army")) else null

func _hunt() -> void:
	for e in ai.efs.units:
		if e.get("worker") == null or not e.alive or float(_hunted.get(e.eid, -100.0)) > game.time - 6.0 or not game.visible_to(f, e) or ai.off_limits(e.gpos):
			continue
		var best: Variant = null
		var bd := _cfg("hunt_range")
		for sq in ai.fs.squads:
			var ms: Array = sq.alive()
			if ms.is_empty() or ms[0].weapon == null or not ["army", "guard", "land_guard"].has(ms[0].role) or sq.focus != null or ai.wave.has(ms[0]):
				continue
			if ms[0].state_name == "attack" or ms[0].underground:
				continue
			var dd: float = sq.centre().distance_to(e.gpos)
			if dd < bd:
				bd = dd
				best = sq
		if best != null:
			_hunted[e.eid] = game.time
			game.stat("worker_hunt")
			best.order_attack(e)
