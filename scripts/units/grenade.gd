extends RefCounted
## Hand grenades of the basic infantry (docs/DESIGN.md, evening revision, point 20). One of these belongs to every rifle and android squad: the
## squad owns the number that is left, one man carries them, and when he falls the nearest comrade takes them over. Reinforcing brings none;
## combined squads add theirs up and still have one thrower. Numbers: data/abilities.json "grenade"; when a squad throws by itself:
## AutoCast. The clip and the things one sees: art/crouch_clips.gd, art/grenades.gd.

const Cover = preload("res://scripts/units/cover.gd")
const FxP = preload("res://scripts/core/fxp.gd")

var squad: RefCounted
var game: Node
var left := 0
var carrier: Variant = null
var aim: Variant = null               # spot of an order the carrier is still walking to (Vector2)
var last_t := -99.0                   # match time of the last throw
var _at := Vector2.ZERO               # where the carrier was last
var _serial := 0                      # the squad's order count when `aim` was given: any later order takes its place
var _back := {}                       # his ground and place before he walked up, {} while he has not
static var _coming := {}              # faction -> [[point, match time of the blast]]

static func rules() -> Dictionary:
	return Data.abilities["grenade"]

static func carried_by(uid: String) -> bool:
	return rules()["units"].has(uid)

func setup(sq: RefCounted) -> RefCounted:
	squad = sq
	game = sq.game
	left = int(rules()["count"])
	return self

## Another squad joins this one.
func take(other: RefCounted) -> void:
	left += other.left
	other.left = 0
	if _ok(other.carrier) and other.carrier != carrier:
		_show(other.carrier, 0)
	other.carrier = null
	other.aim = null
	who()
	_show(carrier, left)

func _ok(u: Variant) -> bool:
	return u != null and is_instance_valid(u) and u.alive

## The man who has them. The fallen carrier's go to the comrade nearest to him.
func who() -> Node:
	if _ok(carrier) and carrier.squad == squad:
		_at = carrier.gpos
		return carrier
	var had := carrier != null
	carrier = null
	if left <= 0:
		return null
	var bd := 1e9
	for u in squad.alive():
		var dd: float = u.gpos.distance_to(_at) if had else 0.0
		if u.id == squad.uid and dd < bd:
			bd = dd
			carrier = u
	if carrier != null:
		_at = carrier.gpos
		_show(carrier, left)
		if had:
			game.stat("grenade_passed")
	return carrier

func _show(u: Variant, n: int) -> void:
	if _ok(u) and u.model != null and u.model.has_method("carry_grenades"):
		u.model.carry_grenades(n)

## Twice a second, from the squad.
func tick() -> void:
	var u := who()
	if aim == null:
		return
	if u == null or left <= 0 or squad._serial != _serial or u.underground:
		aim = null
		_back = {}
		return
	_approach(u)

# ------------------------------------------------------------------ by hand
## The player's order: the carrier throws at `g`, and walks up first when it is too far away. "" or the reason he cannot.
func order(g: Vector2) -> String:
	var u := who()
	if left <= 0 or u == null:
		return "No grenades left"
	if u.underground:
		return "Not underground"
	if u.throw_t > 0.0:
		return "He is throwing already"
	aim = g
	_serial = squad._serial
	squad.joining = null
	_approach(u, true)
	return ""

func _approach(u: Node, first: bool = false) -> void:
	if not u.climbing.is_empty() or u.throw_t > 0.0:
		return
	if u.gpos.distance_to(aim) <= float(rules()["range"]) and arc_free(game.map, u.gpos, aim):
		var g: Vector2 = aim
		aim = null
		throw_at(u, g)
		if not _back.is_empty():                   # he walked up for it: afterwards back to his place
			var b := _back
			_back = {}
			u.order_move(b["post"] if b["post"] != null else b["anchor"], false, b["anchor"])
			if b["post"] != null:
				u.take_post({"g": b["post"], "look": b["look"], "low": b["low"], "lean": b["lean"]})
		return
	if first:
		if _back.is_empty():
			_back = {"anchor": u.anchor, "post": u.post, "look": u.post_look, "low": u.post_low, "lean": u.post_lean}
		u.order_move(aim, false, u.anchor)
	elif u.state_name == "idle":
		aim = null
		_back = {}                                 # no way leads close enough
		game.event("grenade", "He cannot get close enough to throw", squad.faction, u.gpos, true)

# ------------------------------------------------------------------ the throw
func throw_at(u: Node, g: Vector2) -> void:
	var r := rules()
	u.throw_t = float(r["throw_time"])
	u.facing = (g - u.gpos).normalized() if g != u.gpos else u.facing
	u.duck_t = 0.0
	u.last_combat = game.time
	u.sync_pos()
	last_t = game.time
	var uid := u.get_instance_id()
	var land := _land_time(u.gpos.distance_to(g))
	_note(squad.faction, g, game.time + float(r["release"]) + land + float(r["fuse"]))
	if u.model != null and u.model.has_method("hold_grenade"):
		game.schedule(float(r["release"]) * 0.35, func() -> void:
			var h: Variant = instance_from_id(uid)
			if h != null and h.alive and h.model != null:
				h.model.hold_grenade(true)
				_show(h, left - 1))
	game.schedule(float(r["release"]), func() -> void:
		var m: Variant = instance_from_id(uid)
		if m == null or not m.alive or m.squad == null or m.squad.grenade == null:
			return                                 # he fell first: the next man still has them all
		m.squad.grenade._release(m, g))

func _release(u: Node, g: Vector2) -> void:
	var r := rules()
	if left <= 0:
		return
	left -= 1
	game.stat("grenade")
	var dist: float = u.gpos.distance_to(g)
	var to: Vector2 = g + Vector2.from_angle(randf() * TAU) * randf() * float(r["scatter"]) * clampf(dist / float(r["range"]), 0.3, 1.0)
	var fly := _land_time(dist)
	var from: Vector3 = u.position + Vector3(0, 2.2, 0)
	if u.model != null and u.model.has_method("hold_grenade"):
		from = u.model.hold_grenade(false)
		_show(u, left)
	if game.visuals and game.fx_layer != null:
		var n: Node3D = load("res://scripts/art/grenade_flight.gd").new()
		game.fx_layer.add_child(n)
		n.start(game, u.faction, from, to, fly, float(r["fuse"]), height_of(dist))
	game.schedule(fly + float(r["fuse"]), _burst.bind(game, to, u.faction))

static func _burst(gm: Node, at: Vector2, f: String) -> void:
	var r := rules()
	var pos: Vector3 = gm.map.g2s(at)
	FxP.fx("kamikaze_blast", [pos, true])       # the small one
	FxP.fx("dust", [pos, 0.8])
	gm.explode(at, float(r["radius"]), float(r["damage"]), f, {"friendly": true, "size": 0.0, "pierce": float(r["pierce"]), "part": part.bind(gm.map, at)})

## Share of the damage that reaches `e` (asked by Game.explode): machines and walls hardly mind the splinters, holes help even when it lands
## at their rim.
static func part(e: Node, map: Node3D, at: Vector2) -> float:
	var r := rules()
	if e.is_building or not (Cover.uses(e) or e.d.get("worker", false)):
		return float(r["hard_mult"])
	var f: int = map.feature[map.idx(e.cell)]
	if f == map.F_FOXHOLE or f == map.F_TRENCH:
		return minf(float(r["hole_mult"]), Cover.splash_mult(map, at, e))
	return Cover.splash_mult(map, at, e)

static func _land_time(dist: float) -> float:
	return float(rules()["flight"]) + dist * float(rules()["flight_per_cell"])

## Top of the arc above the line from hand to ground, in metres.
static func height_of(dist: float) -> float:
	return 1.5 + dist * 0.55

## Nothing tall in the way: it goes over barricades, walls and men, not over buildings and cliffs.
static func arc_free(map: Node3D, from: Vector2, to: Vector2) -> bool:
	var a: float = map.height(from) + 2.0
	var b: float = map.height(to)
	var top := height_of(from.distance_to(to))
	var n := maxi(2, ceili(from.distance_to(to) * 3.0))
	for i in range(1, n):
		var k := i / float(n)
		var g := from.lerp(to, k)
		var h: float = map.height(g)
		if map.solid.has(map.cell_of(g)) and map.cell_of(g) != map.cell_of(to):
			h += 4.0
		if lerpf(a, b, k) + top * 4.0 * k * (1.0 - k) < h:
			return false
	return true

# ------------------------------------------------------------------ what is on its way
static func _note(f: String, g: Vector2, t: float) -> void:
	if not _coming.has(f):
		_coming[f] = []
	_coming[f].append([g, t])

## A grenade of this faction is about to burst there.
static func expected(f: String, g: Vector2, now: float) -> bool:
	var keep: Array = _coming.get(f, []).filter(func(c: Array) -> bool: return c[1] > now and c[1] < now + 5.0)
	_coming[f] = keep
	return keep.any(func(c: Array) -> bool: return c[0].distance_to(g) < float(rules()["radius"]) * 1.5)
