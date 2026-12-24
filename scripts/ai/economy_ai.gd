extends RefCounted
## The computer opponent's farms and datacenters: when to buy the next one, where it stands, squads lent to burn those of
## the enemy it has found, and what is left over: more troops at every HQ and post, further posts. Called once a second by
## opponent.gd, which also adds reserve() to what it keeps unspent.

## [seconds in which the next one earns its price, match time from which that is worth it]: cheap ones come early, dear ones late.
## Losses are replaced under the same plan.
const PLAN := [[67, 0], [80, 45], [96, 130], [115, 230], [138, 350], [166, 500], [199, 680], [239, 900]]
const PACE := 20.0             # s of match time per one wanted at most, so that troops are bought in between
const ENOUGH := 500.0          # no more while this much lies unspent: the army cannot use what it has
const REBUILD_WAIT := 20.0     # s to wait per recent loss, less for one that soon earns its price
const QUICK := 70.0            # one that earns its price within this time is built also while the base is under attack
const LOST_TIME := 120.0       # s before ground where one was lost is used again
const RAID_EVERY := 45.0
const RAID_ARMY := 450.0       # supply value the army must have before it lends a squad
const SPARE := 150.0           # what stays in hand when the surplus is spent
const POST_SURPLUS := 500.0    # surplus from which posts beyond the opponent's own plan are built
const MOST_POSTS := 6
const TIGHT := 15              # so few men below the unit cap, dear ones are preferred: the cap counts heads, not supply
## Fighting units for the surplus and their shares. Specialists that need a leader or a pause stay with opponent.gd.
const MIX := {"unbound": {"ub_rifleman": 3.0, "ub_technical": 1.5, "ub_mortar": 1.5, "ub_hexer": 1.0},
	"concord": {"cc_android": 3.0, "cc_sentinel": 1.5, "cc_strike_drone": 1.0}}

var ai: Node
var game: Node
var map: Node3D
var f := ""
var bid := ""
var _had := 0
var _at := {}                  # eid -> place of every living economy building
var _lost_at: Array = []       # [{g, t}] where one was lost: that ground is left alone for a while
var _losses := 0               # recent losses in a row; each makes the next rebuild wait longer
var _wait_t := 0.0             # no building before this time
var _no_site := false
var _raid: Variant = null      # the lent squad
var _raid_on: Variant = null   # its target
var _raid_t := 90.0
var _post_t := 0.0             # no look for a further post before this time

func _init(opponent: Node) -> void:
	ai = opponent
	game = opponent.game
	map = game.map
	f = opponent.f
	bid = opponent.fs.economy_id

func think() -> void:
	if bid == "":
		return
	var n: int = ai.fs.economy().size()
	var now := {}
	for b in ai.fs.economy():
		now[b.eid] = b.gpos
	for k in _at:
		if not now.has(k):
			_lost_at.append({"g": _at[k], "t": game.time})
	_at = now
	_lost_at = _lost_at.filter(func(l: Dictionary) -> bool: return game.time - l["t"] < LOST_TIME)
	_losses = _lost_at.size()
	if n < _had:
		_wait_t = maxf(_wait_t, game.time + REBUILD_WAIT * mini(_losses, 3) * clampf(_pays(n) / QUICK, 0.25, 1.0))
	_had = n
	_build()
	_spend()
	_raids()

## Seconds in which one more earns its price when n are standing.
func _pays(n: int) -> float:
	var bd: Dictionary = Data.buildings[bid]
	return float(bd["cost"]) * pow(float(bd["cost_growth"]), n) / float(bd["income"])

func _wanted() -> int:
	var n := 0
	while n < 40 and game.time >= n * PACE:
		var pays := _pays(n)
		var from := 1e9
		for p in PLAN:
			if pays <= float(p[0]) + 0.5:
				from = p[1]
				break
		if game.time < from:
			break
		n += 1
	return n

func _due() -> bool:
	return bid != "" and ai.fs.supply < ENOUGH and ai.fs.economy().size() < _wanted() and (_pays(ai.fs.economy().size()) <= QUICK or not _threatened())

func _threatened() -> bool:
	return game.time - ai.threat_t < 8.0

## Supply the army may not touch, because the next economy building is due.
func reserve() -> float:
	return ai.fs.build_cost(bid) if _due() and not _no_site and game.time >= _wait_t else 0.0

func _build() -> void:
	if not _due() or game.time < _wait_t or ai.fs.supply < ai.fs.build_cost(bid):
		return
	var c := _site()
	_no_site = c.x < 0
	if _no_site:
		_wait_t = game.time + 15.0      # wait for more land or another post
		return
	var err: String = game.place(f, bid, c)
	_wait_t = game.time + (2.0 if err == "" else 10.0)

## The site farthest from the enemy that an HQ or working post can run.
func _site() -> Vector2i:
	var eh: Vector2 = ai._enemy_hq_g()
	var r := int(Data.buildings[bid]["power_range"])
	var cands := {}
	for b in ai.fs.buildings:
		if not (b.is_hq or b.is_post) or not b.working():
			continue
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c: Vector2i = b.cell + Vector2i(dx, dy)
				if dx * dx + dy * dy <= r * r and not cands.has(c) and map.buildable(c) and game.owner_at(c) == f:
					# behind the HQ first; a little closer in when it makes no difference
					cands[c] = -Vector2(c).distance_to(eh) + 0.3 * Vector2(dx, dy).length()
	var order := cands.keys()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return cands[a] < cands[b])
	for c in order:
		if game.can_place(f, bid, c) == "" and not ai._enemy_near(Vector2(c), 12.0) and not _lost_at.any(func(l: Dictionary) -> bool: return l["g"].distance_to(Vector2(c)) < 8.0):
			return c
	return Vector2i(-1, -1)

# ------------------------------------------------------------------ surplus
## What is in hand beyond the reserves for the superweapon, the next economy building and the next planned post.
func _surplus() -> float:
	var post := float(Data.buildings[str(Data.factions[f]["post"])]["cost"]) + 20.0
	return ai.fs.supply - SPARE - ai._super_reserve() - (post if ai.fs.posts().size() < ai._want_posts() else 0.0)

## opponent.gd trains two squads at a time on the whole map, which an income above about 25 a second outruns. The rest goes to
## every HQ and working post whose queue is empty, the foremost first.
## A level of difficulty limits it with `surplus_army` in opponent.gd: the army's supply value up to which the surplus is spent
## (0 = never, missing = no limit).
func _spend() -> void:
	var most: Variant = ai.get("surplus_army")
	if most != null and ai._army_value() + _in_training() >= float(most):
		return
	if ai.fs.queued() < 2 and _room() > 3:
		return                   # its own purchase comes first
	var at: Array = ai.fs.buildings.filter(func(b: Node) -> bool: return (b.is_hq or b.is_post) and b.working() and b.queue.is_empty())
	var eh: Vector2 = ai._enemy_hq_g()
	at.sort_custom(func(a: Node, b: Node) -> bool: return a.gpos.distance_to(eh) < b.gpos.distance_to(eh))
	for b in at:
		var uid := _pick_troops()
		if most != null and ai._army_value() + _in_training() >= float(most):
			return
		if uid == "" or _surplus() < float(Data.units[uid]["cost"]) or b.enqueue(uid) != "":
			break
	if _surplus() >= POST_SURPLUS:
		_further_post()

func _in_training() -> float:
	var v := 0.0
	for b in ai.fs.buildings:
		for q in b.queue:
			v += float(Data.units[q["id"]]["cost"])
	return v

## Men that still fit under the unit cap.
func _room() -> int:
	return int(Data.rules["economy"]["unit_cap"]) - ai.fs.units.size() - ai.fs.queued_men()

func _pick_troops() -> String:
	var room := _room()
	var pick := ""
	var best := 1e9
	for uid in MIX[f]:
		var men := int(Data.units[uid].get("squad_size", 1))
		if men > room:
			continue
		var share: float = MIX[f][uid]
		if room < TIGHT:
			share *= float(Data.units[uid]["cost"]) / men / 40.0
		var r: float = (ai._count(uid) + 0.5) / share
		if r < best:
			best = r
			pick = uid
	return pick

## One more post than planned, on own land beside a road, as far forward as is quiet: another place to train and more ground to build on.
func _further_post() -> void:
	if game.time < _post_t or ai.fs.posts().size() < ai._want_posts() or ai.fs.posts().size() >= MOST_POSTS or not ai._army_for_post() or _threatened():
		return
	_post_t = game.time + 20.0
	var bid := str(Data.factions[f]["post"])
	var eh: Vector2 = ai._enemy_hq_g()
	var nodes: Array = ai.fs.buildings.filter(func(b: Node) -> bool: return b.d.has("aura"))
	var cands := {}
	for rc in map.road_cells:
		for off in [Vector2i(1, 1), Vector2i(-1, -1), Vector2i(2, 0), Vector2i(0, 2)]:
			var c: Vector2i = rc + off
			var g := Vector2(c)
			if not map.in_bounds(c) or map.terr(c) == "road" or game.owner_at(c) != f or g.distance_to(eh) < 17.0:
				continue
			if nodes.all(func(b: Node) -> bool: return b.gpos.distance_to(g) >= 9.0) and not ai._lost_at.any(func(l: Dictionary) -> bool: return l["g"].distance_to(g) < 10.0):
				cands[c] = g.distance_to(eh)
	var order := cands.keys()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return cands[a] < cands[b])
	for c in order:
		if game.can_place(f, bid, c) == "" and not ai._enemy_near(Vector2(c), 11.0):
			game.place(f, bid, c)
			return

# ------------------------------------------------------------------ raids
func _raids() -> void:
	if _raid != null:
		var men: Array = _raid.alive()
		var over: bool = men.is_empty() or not is_instance_valid(_raid_on) or not _raid_on.alive
		if not over and _raid.focus == null:
			_raid.order_attack(_raid_on)
		if over:
			for m in men:
				if m.role == "eco_raid":
					m.role = "army"
			ai.sent.erase(_raid.id)
			_raid = null
			_raid_on = null
		return
	if game.time < _raid_t or not ai.may_raid() or ai.wave_active or _threatened() or ai._army_value() < RAID_ARMY:
		return
	_raid_t = game.time + RAID_EVERY
	var best: Variant = null
	var bt: Variant = null
	var bd := 45.0
	for t in ai.efs.economy():
		if not t.seen_by.get(f, false):
			continue
		for sq in ai.fs.squads:
			var ms: Array = sq.alive()
			if ms.size() < 1 or ms[0].weapon == null or ms[0].is_air or ms[0].underground or ms.any(func(m: Node) -> bool: return m.role != "army"):
				continue
			var dd: float = sq.centre().distance_to(t.gpos)
			if dd < bd:
				bd = dd
				best = sq
				bt = t
	if best == null:
		return
	_raid = best
	_raid_on = bt
	ai.send_squad(best)
	for m in best.alive():
		m.role = "eco_raid"
	best.order_attack(bt)
	game.event("eco_raid", "%s goes for a %s" % [best.title(), str(bt.d["name"]).to_lower()], f, bt.gpos, true)
