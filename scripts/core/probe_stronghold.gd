extends Node
## Stronghold checks (tools/godot.sh -- --probe=stronghold): claiming, contest, falling back, income, the gun, turning neutral, repair,
## no building or tunnel exit beside it, and that both computer opponents claim one early.

var game: Node
var fails := 0
var d := {}

func run(sec: float) -> void:
	for i in int(round(sec / 0.05)):
		if not game.over:
			game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	d = Data.buildings["stronghold"]
	check("three, neutral", game.strongholds.size() == 3 and game.strongholds.all(func(b: Node) -> bool: return b.faction == ""))
	for i in 2:
		_side(["unbound", "concord"][i], game.strongholds[i * 2])
	_gun()
	_rules()
	_ai()
	print("==== PROBE STRONGHOLD %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

func _squad(f: String, b: Node, away: float, uid: String = "") -> RefCounted:
	var dir: Vector2 = (Vector2(game.map.hq_cells[f]) - b.gpos).normalized()
	var id := uid if uid != "" else ("ub_rifleman" if f == "unbound" else "cc_android")
	return game.spawn_squad(id, f, Vector2(game.map.nearest_passable("foot", game.map.cell_of(b.gpos + dir * away))))

func _gone(sq: RefCounted) -> void:
	for u in sq.alive():
		u.die("test")

func _side(f: String, b: Node) -> void:
	var foe: String = Data.other(f)
	var fs: RefCounted = game.fac(f)
	var before: float = fs.income()
	var sq := _squad(f, b, 2.8)
	run(9.0)
	check(f + ": claiming, not yet claimed", b.faction == "" and b.claim_by == f and absf(b.claim_part - 0.6) < 0.05, "%.2f" % b.claim_part)
	# a worker of the other side stands there too: no shots from him, but the claim stands still
	var w := _squad(foe, b, 2.8, "ub_worker" if foe == "unbound" else "cc_worker")
	sq.set_hold_fire(true)
	var at: float = b.claim_part
	run(3.0)
	check(f + ": contested, stands still", b.contested and absf(b.claim_part - at) < 0.02, "%.2f" % b.claim_part)
	_gone(w)
	_gone(sq)
	run(3.0)
	check(f + ": falls back slowly when left", b.claim_by == f and b.claim_part < at - 0.04 and b.claim_part > at - 0.2, "%.2f" % b.claim_part)
	sq = _squad(f, b, 2.8)
	run(16.0)
	check(f + ": claimed", b.faction == f and fs.buildings.has(b))
	check(f + ": pays", is_equal_approx(fs.income(), before + float(d["income"])), "%.1f -> %.1f" % [before, fs.income()])
	check(f + ": gives no land, trains nobody, is no node", not game.is_base("stronghold") and not b.is_post and not fs.is_node(b))
	var hp0: float = b.hp
	b.last_combat = -100.0
	b.hp = 300.0
	hp0 = b.hp
	run(5.0)
	check(f + ": repairs", b.hp > hp0, "%d -> %d" % [hp0, b.hp])
	_gone(sq)
	b.take_damage(9999.0, null)
	check(f + ": shot down it is neutral and still there", b.alive and b.faction == "" and is_equal_approx(fs.income(), before) and not fs.buildings.has(b))
	run(1.0)
	check(f + ": broken it takes no harm and repairs nothing", b.hp <= 0.0 and b.alive)

func _own(b: Node, f: String) -> void:
	game.sites._set_owner(b, f)
	b.hp = b.max_hp

## One squad gets hurt but wins or nearly wins, two win clearly. Same on both sides.
func _gun() -> void:
	var b: Node = game.strongholds[2]
	for f in ["unbound", "concord"]:
		for n in [1, 1, 1, 1, 2, 2]:
			_own(b, Data.other(f))
			var sqs: Array = []
			for i in n:
				sqs.append(_squad(f, b, 9.0 + i))
			run(0.6)
			var t0: float = game.time
			for sq in sqs:
				sq.order_attack(b)
			while b.faction != "" and game.time - t0 < 60.0 and sqs.any(func(s: RefCounted) -> bool: return s.size() > 0):
				run(0.5)
			var left := 0
			var full := 0
			var hurt := false
			for sq in sqs:
				left += sq.size()
				full += sq.max_size
				hurt = hurt or sq.size() < sq.max_size or sq.alive().any(func(u: Node) -> bool: return u.hp < u.max_hp * 0.7)
			print("      %s, %d squad(s) against the gun: %s after %.0f s, %d of %d left, stronghold hp %d" % [f, n, "taken" if b.faction == "" else "held", game.time - t0, left, full, b.hp])
			if n == 1:
				check(f + ": the gun hurts one squad", hurt)
			else:
				check(f + ": two squads take it", b.faction == "" and left * 2 >= full)
			for sq in sqs:
				_gone(sq)
	run(0.5)
	# neutral ones never shoot
	var sq2 := _squad("unbound", b, 2.8)
	b.faction = ""
	run(3.0)
	check("a neutral one does not shoot", b.cd <= 0.0 and sq2.size() == sq2.max_size)
	_gone(sq2)
	b.claim_part = 0.0

func _rules() -> void:
	for f in ["unbound", "concord"]:
		var fs: RefCounted = game.fac(f)
		fs.supply = 5000.0
		var no := 0
		var all := 0
		for b in game.strongholds:
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					for bid in [str(Data.factions[f]["post"]), fs.economy_id, str(Data.factions[f]["barricade"])]:
						all += 1
						no += 1 if game.can_place(f, bid, b.cell + Vector2i(dx, dy)) != "" else 0
		check(f + ": nothing is built on or beside one", no == all, "%d of %d refused" % [no, all])
	check("no tunnel mouth there", game.can_build_field("unbound", game.strongholds[0].cell + Vector2i(2, 0)) == "Too close to a stronghold")

func _ai() -> void:
	for b in game.strongholds:
		if b.faction != "":
			game.sites._set_owner(b, "")
		b.claim_part = 0.0
	game.time = 5.0      # as in the opening, when the HQ guard goes too
	for f in ["unbound", "concord"]:
		var ai: Node = load("res://scripts/ai/opponent.gd").new()
		ai.setup(game, f)
		game.add_child(ai)
		game.fac(f).ai = ai
		game.fac(f).supply = 200.0
	var t0: float = game.time
	var first := {}
	game.sites.owner_changed.connect(func(_b: Node, _old: String, now: String) -> void:
		if now != "" and not first.has(now):
			first[now] = game.time - t0)
	run(150.0)
	for f in ["unbound", "concord"]:
		check(f + " AI claims one within 150 s", first.has(f), "after %.0f s" % float(first.get(f, -1.0)))
