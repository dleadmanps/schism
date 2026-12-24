extends Node
## Abilities that units use by themselves (tools/godot.sh -- --probe=autocast): crystal, curse, elixir, dives; in a fight, not outside it.

var game: Node
var fails := 0
var here := Vector2.ZERO
var dir := Vector2.ZERO

func run(sec: float) -> void:
	for i in int(round(sec / 0.05)):
		if not game.over:
			game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

## Seconds until `f` is true, or -1.
func until(f: Callable, most: float) -> float:
	var t := 0.0
	while t < most:
		if f.call():
			return t
		run(0.25)
		t += 0.25
	return -1.0

func _sq(uid: String, f: String, off: float, side: float = 0.0) -> RefCounted:
	var g := here + dir * off + Vector2(-dir.y, dir.x) * side
	return game.spawn_squad(uid, f, Vector2(game.map.nearest_passable("foot", game.map.cell_of(g))))

func _tough(sq: RefCounted, hp: float = 5000.0) -> void:
	for u in sq.alive():
		u.max_hp = hp
		u.hp = hp

func _clean() -> void:
	for f in ["unbound", "concord"]:
		for u in game.fac(f).units.duplicate():
			u.alive = true
			u.die("test")
		for b in game.fac(f).buildings.duplicate():
			if b.is_crystal and b.alive:
				b.die("test")
	run(0.3)

func _ready() -> void:
	await get_tree().process_frame
	for f in ["unbound", "concord"]:
		game.fac(f).explored.fill(1)
		game.fac(f).hq.weapon = null
	var h: Vector2 = Vector2(game.map.hq_cells["unbound"])
	dir = (Vector2(game.map.hq_cells["concord"]) - h).normalized()
	here = h + dir * 6.0
	_clean()
	_crystal()
	_curse()
	_elixir()
	_swarm()
	print("==== PROBE AUTOCAST %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

func _crystal() -> void:
	var sh := _sq("ub_shaman", "unbound", 0.0)
	var two := _sq("ub_shaman", "unbound", 0.0, 1.0)
	two.merge_into(sh)
	run(6)
	var men := _sq("ub_rifleman", "unbound", 1.5)
	men.set_hold_fire(true)
	sh.set_hold_fire(true)
	for u in men.alive():
		u.hp *= 0.5
	run(8)
	var up := func() -> Array: return game.fac("unbound").buildings.filter(func(b: Node) -> bool: return b.is_crystal and b.alive)
	check("no crystal outside a fight", up.call().is_empty() and sh.packs == 2)
	_tough(men)
	for u in men.alive():
		u.hp *= 0.5
	var at: Vector2 = sh.hold_point()
	var foe := _sq("cc_android", "concord", 7.5)
	_tough(foe)
	var t := until(func() -> bool: return not up.call().is_empty(), 25.0)
	check("a crystal comes by itself, also under hold fire", t >= 0.0, "after %.1f s" % t)
	if t >= 0.0:
		var c: Node = up.call()[0]
		check("inside the squad's ground, behind the front", c.gpos.distance_to(at) <= sh.area() + 0.1 and c.gpos.distance_to(foe.centre()) > at.distance_to(foe.centre()) - 0.8 and sh.hold_point().distance_to(at) < 0.1,
			"%.1f from the point, squad's point moved %.1f" % [c.gpos.distance_to(at), sh.hold_point().distance_to(at)])
	run(12)
	var cs: Array = up.call()
	check("the second shaman puts none next to it", cs.size() <= 1 or cs[0].gpos.distance_to(cs[1].gpos) >= 4.4, "%d crystals" % cs.size())
	# an order wins at once
	for u in sh.alive():
		if u.ability_cd.has("plant"):
			u.ability_cd["plant"] = 0.0
	for b in up.call():
		b.die("test")
	var busy := func() -> bool: return sh.alive().any(func(u: Node) -> bool: return u.state_name == "plant")
	until(busy, 12.0)
	var was: bool = busy.call()
	sh.order_move(at - dir * 5.0)
	run(0.7)
	check("a move order stops the planting", was and not busy.call())
	_clean()

func _curse() -> void:
	var hx := _sq("ub_hexer", "unbound", 0.0)
	var b2 := _sq("ub_hexer", "unbound", 0.0, 1.0)
	run(5)
	b2._join(hx)
	run(2)
	_tough(hx)
	hx.set_hold_fire(true)
	var cmd := _sq("cc_commander", "concord", 7.0)
	for u in cmd.alive():
		u.weapon = null
	var boss: Node = cmd.specialist()
	boss.max_hp = 4000.0
	boss.hp = 4000.0
	# a living man of little worth, nearer
	var weak: Node = game.spawn_unit("ub_rifleman", "concord", here + dir * 5.0)
	weak.weapon = null
	run(4)
	check("hold fire keeps the curse back", boss.curse_t <= 0.0 and weak.curse_t <= 0.0 and hx.size() == 2, "%d hexers, hold %s, provoked %s %s, boss %.1f weak %.1f" % [hx.size(), hx.hold_fire, hx.provoked(), hx.foes, boss.curse_t, weak.curse_t])
	hx.set_hold_fire(false)
	var t := until(func() -> bool: return boss.curse_t > 0.0 or weak.curse_t > 0.0, 6.0)
	check("the curse goes to the most valuable one", t >= 0.0 and boss.curse_t > 0.0 and weak.curse_t <= 0.0, "after %.1f s; away: boss %.1f weak %.1f, seen %s %s" % [t, hx.centre().distance_to(boss.gpos), hx.centre().distance_to(weak.gpos),
		game.visible_to("unbound", boss), game.visible_to("unbound", weak)])
	var ready: int = hx.alive().filter(func(u: Node) -> bool: return u.ability_cd["curse"] <= 0.0).size()
	check("one hexer at a time", ready == 1, "%d still ready" % ready)
	_clean()
	hx = _sq("ub_hexer", "unbound", 0.0)
	var dying: Node = game.spawn_unit("ub_rifleman", "concord", here + dir * 6.0)
	dying.weapon = null
	dying.hp = 10.0
	hx.alive()[0].weapon = null
	run(3)
	check("none on a dying man", dying.curse_t <= 0.0 and dying.alive)
	_clean()

func _elixir() -> void:
	var hx := _sq("ub_hexer", "unbound", 0.0)
	var men := _sq("ub_rifleman", "unbound", 1.0)
	_tough(hx)
	_tough(men)
	run(6)
	check("no elixir outside a fight", hx.alive()[0].ability_cd["elixir"] <= 0.0)
	var foe := _sq("cc_android", "concord", 7.0)
	_tough(foe)
	var t := until(func() -> bool: return hx.alive()[0].ability_cd["elixir"] > 0.0, 12.0)
	check("elixir when the men around fight", t >= 0.0 and men.alive().filter(func(u: Node) -> bool: return u.elixir_t > 0.0).size() >= 3, "after %.1f s" % t)
	_clean()

func _swarm() -> void:
	var kam := _sq("cc_kamikaze", "concord", 0.0)
	check("a new swarm fires at will", not kam.hold_fire)
	run(4)
	check("no dive without an enemy", kam.size() == 5)
	kam.set_hold_fire(true)
	var one: Node = game.spawn_unit("ub_rifleman", "unbound", here + dir * 4.5)
	one.weapon = null
	run(4)
	check("hold fire keeps the swarm back", kam.size() == 5 and kam.alive().all(func(m: Node) -> bool: return m.state_name != "attack"))
	kam.set_hold_fire(false)
	var most := 0
	var t := 0.0
	while t < 6.0 and is_instance_valid(one) and one.alive:
		run(0.1)
		t += 0.1
		most = maxi(most, kam.alive().filter(func(m: Node) -> bool: return m.state_name == "attack").size())
	check("one drone at a time on one rifleman", most == 1 and kam.size() < 5, "%d at once, %d left" % [most, kam.size()])
	_clean()
	kam = _sq("cc_kamikaze", "concord", 0.0)
	kam.set_hold_fire(true)
	var jeep: Node = game.spawn_unit("ub_technical", "unbound", here + dir * 4.5)
	jeep.weapon = null
	run(1)
	kam.set_hold_fire(false)
	most = 0
	for i in 30:
		run(0.1)
		most = maxi(most, kam.alive().filter(func(m: Node) -> bool: return m.state_name == "attack").size())
	check("several on a jeep", most >= 2 and most <= 4, "%d at once" % most)
	_clean()
