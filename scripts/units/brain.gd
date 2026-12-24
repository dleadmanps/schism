extends RefCounted
## What a single unit does by itself inside the area it holds: look for a better place (cover, a line of fire, out of
## the open when hurt) or keep its head down for a moment. It never leaves the area round `Unit.anchor`; orders end
## whatever it is doing. Numbers and characters: data/brain.json.
##
## Cheap by design: units look in turn, every `think` seconds; one that is well placed stops there; the full search
## runs at most `searches_per_step` times in a simulation step; threats and cover spots are shared by the squad.

const Cover = preload("res://scripts/units/cover.gd")
const Formation = preload("res://scripts/units/formation.gd")

static var timing := false      # the probe measures the cost
static var usec := 0
static var _stamp := -1.0
static var _searches := 0

static func tick(u: Node, dt: float) -> void:
	u.think_t -= dt
	if u.think_t > 0.0:
		return
	u.think_t = float(Data.brain["think"]) * randf_range(0.8, 1.2)
	if timing:
		var t0 := Time.get_ticks_usec()
		_think(u)
		usec += Time.get_ticks_usec() - t0
	else:
		_think(u)

static func nature(u: Node) -> Dictionary:
	return Data.brain.get(u.id, Data.brain["default"])

static func _think(u: Node) -> void:
	if u.immobile or u.plant_t > 0.0:
		return
	var b: Dictionary = Data.brain
	var now: float = u.game.time
	var under: bool = now - u.shot_t < float(b["fire_memory"])
	var foes := _threats(u, under)
	if foes.is_empty():
		return
	# cover is taken on order only: without it he keeps his place in the formation (DESIGN 18)
	var drill: bool = u.squad != null and not u.squad.in_cover and u.squad.members.size() > 1
	var seeks: bool = Cover.seeks(u) and (u.squad == null or u.squad.in_cover)
	var expo := _exposure_here(u, foes) if seeks else 1.0
	var hurt: float = 1.0 - u.hp / u.max_hp
	if seeks and under and u.duck_t <= 0.0 and u.cd > 0.0 and expo <= float(b["low_cover"]) and randf() < float(nature(u)["duck"]) * (1.0 + hurt):
		u.duck_t = minf(float(b["duck_time"]), u.cd)      # up again when the weapon is ready: it costs no shot
	if drill or u.shifting or now < u.commit_t or (u.squad != null and u.squad.kept_man() == u):
		return
	var armed: bool = u.weapon != null
	var shot: bool = not armed or (u.ok(u._auto_target) and u.has_shot(u._auto_target)) or _can_shoot(u, u.gpos, foes)
	if shot and (not seeks or expo <= float(b["good_cover"])):
		return
	if not seeks and not u.d.get("chase", true):
		return
	# some shoot while others move
	if armed and u.squad != null:
		var moving := 0
		for m in u.squad.members:
			if is_instance_valid(m) and m.shifting:
				moving += 1
		if moving >= maxi(1, ceili(u.squad.members.size() / 3.0)):
			return
	if _stamp != now:
		_stamp = now
		_searches = 0
	if _searches >= int(b["searches_per_step"]):
		u.think_t = 0.05
		return
	_searches += 1
	_search(u, foes, expo, shot, under, hurt, seeks)

static func _search(u: Node, foes: Array, expo: float, shot: bool, under: bool, hurt: float, seeks: bool) -> void:
	var b: Dictionary = Data.brain
	var n := nature(u)
	var map: Node3D = u.map
	var fighting: bool = u.state_name == "attack"
	var hub: Vector2 = u.fight_g if fighting else u.anchor
	var r: float = float(b["fight_radius"]) if fighting else u.area()
	var danger: float = (1.0 if under else 0.5) * float(n["cover"]) * (1.0 + hurt * 0.5)
	var fire := float(b["fire"])
	var step_cost := float(b["step"])
	var foe := Vector2.ZERO
	for e in foes:
		foe += e[0]
	foe /= foes.size()
	var cands: Array = []        # [rough worth, place, extra worth]
	if seeks:
		for s in _spots(u, hub, foe, r, fighting):
			var g: Vector2 = s["g"]
			cands.append([float(s["v"]) * danger - g.distance_to(u.gpos) * step_cost, g, 0.0])
		cands.sort_custom(func(p: Array, q: Array) -> bool: return p[0] > q[0])
		cands.resize(mini(cands.size(), 6))
	var dir := (foe - hub).normalized()
	if not shot and not fighting and u.d.get("chase", true):
		for a in [0.0, randf_range(0.5, 1.1), -randf_range(0.5, 1.1)]:
			cands.append([0.0, hub + dir.rotated(a) * r * randf_range(0.6, 0.9), 0.0])
	if seeks and under and hurt > 0.5:
		cands.append([0.0, hub - dir.rotated(randf_range(-0.7, 0.7)) * r * 0.8, float(b["retreat"]) * hurt])
	var best := (1.0 - expo) * danger + (fire if shot else 0.0) + float(b["margin"]) * float(n["margin"])
	var to: Variant = null
	var tried := 0
	for c in cands:
		var p: Vector2 = c[1]
		var pc: Vector2i = map.cell_of(p)
		if tried >= 4 or p.distance_to(hub) > r or p.distance_to(u.gpos) < 0.3:
			continue
		if not u.is_air and not map.passable(u.move_cls, pc):
			continue
		if Cover.taken(u.game, u.faction, p, [u]) or (not u.is_air and Formation.cross(map, u.gpos, p)):      # nobody climbs his own line in a fight
			continue
		tried += 1
		var s2: bool = u.weapon == null or _can_shoot(u, p, foes)
		if fighting and not s2:
			continue
		var v: float = (1.0 - (_exposure(u, p, foes) if seeks else 1.0)) * danger + (fire if s2 else 0.0) - p.distance_to(u.gpos) * step_cost + c[2]
		if v > best:
			best = v
			to = p
	if to == null or not (u.is_air or Cover.reachable(map, u.move_cls, u.cell, to, int(r * 2.0) + 3)):
		u.commit_t = u.game.time + float(b["look"]) * randf_range(0.8, 1.3)
		return
	u.commit_t = u.game.time + float(b["commit"])
	u.shift_to(to)

## Share of the incoming fire that finds him at `g`: 1 in the open, lower in cover from those who threaten him.
static func _exposure(u: Node, g: Vector2, foes: Array) -> float:
	var sum := 0.0
	var w := 0.0
	for e in foes:
		sum += Cover.mult_at(u.map, e[0], g) * e[2]
		w += e[2]
	return sum / w

## The same for where he stands now, looked up again only when he or the nearest threat has moved, or after a while.
static func _exposure_here(u: Node, foes: Array) -> float:
	var mind: Dictionary = u.mind
	if float(mind.get("et", -1.0)) > u.game.time and mind["eg"].distance_to(u.gpos) < 0.15 and mind["ef"].distance_to(foes[0][0]) < 1.0:
		return mind["e"]
	mind["e"] = _exposure(u, u.gpos, foes)
	mind["et"] = u.game.time + 2.5
	mind["eg"] = u.gpos
	mind["ef"] = foes[0][0]
	return mind["e"]

static func _can_shoot(u: Node, g: Vector2, foes: Array) -> bool:
	var w: Dictionary = u.weapon
	var here: bool = g == u.gpos
	for e in foes:
		var t: Variant = e[1]
		if t == null or not is_instance_valid(t) or not u.can_target(t):
			continue
		if here:
			if u.has_shot(t):
				return true
			continue
		var dist: float = g.distance_to(t.gpos)
		if dist > float(w["range"]) - 0.1 or dist < float(w.get("min_range", 0)):
			continue
		if u.is_air or t.is_air or w.get("indirect", false):
			return true
		var c: Vector2i = u.map.cell_of(g)
		if u.map.los(c, t.cell, maxi(u.map.lvl(c), t.ground_level())):
			return true
	return false

## The enemies he has to reckon with, nearest first: [place, node or null, weight].
static func _threats(u: Node, under: bool) -> Array:
	var game: Node = u.game
	var near: Array = _seen_by_squad(u)
	var out: Array = []
	var most := int(Data.brain["threats"])
	if u.state_name == "attack" and u.ok(u.target):
		out.append([u.target.gpos, u.target, 1.0])
	for e in near:
		if out.size() >= most:
			break
		if is_instance_valid(e) and e.alive and e != u.target and u.may_engage(e):
			out.append([e.gpos, e, 1.0 if e.gpos.distance_to(u.gpos) <= float(e.weapon["range"]) + 1.0 else 0.4])
	if out.is_empty() and under:
		# shot at by someone he cannot see: he knows where it came from
		out.append([u.shot_from if u.shot_from != null else Cover.threat(game, u.faction, u.gpos), null, 1.0])
	return out

static func _seen_by_squad(u: Node) -> Array:
	var game: Node = u.game
	var mind: Dictionary = u.squad.mind if u.squad != null else u.mind
	if float(mind.get("t", -1.0)) > game.time:
		return mind["seen"]
	var near: Array = []
	var reach := float(Cover.rules()["threat_range"])
	var all: Array = game.targets_for(u.faction)
	for i in all.size():
		var e: Node = all[i]
		if e.weapon == null or e.is_barricade:
			continue
		var dd: float = e.gpos.distance_to(u.gpos)
		if dd <= reach and game.visible_to(u.faction, e):
			near.append([dd, i])
	near.sort()
	var seen: Array = []
	for k in mini(near.size(), 10):
		seen.append(all[near[k][1]])
	mind["seen"] = seen
	mind["t"] = game.time + 0.5
	return seen

static func _spots(u: Node, hub: Vector2, foe: Vector2, r: float, own: bool) -> Array:
	var mind: Dictionary = u.mind if (own or u.squad == null) else u.squad.mind
	if float(mind.get("st", -1.0)) > u.game.time and mind["hub"].distance_to(hub) < 0.3 and mind["foe"].distance_to(foe) < 3.0:
		return mind["spots"]
	mind["spots"] = Cover.spots(u.map, hub, foe, r, u.move_cls)
	mind["st"] = u.game.time + 5.0
	mind["hub"] = hub
	mind["foe"] = foe
	return mind["spots"]
