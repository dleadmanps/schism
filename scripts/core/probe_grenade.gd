extends Node
## Grenades of the basic infantry (tools/godot.sh -- --probe=grenade): who has them, throws by hand and by themselves, what the blast does.

const Grenade = preload("res://scripts/units/grenade.gd")
var game: Node
var map: Node3D
var fails := 0
var o := Vector2.ZERO

func run(sec: float) -> void:
	for i in int(round(sec / 0.05)):
		game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	map = game.map
	for f in ["unbound", "concord"]:
		game.fac(f).supply = 9000.0
		game.fac(f).explored.fill(1)
		game.fac(f).hq.weapon = null
	_site()
	for f in ["unbound", "concord"]:
		_hands(f)
		_blast(f)
		_alone(f)
	_ground()
	print("==== PROBE GRENADE %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

## Flat open grass, 15 x 11 cells.
func _site() -> void:
	var bs := 1e9
	for y in range(10, map.SIZE - 10):
		for x in range(10, map.SIZE - 10):
			var s := 0.0
			for dy in range(-5, 6):
				for dx in range(-7, 8):
					var c := Vector2i(x + dx, y + dy)
					if not map.passable("wheeled", c) or map.lvl(c) != map.lvl(Vector2i(x, y)):
						s += 1.0
					elif map.feature[map.idx(c)] != 0:
						s += 0.3
			if s < bs:
				bs = s
				o = Vector2(x, y)
	print("site %s, %.1f" % [o, bs])

func _clear() -> void:
	for f in ["unbound", "concord"]:
		for u in game.fac(f).units.duplicate():
			if u.alive:
				u.die("test")
		for b in game.fac(f).buildings.duplicate():
			if b.is_barricade and b.alive:
				b.die("test")
	run(3.0)

func _type(f: String) -> String:
	return "ub_rifleman" if f == "unbound" else "cc_android"

func _squad(f: String, at: Vector2, hold: bool = true) -> RefCounted:
	var sq: RefCounted = game.spawn_squad(_type(f), f, o + at)
	sq.set_hold_fire(hold)
	run(0.55)
	return sq

## Targets that stand still, do not shoot and do not die.
func _dummies(f: String, at: Array, id: String = "") -> Array:
	return at.map(func(g: Vector2) -> Node:
		var u: Node = game.spawn_unit(_type(f) if id == "" else id, f, o + g)
		u.weapon = null
		u.immobile = true
		u.max_hp = 9000.0
		u.hp = 9000.0
		return u)

func _hurt(us: Array) -> Array:
	return us.map(func(u: Node) -> float: return u.max_hp - u.hp)

func _hands(f: String) -> void:
	_clear()
	var sq := _squad(f, Vector2(-5, 0))
	var p: RefCounted = sq.grenade
	check("%s: one man has two" % f, p != null and p.left == 2 and sq.alive().has(p.carrier))
	run(3)
	var first: Node = p.carrier
	var men: int = sq.size()
	first.take_damage(99999, null, {})
	run(0.6)
	check("%s: he falls, the next one has both" % f, p.left == 2 and p.carrier != first and sq.alive().has(p.carrier))
	var place: Vector2 = p.carrier.gpos
	var far := o + Vector2(3, 0)
	check("%s: ordered far away" % f, p.order(far) == "" and p.left == 2 and p.carrier.state_name == "move")
	run(1.0)
	var moved: int = sq.alive().filter(func(u: Node) -> bool: return u != p.carrier and u.state_name == "move").size()
	run(7)
	check("%s: he walks up alone and throws once" % f, p.left == 1 and moved == 0, "%d left, %d others moved" % [p.left, moved])
	run(5)
	check("%s: and goes back to his place" % f, p.carrier.gpos.distance_to(place) < 1.0, "%.1f cells off" % p.carrier.gpos.distance_to(place))
	var other := _squad(f, Vector2(-5, 2))
	other.merge_into(sq)
	run(4)
	check("%s: combined squads add up, one man throws" % f, sq.grenade.left == 3 and sq.size() == men - 1 + men and other.size() == 0, "%d left" % p.left)
	p.carrier.throw_t = 0.0
	for i in 3:
		p.order(p.carrier.gpos + Vector2(4, 0))
		run(4)
	check("%s: used up" % f, p.left == 0 and p.order(o) != "", p.order(o))
	sq.members.append(game.spawn_unit(_type(f), f, sq.centre()))
	sq.members[-1].squad = sq
	run(1)
	check("%s: a new man brings none" % f, p.left == 0)

func _throw(f: String, at: Vector2) -> void:
	var sq := _squad(f, Vector2(-4, 0))
	sq.grenade.order(o + at)
	run(4)

func _blast(f: String) -> void:
	var foe: String = Data.other(f)
	var counts: Array = []
	for i in 6:
		_clear()
		var us := _dummies(foe, [Vector2(0, -0.45), Vector2(0, 0), Vector2(0, 0.45), Vector2(0.9, 0.9), Vector2(1.6, 0)])
		_throw(f, Vector2.ZERO)
		counts.append(_hurt(us).filter(func(d: float) -> bool: return d > 25.0).size())
	check("%s: packed men, two or three hit" % f, counts.all(func(n: int) -> bool: return n >= 2 and n <= 3), str(counts))
	counts.clear()
	for i in 4:
		_clear()
		var us := _dummies(foe, [Vector2(0, -1.5), Vector2(0, 0), Vector2(0, 1.5), Vector2(1.5, 0)])
		_throw(f, Vector2.ZERO)
		counts.append(_hurt(us).filter(func(d: float) -> bool: return d > 0.0).size())
	check("%s: spread out, one at most" % f, counts.all(func(n: int) -> bool: return n <= 1), str(counts))
	_clear()
	var own := _dummies(f, [Vector2.ZERO])
	_throw(f, Vector2.ZERO)
	check("%s: own men are hurt too" % f, _hurt(own)[0] > 0.0, "%.0f" % _hurt(own)[0])

## By themselves.
func _alone(f: String) -> void:
	var foe: String = Data.other(f)
	var t := func(at: Array, hold: bool, mine: Array = [], wall: Array = []) -> int:
		_clear()
		for c in wall:
			game.spawn_building(game.works.barricade_of(foe), foe, Vector2i(o) + c, true)
		_dummies(foe, at)
		_dummies(f, mine)
		var sq := _squad(f, Vector2(-3.5, 0), hold)
		for u in sq.alive():
			u.max_hp = 9000.0
			u.hp = 9000.0
		run(2)
		for i in 16:
			for u in sq.alive():
				u.last_combat = game.time
			run(0.5)
		return 2 - sq.grenade.left
	var pack := [Vector2(0, -0.25), Vector2(0, 0.25), Vector2(0.4, 0)]
	var n: int = t.call(pack, false)
	check("%s: thrown at packed enemies" % f, n >= 1, "%d in 10 s" % n)
	n = t.call(pack, true)
	check("%s: not under hold fire" % f, n == 0, str(n))
	n = t.call(pack, false, [Vector2(-0.7, 0)])
	check("%s: not where an own man stands" % f, n == 0, str(n))
	var bare: Array = [-3.0, -2.5, -2.0, -1.5, 1.5, 2.0, 2.5, 3.0].filter(func(y: float) -> bool: return load("res://scripts/units/cover.gd").mult_at(map, o + Vector2(-3.5, 0), o + Vector2(0, y)) > 0.75)
	n = t.call([Vector2(0, bare[0]), Vector2(0, bare[-1])], false)
	check("%s: not at single men in the open" % f, n == 0, str(n))
	n = t.call([Vector2(-0.2, 0)], false, [], [Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(-1, 1)])
	check("%s: at a single man behind a barricade" % f, n >= 1, str(n))

func _ground() -> void:
	var hit := func(id: String, hole: bool) -> float:
		var s := 0.0
		for i in 4:
			_clear()
			map.set_feature(Vector2i(o), map.F_FOXHOLE if hole else 0)
			var us := _dummies("concord", [Vector2.ZERO], id)
			_throw("unbound", Vector2.ZERO)
			s += _hurt(us)[0] / 4.0
		map.set_feature(Vector2i(o), 0)
		return s
	var open: float = hit.call("cc_android", false)
	var hole: float = hit.call("cc_android", true)
	var walker: float = hit.call("cc_sentinel", false)
	check("in a foxhole it hurts, but less", hole > open * 0.3 and hole < open * 0.75, "%.0f against %.0f in the open" % [hole, open])
	check("a machine hardly minds", walker < open * 0.35, "%.0f" % walker)
	var hq: Node = game.fac("unbound").hq
	check("over a building it cannot be thrown", not Grenade.arc_free(map, hq.gpos + Vector2(-2.4, 0), hq.gpos + Vector2(2.4, 0)))
	_clear()
	game.spawn_building("ub_barricade", "unbound", Vector2i(o), true)
	check("over a barricade it can", Grenade.arc_free(map, o + Vector2(-2, 0), o + Vector2(2, 0)))
