extends RefCounted
## Units use their own abilities in a fight without being told: healing crystal, curse, elixir, and the dives of kamikaze swarms.
## The same decisions for the player's units and the computer opponent's. Costs, cooldowns and limits are those of a click, an order
## always wins, and hold fire stops what hurts, not what heals. Numbers: data/abilities.json, "auto".
## Unit calls tick() twice a second; dive_target() is asked by drones that are free to dive.

const Cover = preload("res://scripts/units/cover.gd")
const Grenade = preload("res://scripts/units/grenade.gd")

static func rules() -> Dictionary:
	return Data.abilities["auto"]

static func tick(u: Node) -> void:
	if u.squad != null and u.squad.grenade != null and u.squad.grenade.carrier == u and u.alive and not u.underground:
		_grenade(u)
	if u.ability_cd.is_empty() or u.underground or not u.alive:
		return
	if u.ability_cd.has("curse"):
		if u.ok(u.pending_curse):             # the player's own choice first
			if u.ability_cd["curse"] <= 0.0 and u.cast_curse(u.pending_curse) == "":
				u.pending_curse = null
				if u.state_name == "move":
					u.order_stop()
		else:
			u.pending_curse = null
			if _my_turn(u, "curse"):
				_curse(u)
	if u.ability_cd.has("elixir") and _my_turn(u, "elixir"):
		_elixir(u)
	if u.ability_cd.has("plant") and u.state_name == "idle" and _my_turn(u, "plant"):
		_plant(u)

## Ready, and the one of a combined squad whose turn it is: they work one after the other.
static func _my_turn(u: Node, ability: String) -> bool:
	if u.ability_cd[ability] > 0.0:
		return false
	if u.squad == null:
		return true
	if u.game.time - float(u.squad.mind.get("cast_" + ability, -99.0)) < float(rules()["squad_gap"][ability]):
		return false
	return u.squad.ready_specialist(ability) == u

static func _note(u: Node, ability: String) -> void:
	u.game.stat("auto_" + ability)
	if u.squad != null:
		u.squad.mind["cast_" + ability] = u.game.time

static func _fighting(u: Node) -> bool:
	return u.game.time - u.last_combat < float(rules()["combat_memory"])

## Supply one entity stands for: one man, not his whole squad.
static func worth(e: Node) -> float:
	var w: Dictionary = rules()["worth"]
	if e.is_building:
		if e.is_hq:
			return float(w["hq"])
		if e.is_post:
			return float(w["post"])
		if e.is_crystal:
			return float(w["crystal"])
		return float(w["economy"] if e.d.get("economy", false) else w["building"])
	if e.get("squad") != null:
		return e.squad.man_cost(e.id)
	return float(e.d.get("man_cost", float(e.d.get("cost", 50)) / float(e.d.get("squad_size", 1))))

# ------------------------------------------------------------------ curse
## The enemy in range on whom it does the most: valuable, not cursed yet, not dying anyway.
static func _curse(u: Node) -> void:
	var c: Dictionary = Data.abilities["curse"]
	var best: Variant = null
	var bs := 0.0
	for t in u.game.targets_for(u.faction):
		if not t.living or t.is_building or t.underground or t.get("curse_t") == null or t.curse_t > 0.0 or t.hp < float(rules()["curse_min_hp"]):
			continue
		var dd: float = u.gpos.distance_to(t.gpos)
		if dd > float(c["range"]) or not u.may_engage(t) or not u.game.visible_to(u.faction, t):
			continue
		var s: float = worth(t) * minf(1.0, t.hp / float(c["damage"])) - dd * 0.2
		if best == null or s > bs:
			bs = s
			best = t
	if best != null and u.cast_curse(best) == "":
		_note(u, "curse")

# ------------------------------------------------------------------ elixir
## When enough living men in reach are in the fight who do not have it yet.
static func _elixir(u: Node) -> void:
	var n := 0
	for m in u.game.fac(u.faction).units:
		if m.living and m.alive and not m.underground and m.elixir_t < 2.0 and _fighting(m) and u.gpos.distance_to(m.gpos) <= float(Data.abilities["elixir"]["radius"]):
			n += 1
	if n >= int(rules()["elixir_men"]) and u.cast_elixir() == "":
		_note(u, "elixir")

# ------------------------------------------------------------------ crystal
## Inside the ground his squad holds, behind the front, where it reaches the most men who are hurt or under fire.
static func _plant(u: Node) -> void:
	var game: Node = u.game
	if u.map != game.map or (u.squad != null and u.squad.alive().any(func(m: Node) -> bool: return m.state_name == "plant")):
		return
	var a := rules()
	var reach := float(Data.buildings[str(Data.abilities["plant"]["crystal"])]["heal_radius"])
	var hold: Vector2 = u.squad.hold_point() if u.squad != null else u.anchor
	var area: float = u.area()
	var needy: Array = []        # [place, how much he needs it]
	var fight := false
	for m in game.fac(u.faction).units:
		if not m.living or not m.alive or m.underground or m.gpos.distance_to(hold) > area + reach:
			continue
		var n := 0.0
		if m.hp < m.max_hp * float(a["crystal_hurt"]):
			n += 1.0
		if game.time - m.shot_t < float(a["combat_memory"]):
			n += float(a["crystal_under_fire"])
		fight = fight or _fighting(m)
		if n > 0.0:
			needy.append([m.gpos, n])
	if not fight or _sum(needy, hold, 1e9) < float(a["crystal_need"]):
		return
	if u.ok(u.crystal) and _sum(needy, u.crystal.gpos, reach) > 0.0:
		return                   # his crystal is still at work, a new one would shatter it
	var taken: Array = []
	for b in game.fac(u.faction).buildings:
		if b.is_crystal and b.alive and b != u.crystal:
			taken.append(b.gpos)
	for m in game.fac(u.faction).units:
		if m != u and m.state_name == "plant":
			taken.append(m.plant_at)
	var foe: Vector2 = Vector2(game.map.hq_cells[Data.other(u.faction)])
	if u.squad != null:
		foe = u.squad.danger(hold)["g"]
	else:
		var seen: Variant = Cover.seen_threat(game, u.faction, hold)
		if seen != null:
			foe = seen
	var front: float = hold.distance_to(foe)
	var spots: Array = []
	var r := int(ceil(area))
	var mid: Vector2i = u.map.cell_of(hold)
	for y in range(-r, r + 1):
		for x in range(-r, r + 1):
			var g := Vector2(mid + Vector2i(x, y))
			var back: float = g.distance_to(foe) - front
			if g.distance_to(hold) > area or back < -0.5 or taken.any(func(o: Vector2) -> bool: return o.distance_to(g) < float(a["crystal_gap"])):
				continue
			var good := _sum(needy, g, reach)
			if good >= float(a["crystal_need"]):
				spots.append([good + minf(back, 2.0) * 0.4 - g.distance_to(u.gpos) * 0.2, g])
	spots.sort_custom(func(p: Array, q: Array) -> bool: return p[0] > q[0])
	for i in mini(8, spots.size()):
		if u.order_plant(spots[i][1]) == "":
			u.auto_plant = true
			_note(u, "plant")
			return

static func _sum(needy: Array, g: Vector2, r: float) -> float:
	var s := 0.0
	for n in needy:
		if n[0].distance_to(g) <= r:
			s += n[1]
	return s

# ------------------------------------------------------------------ grenades
## At two or more men close together, or at one behind cover, when no own man stands in the blast or walks into it.
static func _grenade(u: Node) -> void:
	var p: RefCounted = u.squad.grenade
	var a: Dictionary = rules()["grenade"]
	var game: Node = u.game
	if u.manning != null or p.left <= 0 or p.aim != null or u.squad.hold_fire or game.time - p.last_t < float(a["gap"]) or not _fighting(u):
		return
	if u.state_name != "idle" and u.state_name != "attack" and u.resume_dest == null:
		return                   # on his way by order, or at work
	var reach := float(Grenade.rules()["range"])
	var r := float(Grenade.rules()["radius"])
	var men: Array = []
	for t in game.targets_for(u.faction):
		if t.is_building or t.is_air or t.underground or t.moving or not (Cover.uses(t) or t.d.get("worker", false)):
			continue             # who walks is gone before it bursts
		if u.gpos.distance_to(t.gpos) <= reach + r and game.visible_to(u.faction, t) and u.may_engage(t):
			men.append(t)
	var best: Variant = null
	var bs := 0.0
	for i in men.size():
		for j in range(i, men.size()):
			var g: Vector2 = (men[i].gpos + men[j].gpos) * 0.5
			if men[i].gpos.distance_to(g) > r * 0.7 or u.gpos.distance_to(g) > reach:
				continue
			var hit: Array = men.filter(func(t: Node) -> bool: return t.gpos.distance_to(g) <= r * 0.8)
			var s := 0.0
			for t in hit:
				s += worth(t) * (1.0 - 0.6 * t.gpos.distance_to(g) / r)
			if s <= bs or (hit.size() < int(a["men"]) and Cover.hit_mult(u.map, u.gpos, hit[0]) > float(a["cover"])):
				continue
			if _own_near(u, g, r + float(a["own_gap"])) or Grenade.expected(u.faction, g, game.time) or not Grenade.arc_free(u.map, u.gpos, g):
				continue
			bs = s
			best = g
	if best != null:
		p.throw_at(u, best)
		_note(u, "grenade")

static func _own_near(u: Node, g: Vector2, r: float) -> bool:
	for m in u.game.fac(u.faction).units:
		if not m.alive or m.is_air or m.underground:
			continue
		if m.gpos.distance_to(g) <= r + (m.speed * 1.2 if m.moving else 0.0) or (not m.path.is_empty() and m.dest.distance_to(g) <= r):
			return true
	return false

# ------------------------------------------------------------------ dives
## The best target for one kamikaze drone within `reach` cells of `from`, or null: what the blast is worth there, less the way and the
## own men it would hit. Drones already diving count, so a swarm spreads out and only strong targets get several.
static func dive_target(u: Node, from: Vector2, reach: float, least: float) -> Variant:
	var game: Node = u.game
	var k: Dictionary = u.d["kamikaze"]
	var near: Array = []
	for t in game.targets_for(u.faction):
		if not (t.is_air or t.is_barricade or t.is_tunnel or t.underground) and from.distance_to(t.gpos) <= reach and game.visible_to(u.faction, t) and not u.spares(t):
			near.append(t)
	if near.is_empty():
		return null
	var dives: Array = []
	for m in game.fac(u.faction).units:
		if m != u and m.alive and m.d.has("kamikaze") and m.state_name == "attack" and m.ok(m.target):
			dives.append(m.target.gpos)
	var best: Variant = null
	var bs := least
	for t in near:
		var coming := 0
		for g in dives:
			if g.distance_to(t.gpos) <= float(k["radius"]):
				coming += 1
		if coming >= clampi(ceili(t.hp / float(k["damage"])), 1, int(rules()["dive_most"])):
			continue
		var s: float = _blast(u, t.gpos, float(k["radius"]), float(k["damage"])) - u.gpos.distance_to(t.gpos) * 0.5
		if s > bs:
			bs = s
			best = t
	return best

static func _blast(u: Node, g: Vector2, r: float, damage: float) -> float:
	var s := 0.0
	for e in u.game.entities:
		if not e.alive or e == u or e.is_air or e.underground or e.faction == "" or e.gpos.distance_to(g) > r:
			continue
		var part := clampf(damage / maxf(1.0, e.hp), float(rules()["dive_least_part"]), 1.0)
		if e.faction == u.faction:
			s -= worth(e) * part * 1.5
		elif u.game.visible_to(u.faction, e):
			s += worth(e) * part
	return s
