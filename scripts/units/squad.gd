extends RefCounted
## A squad: the thing the player buys, selects and orders. Members are ordinary units with their own
## state machine, path, target and cover spot; the squad only hands out loose destinations, keeps the
## members on a leash around the group centre and handles reinforcement.

const Cover = preload("res://scripts/units/cover.gd")
const Formation = preload("res://scripts/units/formation.gd")
const Grenade = preload("res://scripts/units/grenade.gd")
const March = preload("res://scripts/units/march.gd")

var game: Node
var map: Node3D
var id := 0
var uid := ""                # squad type = id of the unit that was bought
var faction := ""
var d: Dictionary
var members: Array = []
var max_size := 1            # full strength: packs * base_size
var base_size := 1           # head count of one purchased squad of this type
var packs := 1               # purchased squads combined into this one
var joining: Variant = null  # squad this one is walking to in order to combine with it
var merged_to: Variant = null
var _join_t := 0.0
var escort := ""             # unit id of the escorts/crew around a specialist ("" = uniform squad)
var goal: Variant = null     # last ordered destination (Vector2) or null
var gun: Variant = null      # manual gun one of its men serves (scripts/core/guns.gd)
var focus: Variant = null    # enemy squad (or single entity) the squad was told to attack
var focus_g := Vector2.ZERO  # where the target was when the attack was ordered: the chase leash is tied here
var origin := Vector2.ZERO   # where the squad stood then: it returns here when the target gets away
var _lost_t := 0.0
var hold_fire := false       # false: shoots at enemies in range from its ground; true: only when ordered or attacked. For swarms
							 # false means that they dive by themselves
var mind := {}               # shared looks: visible threats, cover spots (brain.gd)
var foes := {}               # squad id (or -eid - 1) of an attacker -> match time until which it is fair game
var grenade: RefCounted = null # grenade.gd: what is left and who carries it; null for squads without
var in_cover := false        # ordered onto a structure (or dug in): the men take cover places; else they stand in formation (march.gd)
var kept := {}               # a place in that cover for one man: {g, look, man} (order_cover)
var look := Vector2.ZERO     # where the formation faces
var march_id := 0
var _serial := 0             # counts the orders; whoever waits for something of an old one stops (grenade.gd)
var relane_t := 0.0
var struck_by: Variant = null    # who shot at the squad last, and when
var struck_t := -99.0
var answering := false       # it advances against an enemy who outranges it
var _from: Variant = null    # where the first such advance since the last order began
var _march_t := randf() * 0.25
var _answer_t := randf() * 0.5
var _reinf_t := 0.0

func setup(g: Node, sid: int, squad_uid: String, f: String) -> void:
	game = g
	map = g.map
	id = sid
	uid = squad_uid
	faction = f
	d = Data.units[squad_uid]
	base_size = int(d.get("squad_size", 1))
	max_size = base_size
	escort = str(d.get("escort", ""))
	if Grenade.carried_by(uid):
		grenade = Grenade.new().setup(self)

func set_hold_fire(on: bool) -> void:
	hold_fire = on

## True while the squad is shooting back at someone.
func provoked() -> bool:
	for k in foes:
		if foes[k] > game.time:
			return true
	return false

func rules() -> Dictionary:
	return Data.rules["squad"]

func title() -> String:
	return str(d.get("squad_name", d["name"]))

## Unit id of the member in a given slot: slot 0 is the specialist when the squad has escorts.
func member_id(slot: int) -> String:
	return uid if (slot == 0 or escort == "") else escort

func composition() -> Dictionary:
	if escort == "" or base_size <= 1:
		return {uid: max_size}
	return {uid: packs, escort: max_size - packs}

## Supply cost of one replacement of the given type.
func man_cost(mid: String) -> float:
	if escort == "" or base_size <= 1:
		return float(d.get("man_cost", float(d["cost"]) / base_size))
	var ec := float(Data.units[escort].get("man_cost", Data.units[escort]["cost"]))
	return ec if mid == escort and mid != uid else maxf(10.0, float(d["cost"]) - ec * (base_size - 1))

func add(u: Node) -> void:
	members.append(u)
	u.squad = self

func remove(u: Node) -> void:
	members.erase(u)

func alive() -> Array:
	var out: Array = []
	for u in members:
		if is_instance_valid(u) and u.alive:
			out.append(u)
	return out

func size() -> int:
	return alive().size()

func centre() -> Vector2:
	var c := Vector2.ZERO
	var n := 0
	var any := Vector2.ZERO
	for u in alive():
		any = u.gpos
		if not u.underground:
			c += u.gpos
			n += 1
	return c / n if n > 0 else any

## Radius (cells) of the ground this squad holds round `hold_point()`: the circle drawn, and all its men may use. One fixed number per squad
## type (`area` in units.json), whatever happens to the men. A combined squad gets a wider one only when that many bodies cannot stand in it.
func area() -> float:
	return maxf(float(d.get("area", Data.brain["area"])), _room(max_size))

## Radius of the loose formation inside the circle for n men who find no cover.
func spread(n: int) -> float:
	return maxf(0.6 * float(d.get("area", Data.brain["area"])), _room(n)) if n > 1 else _body()

func _room(n: int) -> float:
	return _body() * sqrt(n / float(rules()["packing"]))

func _body() -> float:
	return float(d.get("radius", Data.rules["separation"]["radius"].get(str(d.get("kind", "")), 0.2)))

## The point the squad holds: that of its last order; of its specialist when it has escorts.
func hold_point() -> Vector2:
	var lead: Variant = specialist() if escort != "" else null
	if lead != null and not lead.underground:
		return lead.anchor
	for u in alive():
		if not u.underground:
			return u.anchor
	for u in alive():
		return u.anchor
	return centre()

## Everybody left is in the underground.
func below() -> bool:
	var ms := alive()
	return not ms.is_empty() and ms.all(func(u: Node) -> bool: return u.underground)

## The member that uses an ability ("plant", "curse", "elixir", "mortar"): the specialist if it lives.
func specialist() -> Variant:
	for u in alive():
		if u.id == uid:
			return u
	return null

## The member to use `ability` next: a ready one, else the one that will be ready first, else null.
func ready_specialist(ability: String) -> Variant:
	var best: Variant = null
	var bt := 1e9
	for u in alive():
		if not u.ability_cd.has(ability) or u.underground:
			continue
		var t: float = maxf(0.0, u.ability_cd[ability])
		if u.state_name == "plant" or u.pending_curse != null:
			t += 1000.0      # already busy with an order
		if t < bt:
			bt = t
			best = u
	return best

func order_plant(g: Vector2) -> String:
	var u: Variant = ready_specialist("plant")
	if u == null:
		return "Select a Crystal Shaman first"
	joining = null
	return u.order_plant(g)

func order_curse(t: Node) -> String:
	var u: Variant = ready_specialist("curse")
	if u == null:
		return "Select a Hexer first"
	if not t.living:
		return "The curse finds nothing living in the machine"
	joining = null
	u.order_curse(t)
	return ""

func cast_elixir() -> String:
	var u: Variant = ready_specialist("elixir")
	return u.cast_elixir() if u != null else "Select a Hexer first"

# ------------------------------------------------------------------ combining
## Walks to another squad of the same type and becomes part of it on arrival. Nothing is lost or gained:
## every man keeps his own hp, fuel and cooldowns. Returns "" or the reason it cannot.
func merge_into(target: RefCounted) -> String:
	if target == null or target == self:
		return "Pick another squad to join"
	if target.faction != faction or target.uid != uid:
		return "Only squads of the same type can combine"
	if size() == 0 or target.size() == 0:
		return "There is no one left to combine"
	if _movers([]).is_empty():
		return "The squad cannot move now"
	# two squads told to join each other, or a ring of them: the last order wins
	var q: Variant = target
	while q != null:
		if q.joining == self:
			q.joining = null
		q = q.joining
	order_move(target.centre(), false, [], target.below())
	joining = target
	_join_t = 1.0
	return ""

func _tick_join(dt: float) -> void:
	while joining.merged_to != null:
		joining = joining.merged_to
	if joining == self or joining.size() == 0:
		joining = null
		return
	for u in alive():
		if ["plant", "dig", "tunnel_dig", "convert"].has(u.state_name):
			joining = null      # a member was given other work
			return
	var c: Vector2 = joining.centre()
	# one circle reaches the middle of the other: whatever cover the men are in, they need not come closer
	var near := minf(centre().distance_to(c), centre().distance_to(joining.hold_point()))
	if below() == joining.below() and near <= maxf(maxf(area(), joining.area()), spread(size()) + joining.spread(joining.size())) + 0.5:
		_join(joining)
		return
	_join_t -= dt
	if _join_t <= 0.0:
		_join_t = 1.0
		var idle := alive().filter(func(u: Node) -> bool: return u.state_name == "idle").size()
		if goal == null or goal.distance_to(c) > 1.5 or idle == size():
			var t: RefCounted = joining
			order_move(c, false, [], t.below())
			joining = t

func _join(t: RefCounted) -> void:
	var men := alive()
	var settled: bool = t.focus == null
	var place: Vector2 = t.hold_point()
	for u in t.alive():
		if u.state_name != "idle":
			settled = false
	members.clear()
	for u in men:
		t.add(u)
	t.packs += packs
	t.max_size += max_size
	if grenade != null:
		t.grenade.take(grenade)
	joining = null
	merged_to = t
	focus = null
	game.fac(faction).squads.erase(self)
	game.event("squad_merged", "%s combined: %d men" % [title(), t.size()], faction, t.centre(), true)
	if settled:
		if t.in_cover and not t.below():
			t.order_cover(place, t.kept)
		else:
			t.order_move(place, false, [], t.below())            # everyone takes a place in the shared formation
	elif t.goal != null:
		t.order_move(t.goal, false, men, t.below())

# ------------------------------------------------------------------ orders
## Each member's place around `g`: {g, look, low}. In formation (march.gd), or in cover when the squad was ordered there.
func spots(g: Vector2, ms: Array) -> Array:
	if in_cover:
		return _cover_spots(g, ms)
	if look == Vector2.ZERO:
		look = (Vector2(map.hq_cells[Data.other(faction)]) - g).normalized()
	if ms.size() == 1 and size() > 1:
		return [_free_place(g, ms[0])]
	var offs := March.share(self, ms, look)
	var out: Array = []
	var taken: Array = []
	for i in ms.size():
		var p := March.stand(map, ms[i].move_cls, g, look, offs[i], taken, _body())
		taken.append(p)
		ms[i].lane_off = offs[i]
		out.append({"g": p, "look": p + look * 8.0, "low": false})
	return out

## One man comes to the others: the first place of the formation nobody has.
func _free_place(g: Vector2, u: Node) -> Dictionary:
	var others: Array = alive().filter(func(m: Node) -> bool: return m != u).map(func(m: Node) -> Vector2: return m.gpos if m.path.is_empty() else m.dest)
	var offs := March.block(size(), March.gap(self, size()))
	if escort != "" and u.id == uid:
		offs.reverse()
	for o in offs:
		var p := March.stand(map, u.move_cls, g, look, o, others, _body())
		if others.all(func(q: Vector2) -> bool: return q.distance_to(p) > 0.45):
			return {"g": p, "look": p + look * 8.0, "low": false}
	return {"g": March.stand(map, u.move_cls, g, look, offs[-1], others, _body()), "look": g + look * 8.0, "low": false}

## In cover: soldiers on foot take the places of formation.gd, the rest and whoever finds none stand loosely in the circle.
func _cover_spots(g: Vector2, ms: Array) -> Array:
	var out: Array = []
	var n := ms.size()
	var r_area := spread(maxi(n, size()))
	var rot := randf() * TAU
	var seekers: Array = []
	var body := _body()
	# even spacing of n places in the circle; the jitter must not make bodies overlap
	var jit := clampf((r_area * sqrt(PI / n) * 0.85 - body * 2.0) * 0.5, 0.0, 0.15)
	var extra := n                # places just outside the circle, for those whose own place is unwalkable
	for i in n:
		var u: Node = ms[i]
		var s := _place(g, i, n, r_area, rot) + Vector2(randf_range(-jit, jit), randf_range(-jit, jit))
		if not u.is_air:
			while not map.passable(u.move_cls, map.cell_of(s)) and extra < n * 5 + 40:
				s = _place(g, extra, n, r_area, rot)
				extra += 1
				if s.distance_to(g) > area():
					break
			if not map.passable(u.move_cls, map.cell_of(s)):
				var np: Vector2i = map.nearest_passable(u.move_cls, map.cell_of(g), 6)
				s = Vector2(np) if np.x >= 0 else g
			if Cover.seeks(u):
				seekers.append(i)
		out.append({"g": s, "look": null, "low": false})
	if seekers.is_empty():
		return out
	# everyone has a loose place now, shared out so that the ways are short; from there each takes the cover closest to him
	var men: Array = seekers.map(func(i: int) -> Node: return ms[i])
	var loose: Array = seekers.map(func(i: int) -> Dictionary: return out[i])
	var who := Formation.share(men.map(func(u: Node) -> Vector2: return u.gpos), loose.map(func(p: Dictionary) -> Vector2: return p["g"]))
	var foe := danger(g)
	if ms.size() >= size():
		_note_places(g, foe)
	# the same points as in the preview (cover_places), so that they go where it showed them
	var pts := _cover_from(g, men.size())
	var mine := Formation.share(men.map(func(u: Node) -> Vector2: return u.gpos), pts)
	var got := Formation.places(game, faction, g, area(), mine.map(func(k: int) -> Vector2: return pts[k]), foe, ms)
	var ref := Formation.side(map, g, area(), foe)
	var taken: Array = got.filter(func(p: Variant) -> bool: return p != null).map(func(p: Dictionary) -> Vector2: return p["g"])
	for k in men.size():
		var p: Variant = got[k]
		if p == null:
			p = loose[who[k]]
			# a comrade's cover is right there, or it lies beyond the barricade: another free place
			if not _clear(p["g"], taken, body * 2.0) or Formation.cross(map, ref, p["g"]):
				for q in loose:
					if _clear(q["g"], taken, body * 2.0) and not Formation.cross(map, ref, q["g"]):
						p = q
						break
			for i in 12:
				if not Formation.cross(map, ref, p["g"]):
					break
				var by := ref + Vector2.from_angle(randf() * TAU) * randf_range(0.3, 1.5)
				if map.passable("foot", map.cell_of(by)) and by.distance_to(g) <= area():
					p = {"g": by, "look": null, "low": false}
			taken.append(p["g"])
		out[seekers[k]] = p
	return out

## Where trouble is expected at `g`: enemies in sight, else where they were last seen or shot from, else the enemy's HQ.
func danger(g: Vector2) -> Dictionary:
	var seen: Variant = Cover.seen_threat(game, faction, g)
	if seen != null:
		mind["danger"] = seen
		mind["danger_t"] = game.time
	elif float(mind.get("danger_t", -1e9)) < game.time - float(Cover.rules()["danger_memory"]) or mind["danger"].distance_to(g) > float(Cover.rules()["threat_range"]) * 1.5:
		return {"g": Vector2(map.hq_cells[Data.other(faction)]), "known": false}
	return {"g": mind["danger"], "known": true}

var _places_t := 1.0 + randf()
var _sig := 0                # what the places were made for: cover around, head count, direction of the danger
var _sig_n := 0
var _sig_dir := Vector2.ZERO

func _note_places(g: Vector2, foe: Dictionary) -> void:
	_sig = Formation.signature(map, g, area())
	_sig_n = size()
	_sig_dir = (foe["g"] - g).normalized()

## Men who got their own points (after digging, or orders to single men) hold one common point again when they stand close enough.
func _one_point() -> void:
	var up := alive().filter(func(u: Node) -> bool: return not u.underground)
	var c := Vector2.ZERO
	for u in up:
		c += u.anchor / up.size()
	if escort != "" and specialist() != null:
		c = hold_point()
	if up.all(func(u: Node) -> bool: return u.anchor.distance_to(up[0].anchor) < 0.01) or up.any(func(u: Node) -> bool: return u.anchor.distance_to(c) > area() + 0.5):
		return
	for u in up:
		u.anchor = c

## In quiet times: when holes, barricades or walls near the squad appear or go, men join or die, or the danger comes from
## elsewhere, the squad takes its places anew. A man who has the right place already stays where he is.
func _tick_places(dt: float) -> void:
	_places_t -= dt
	if _places_t > 0.0:
		return
	_places_t = 1.0
	if focus != null or joining != null:
		return
	if not in_cover:
		_tick_form()
		return
	_tick_kept()
	var men: Array = []
	var walking := 0
	for u in alive():
		if u.state_name == "tunnel":
			return               # half of them on another level or on the way there
		if game.time - u.last_combat < 4.0:
			_sig_n = -1               # a fight mixes them up: look again afterwards
			return
		if u.state_name == "move" or u.shifting:
			walking += 1
		elif u.state_name == "idle" and not u.underground and not u.immobile and Cover.seeks(u) and u.role != "digger" and u != kept_man():
			men.append(u)
	if men.is_empty() or walking > men.size():
		return
	if walking == 0:
		_one_point()
	for u in men:                     # someone was pushed off his place or stopped short of it
		if u.post != null and u.gpos.distance_to(u.post) > 0.25 and u.commit_t < game.time:
			var place := {"g": u.post, "look": u.post_look, "low": u.post_low, "lean": u.post_lean}
			u.shift_to(u.post)
			u.take_post(place)
			u.commit_t = game.time + 6.0
	men = men.filter(func(u: Node) -> bool: return not u.shifting)
	if men.is_empty():
		return
	var g := hold_point()
	var foe := danger(g)
	if _sig_n == size() and _sig_dir.dot((foe["g"] - g).normalized()) > 0.6 and _sig == Formation.signature(map, g, area()):
		return
	_note_places(g, foe)
	var here: Array = men.map(func(u: Node) -> Vector2: return u.gpos)
	var got := Formation.places(game, faction, g, area(), here, foe, men)
	for i in men.size():
		var u: Node = men[i]
		var p: Variant = got[i]
		if p == null:                 # no cover left for him: he stays, or comes back into the circle
			if u.gpos.distance_to(g) <= area():
				p = {"g": u.gpos, "look": null, "low": false}
			else:
				p = {"g": g + (u.gpos - g).normalized().rotated(randf_range(-0.5, 0.5)) * area() * randf_range(0.3, 0.8), "look": null, "low": false}
				if not map.passable(u.move_cls, map.cell_of(p["g"])):
					p["g"] = g
		if u.gpos.distance_to(p["g"]) > 0.2:
			u.shift_to(p["g"])
			u.commit_t = game.time + 3.0
		u.take_post(p)
		if not u.shifting:
			u._face_out()
	if walking > 0:
		_sig_n = -1                   # the others may find better places when they are here

## In quiet times the formation closes up: after losses, when men join, come out of a fight or were pushed away.
func _tick_form() -> void:
	var men := alive()
	if men.size() < 2:
		return
	var off := size() != _form_n
	for u in men:
		if u.state_name != "idle" or u.underground or u.immobile or u.shifting or u.role == "digger" or game.time - u.last_combat < 4.0:
			return
		off = off or u.post == null or u.gpos.distance_to(u.post) > 0.35
	if not off or game.time < _form_t:
		return
	_form_n = size()
	_form_t = game.time + 4.0          # a man who cannot get there is not sent again and again
	var g := hold_point()
	var sp := spots(g, men)
	for i in men.size():
		var u: Node = men[i]
		u.anchor = g
		if u.gpos.distance_to(sp[i]["g"]) > 0.2:
			u.shift_to(sp[i]["g"])
		u.take_post(sp[i])
		if not u.shifting:
			u._face_out()

var _form_n := -1
var _form_t := 0.0

func _clear(p: Vector2, others: Array, gap: float) -> bool:
	for o in others:
		if o.distance_to(p) < gap:
			return false
	return true

## Place i of a sunflower pattern that puts n places in radius r; i >= n continues it outwards.
func _place(g: Vector2, i: int, n: int, r: float, rot: float) -> Vector2:
	var a := rot + i * 2.39996
	return g + Vector2(cos(a), sin(a)) * (r * sqrt((i + 0.5) / float(n)) if n > 1 else 0.0)

func _movers(only: Array) -> Array:
	var out: Array = []
	for u in (alive() if only.is_empty() else only):
		if is_instance_valid(u) and u.alive and u.can_take_orders():
			out.append(u)
	return out

## Move: the squad walks in formation and stands so at `g`, facing the way it came. `only`: just these men, the order of the squad stays.
## `down`: g lies in the underground.
func order_move(g: Vector2, attack_move: bool = false, only: Array = [], down: bool = false) -> void:
	var ms := _movers(only)
	if ms.is_empty():
		return
	if only.is_empty():
		_new_order(g)
		_from = null
	_walk(g, attack_move, ms, down)

func _new_order(g: Variant) -> void:
	game.guns.drop(self)
	_serial += 1
	goal = g
	focus = null
	joining = null
	in_cover = false
	kept = {}
	answering = false

func _walk(g: Vector2, attack_move: bool, ms: Array, down: bool) -> void:
	if down or ms.any(func(u: Node) -> bool: return u.underground):
		var sp0: Array = game.tunnels.spots(g, ms, _body()) if down else spots(g, ms)
		for i in ms.size():
			ms[i].order_move(sp0[i]["g"], attack_move, g, down)
			ms[i].take_post(sp0[i])
		return
	var way: Array = March.way(self, ms, g) if ms.size() > 1 else []
	if ms.size() > 1 or size() == 1:
		var c := centre()
		var was := look if look != Vector2.ZERO or c.distance_to(g) < 0.5 else (g - c).normalized()
		look = March.heading(way, true, was) if not way.is_empty() else ((g - c).normalized() if c.distance_to(g) > 1.5 else was)
	var sp := spots(g, ms)
	if in_cover and ms.size() > 1:
		var offs := March.share(self, ms, March.heading(way, false, look))
		for i in ms.size():
			ms[i].lane_off = offs[i]
	march_id += 1
	relane_t = game.time + 2.5
	for i in ms.size():
		var u: Node = ms[i]
		var man: bool = not kept.is_empty() and kept.get("man") == u
		var place: Dictionary = {"g": kept["g"], "look": kept["look"], "low": false} if man else sp[i]
		u.order_move(place["g"], attack_move, g)
		u.take_post(place)
		if ms.size() > 1:
			u.march = march_id
			if not way.is_empty():
				March.lane(u, way, u.lane_off, place["g"])

# ------------------------------------------------------------------ cover on order
## True when `g` lies on something a squad can be sent onto (foxhole, trench, barricade, heavy wall, ruin, a connected field wall of stones or
## logs), or in the cell right behind it as seen from the danger. Loose rocks, logs, debris and trees are none (user, 2026-12-24).
func cover_at(g: Vector2) -> bool:
	if not map.in_bounds(map.cell_of(g)):
		return false
	if structure_at(g):
		return true
	var to := (Cover.threat(game, faction, g) - g).normalized()
	var n := Vector2(map.cell_of(g)) + (Vector2(signf(to.x), 0) if absf(to.x) > absf(to.y) else Vector2(0, signf(to.y)))
	return map.blocked.has(map.cell_of(n))

func structure_at(g: Vector2) -> bool:
	var c: Vector2i = map.cell_of(g)
	if not map.in_bounds(c):
		return false
	var f: int = map.feature[map.idx(c)]
	if f == map.F_TRENCH or f == map.F_FOXHOLE or map.blocked.has(c):
		return true
	return map.cover_near(g, 0.02).any(func(ob: Dictionary) -> bool: return is_structure(ob))

## A ruin, or a stone or log that is one of at least three close together.
func is_structure(ob: Dictionary) -> bool:
	if ob["kind"] == "ruin":
		return true
	if ob["kind"] != "rock":
		return false
	return map.cover_near(ob["pos"], 0.75).filter(func(o: Dictionary) -> bool: return o["kind"] == "rock" and o["pos"].distance_to(ob["pos"]) <= 0.75).size() >= 3

## The places the men would take at the structure at `g`, for the preview; empty when there is none. Changes nothing.
func cover_plan(g: Vector2) -> Array:
	if not cover_at(g):
		return []
	var known := mind.duplicate()        # looking must not leave a trace in what the squad remembers
	var out := cover_places(g)
	mind.clear()
	mind.merge(known)
	return out

## Where n men would stand at `g` in formation: from there each takes the cover nearest to him.
func _cover_from(g: Vector2, n: int) -> Array:
	var to := (g - centre()).normalized()
	return March.block(n, March.gap(self, n)).map(func(o: Vector2) -> Vector2: return March.at(g, to, o))

func cover_places(g: Vector2) -> Array:
	var men: Array = alive().filter(func(u: Node) -> bool: return Cover.seeks(u) and not u.underground)
	if men.is_empty():
		return []
	return Formation.places(game, faction, g, area(), _cover_from(g, men.size()), danger(g), men).filter(func(p: Variant) -> bool: return p != null)

## Onto a structure: every man takes the cover nearest to him in the circle around `g` and the squad stays there, until the next move or
## attack order. `keep` = {g, look}: one man goes to that place (a gun), the others leave it free; see kept_man().
func order_cover(g: Vector2, keep: Dictionary = {}) -> bool:
	var ms := _movers([])
	if ms.is_empty() or below() or not ms.any(func(u: Node) -> bool: return Cover.seeks(u)):
		return false
	_new_order(g)
	_from = null
	in_cover = true
	if not keep.is_empty():
		kept = {"g": keep["g"], "look": keep["look"], "man": null}
		_pick_kept(ms)
	_walk(g, false, ms, false)
	return true

## The man at the kept place or on his way there, or null.
func kept_man() -> Variant:
	var u: Variant = kept.get("man")
	return u if u != null and is_instance_valid(u) and u.alive and u.squad == self else null

func _pick_kept(ms: Array) -> void:
	kept["man"] = null
	for u in ms:
		if Cover.seeks(u) and (escort == "" or u.id != uid) and (kept["man"] == null or u.gpos.distance_to(kept["g"]) < kept["man"].gpos.distance_to(kept["g"])):
			kept["man"] = u

## The next man goes to the kept place when the one there has fallen; pushed away, he returns to it.
func _tick_kept() -> void:
	if kept.is_empty():
		return
	if kept_man() == null:
		_pick_kept(_movers([]))
	var u: Variant = kept_man()
	if u != null and u.state_name == "idle" and not u.shifting and u.gpos.distance_to(kept["g"]) > 0.25:
		u.shift_to(kept["g"])
		u.take_post({"g": kept["g"], "look": kept["look"], "low": false})

## The structure within `r` cells of `g` where the most men of this squad find cover, or null when it is not even half of them (AI: it
## may choose only what a player could click).
func cover_near(g: Vector2, r: float) -> Variant:
	var at: Array = []
	var c0: Vector2i = map.cell_of(g)
	var n := ceili(r)
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var c := c0 + Vector2i(dx, dy)
			if map.in_bounds(c) and Vector2(c).distance_to(g) <= r and (map.blocked.has(c) or map.feature[map.idx(c)] == map.F_TRENCH or map.feature[map.idx(c)] == map.F_FOXHOLE):
				at.append(Vector2(c))
	for ob in map.cover_near(g, r):
		if ob["pos"].distance_to(g) <= r and is_structure(ob):
			at.append(ob["pos"])
	at.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_squared_to(g) < b.distance_squared_to(g))
	var tried: Array = []
	for p: Vector2 in at:
		if tried.size() < 5 and tried.all(func(q: Vector2) -> bool: return q.distance_to(p) > 1.0):
			tried.append(p)
	var best: Variant = null
	var bs := 0.0
	var need := maxi(1, ceili(alive().filter(func(u: Node) -> bool: return Cover.seeks(u)).size() * 0.5))
	for p: Vector2 in tried:
		var found := cover_places(p).size()
		if found >= need and found - p.distance_to(g) * 0.2 > bs:
			bs = found - p.distance_to(g) * 0.2
			best = p
	return best

# ------------------------------------------------------------------ answering longer range
## Shot at by an enemy none of them can reach, the squad advances together until it can, and stays there. Not in cover, not told to hold
## fire, not while it carries out an order, and never against buildings (DESIGN 19).
func _tick_answer(dt: float) -> void:
	_answer_t -= dt
	if _answer_t > 0.0:
		return
	_answer_t = 0.4
	var a := rules()["answer"] as Dictionary
	var foe: Variant = struck_by if struck_by != null and is_instance_valid(struck_by) and struck_by.alive else null
	if answering:
		var walking: bool = alive().any(func(u: Node) -> bool: return u.state_name == "move")
		if foe != null and game.visible_to(faction, foe):
			_lost_t = 0.0
		else:
			_lost_t += 0.4
		if foe == null or _lost_t >= float(rules()["lost_time"]) or not walking or _reaches(foe) or centre().distance_to(_from) >= float(a["farthest"]):
			_halt()
		return
	if foe == null or in_cover or hold_fire or focus != null or joining != null or game.time - struck_t > float(a["recent"]):
		return
	if foe.is_building or foe.underground or d.has("kamikaze") or d.get("worker", false) or not d.has("weapon") or not d.get("chase", true):
		return
	var men := alive()
	if men.any(func(u: Node) -> bool: return u.state_name != "idle" or u.underground or u.immobile or u.role == "digger"):
		return
	if not game.visible_to(faction, foe) or men[0].spares(foe) or not men.any(func(u: Node) -> bool: return u.weapon != null and u.can_target(foe)):
		return
	if men.any(func(u: Node) -> bool: return u.ok(u._auto_target) and u.has_shot(u._auto_target)) or _reaches(foe):
		return
	var c := centre()
	if _from == null:
		_from = c
	var room: float = float(a["farthest"]) - c.distance_to(_from)
	var need: float = c.distance_to(foe.gpos) - men[0].effective_range(foe) + 1.2
	if room < 1.0:
		return
	var to: Vector2 = c + (foe.gpos - c).normalized() * clampf(need, 1.5, room)
	if not men[0].is_air:
		var cell: Vector2i = map.nearest_passable(men[0].move_cls, map.cell_of(to), 3)
		if cell.x < 0 or map.find_path(men[0].move_cls, men[0].cell, cell).size() > int(room * 1.5) + 2:
			return                   # over the river or round a mountain is no way to answer
		to = to if map.passable(men[0].move_cls, map.cell_of(to)) else Vector2(cell)
	answering = true
	_lost_t = 0.0
	game.stat("answer_" + faction)
	_walk(to, false, men, false)

## Half of the squad has its shot.
func _reaches(foe: Node) -> bool:
	var armed: Array = alive().filter(func(u: Node) -> bool: return u.weapon != null)
	return armed.filter(func(u: Node) -> bool: return u.has_shot(foe)).size() * 2 >= armed.size()

## Stands where it is now, in formation.
func _halt() -> void:
	answering = false
	var ms := _movers([])
	if ms.is_empty() or ms.all(func(u: Node) -> bool: return u.state_name == "idle"):
		return
	var facing := look
	var c := centre()
	if not ms[0].is_air:
		var cell: Vector2i = map.nearest_passable(ms[0].move_cls, map.cell_of(c), 3)
		c = c if cell.x < 0 or map.passable(ms[0].move_cls, map.cell_of(c)) else Vector2(cell)
	_walk(c, false, ms, false)
	look = facing

## A manual gun: "" when this squad may man it, else the reason; and the order. One man takes it, the others stay round it.
func why_no_gun(e: Node) -> String:
	return game.guns.why_no(e, self)

func order_gun(e: Node) -> String:
	return game.guns.order(e, self)

## Attack: a loose focus. Members that can hurt the target go for it; the rest keep their own targets.
## They pursue it up to `order_chase` cells from where it was when the order came. If it gets farther, or
## stays out of sight for `lost_time` seconds, the squad breaks off and returns to where it started. When
## the target dies the squad holds the ground it took.
func order_attack(t: Node) -> void:
	if _attacks().is_empty():
		return
	if t.underground != below():
		order_move(t.gpos, true, [], t.underground)
		return
	if gun != null and game.guns.aim_at(self, t):
		return                # the gun reaches it: they stay
	_new_order(null)
	_from = null
	origin = centre()
	focus_g = t.gpos
	_lost_t = 0.0
	focus = t.squad if t.get("squad") != null else t
	for u in _movers([]):
		if u.weapon != null or u.d.has("kamikaze"):
			u.order_attack(t)

## The nearest living, visible part of the focus target for one member, or null when it is gone.
func _focus_for(u: Node) -> Variant:
	if focus == null:
		return null
	var cands: Array = focus.alive() if focus is RefCounted else ([focus] if is_instance_valid(focus) and focus.alive else [])
	var best: Variant = null
	var bd := 1e9
	for t in cands:
		if t.underground != u.underground or not _in_chase(t):
			continue
		if not game.visible_to(faction, t, u.underground) and not (t.is_building and t.seen_by.get(faction, false)):
			continue
		var dd: float = u.gpos.distance_to(t.gpos)
		if dd < bd:
			bd = dd
			best = t
	return best

func _in_chase(t: Node) -> bool:
	return t.is_building or t.gpos.distance_to(focus_g) <= float(rules()["order_chase"])

func _attacks() -> Array:
	return alive().filter(func(u: Node) -> bool: return u.weapon != null or u.d.has("kamikaze"))

## Keeps an ordered attack going, or ends it.
func _tick_focus(dt: float) -> void:
	if _focus_dead():
		focus = null
		# it holds the ground it took: one fixed point for all
		var c := centre()
		for u in alive():
			u.anchor = c if not u.underground else u.gpos
		return
	var got := false
	for u in _attacks():
		var t: Variant = _focus_for(u)
		if t == null:
			continue
		got = true
		var strayed: bool = u.state_name == "attack" and u.ok(u.target) and not _in_chase(u.target) and not u.d.has("kamikaze")
		if u.state_name == "idle" or strayed:
			u.order_attack(t)
	if got:
		_lost_t = 0.0
		return
	_lost_t += dt
	var fled := false
	for t2 in (focus.alive() if focus is RefCounted else [focus]):
		if game.visible_to(faction, t2, below()) and not _in_chase(t2):
			fled = true
	if fled or _lost_t >= float(rules()["lost_time"]):
		break_off()

func break_off() -> void:
	game.event("break_off", "%s breaks off: the target got away" % title(), faction, centre(), true)
	order_move(origin, false, [], below())

func _focus_dead() -> bool:
	if focus is RefCounted:
		return focus.size() == 0
	return not is_instance_valid(focus) or not focus.alive

func order_stop() -> void:
	var stay: bool = in_cover and alive().all(func(u: Node) -> bool: return u.state_name == "idle")
	var place := kept
	_new_order(null)
	_from = null
	if stay:                         # already in its cover: it stays there
		in_cover = true
		kept = place
	var c := centre()
	for u in alive():
		u.order_stop()
		if u.state_name == "idle" and not u.underground and not stay:
			u.anchor = c

# ------------------------------------------------------------------ upkeep
## Idle members outside the ground they hold walk back to it. That ground is a fixed point from the last order, so
## losses never pull anyone along; escorts and crews go with their specialist instead.
func tick(dt: float) -> void:
	_reinf_t -= dt
	if not foes.is_empty() and not provoked():
		foes.clear()
	if grenade != null:
		grenade.tick()
	if joining != null:
		_tick_join(dt)
	var ms := alive()
	# an attack order stands until the target squad is dead or another order comes in
	if focus != null:
		_tick_focus(dt)
	_march_t -= dt
	if _march_t <= 0.0:
		_march_t = 0.25
		March.pace(self)
	_tick_answer(dt)
	_tick_places(dt)
	if ms.size() < 2:
		return
	var lead: Variant = specialist() if escort != "" else null
	var leash := area() + 0.2
	for u in ms:
		if u == lead or u.underground or u.shifting or u.state_name != "idle" or u.sep_fixed() or u.role == "digger":
			continue
		var c: Vector2 = lead.gpos if lead != null and not lead.underground else u.anchor
		var dd: float = u.gpos.distance_to(c)
		if dd > leash and dd < leash * 4.0:
			order_move(c, false, [u])

func missing() -> Array:
	var need := composition()
	for u in alive():
		need[u.id] = int(need.get(u.id, 0)) - 1
	var out: Array = []
	for k in ([uid, escort] if escort != "" and escort != uid else [uid]):      # specialists first
		for i in int(need.get(k, 0)):
			out.append(k)
	return out

## The HQ or post the squad can draw replacements from, or null.
func reinforce_point() -> Variant:
	var fs: RefCounted = game.fac(faction)
	var c := centre()
	var best: Variant = null
	var bd := float(rules()["reinforce_range"])
	for b in fs.buildings:
		if b.alive and (b.is_hq or b.is_post) and b.working() and b.gpos.distance_to(c) <= bd:
			bd = b.gpos.distance_to(c)
			best = b
	return best

## Replaces one lost member for its per-man cost. Returns "" or the reason it cannot.
func reinforce() -> String:
	var miss := missing()
	if miss.is_empty() or size() == 0:
		return "Squad is at full strength"
	if _reinf_t > 0.0:
		return "Replacements are on their way"
	var at: Variant = reinforce_point()
	if at == null:
		return "Bring the squad to an HQ or a working post to reinforce"
	var fs: RefCounted = game.fac(faction)
	var mid: String = miss[0]
	var cost := man_cost(mid)
	if fs.supply < cost:
		return "Not enough supply (%d per man)" % int(cost)
	fs.supply -= cost
	_reinf_t = float(rules()["reinforce_interval"])
	var cls := str(Data.units[mid].get("move", "foot"))
	var c: Vector2i = map.nearest_passable(cls, at.cell + Vector2i(randi_range(-2, 2), randi_range(1, 2))) if cls != "air" else at.cell
	if c.x < 0:
		c = at.cell
	var u: Node = game.spawn_unit(mid, faction, Vector2(c))
	var place := hold_point()
	add(u)
	fs.stats["reinforcements"] += 1
	game.stat("reinforcement")
	if size() > 1:
		order_move(place, false, [u])
	return ""
