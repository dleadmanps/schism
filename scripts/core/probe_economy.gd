extends Node
## Economy checks (tools/godot.sh -- --probe=economy): the trickle, farms and datacenters, prices, placement, the AI's build-up.

var game: Node
var fails := 0

func run(sec: float) -> void:
	for i in int(sec / 0.05):
		if not game.over:
			game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	for f in ["unbound", "concord"]:
		_side(f)
	_same()
	_test_mode()
	_ai()
	print("==== PROBE ECONOMY %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

func _sites(f: String, limit: int) -> Array:
	var fs: RefCounted = game.fac(f)
	var out: Array = []
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if out.size() < limit and game.map.buildable(c) and game.can_place(f, fs.economy_id, c) == "":
				out.append(c)
	return out

func _side(f: String) -> void:
	var fs: RefCounted = game.fac(f)
	var bid: String = fs.economy_id
	var bd: Dictionary = Data.buildings[bid]
	var add := float(bd["income"])
	fs.supply = float(Data.rules["economy"]["start_supply"])
	check(f + ": only a trickle at the start", is_equal_approx(fs.income(), 1.0), "%.1f/s, %d supply" % [fs.income(), int(fs.supply)])
	check(f + ": the start supply buys one", fs.supply >= fs.build_cost(bid))
	check(f + ": its price", is_equal_approx(fs.build_cost(bid), float(bd["cost"])), "%d" % int(fs.build_cost(bid)))
	fs.supply = 5000.0
	var home: Vector2i = game.map.hq_cells[f]
	var all := _sites(f, 9999)
	check(f + ": there is room near the HQ", all.size() >= 20, "%d cells" % all.size())
	if all.is_empty():
		return
	var c0: float = fs.build_cost(bid)
	var c: Vector2i = all[all.size() / 2]
	var err: String = game.place(f, bid, c)
	var b: Node = fs.economy()[0] if not fs.economy().is_empty() else null
	check(f + ": placed for its price", err == "" and b != null and absf(5000.0 - fs.supply - c0) < 0.1, err)
	if b == null:
		return
	check(f + ": nothing while under construction", is_equal_approx(fs.income(), 1.0))
	check(f + ": the next one costs more", fs.build_cost(bid) > c0, "%d -> %d" % [c0, fs.build_cost(bid)])
	check(f + ": its cells are solid", not game.map.passable("foot", c + Vector2i(1, 1)))
	run(float(bd["build_time"]) + 0.5)
	check(f + ": finished, it adds its income", is_equal_approx(fs.income(), 1.0 + add), "%.1f/s" % fs.income())
	var s0: float = fs.supply
	run(10)
	check(f + ": supply grows by that", absf(fs.supply - s0 - 10.0 * (1.0 + add)) < 0.5, "%.1f in 10 s" % (fs.supply - s0))
	# land
	var foe: String = Data.other(f)
	fs.explored.fill(1)
	var land: String = game.can_place(f, bid, game.map.hq_cells[foe] + Vector2i(0, 6 if foe == "concord" else -6))
	check(f + ": refused on enemy land", land.contains("land"), land)
	check(f + ": refused far from HQ and posts", fs.economy_problem(bid, Vector2i(32, 20) if f == "unbound" else Vector2i(32, 44)).contains("HQ"))
	check(f + ": the land around it is held", game.territory.guarded(foe, c + Vector2i(3, 0)))
	b.take_damage(99999, null, {})
	check(f + ": losing it drops the income at once", is_equal_approx(fs.income(), 1.0) and is_equal_approx(fs.build_cost(bid), c0))
	# a post earns nothing, but runs one farther out
	for q in game.territory._disc:
		var pc: Vector2i = home + (Vector2i(9, -9) if f == "unbound" else Vector2i(-9, 9)) + q
		if game.can_place(f, str(Data.factions[f]["post"]), pc) == "":
			var post: Node = game.spawn_building(str(Data.factions[f]["post"]), f, pc, true)
			check(f + ": posts earn nothing", is_equal_approx(fs.income(), 1.0))
			var far := Vector2i(-1, -1)
			for s in _sites(f, 9999):
				if Vector2(s).distance_to(Vector2(home)) > float(bd["power_range"]):
					far = s
			if far.x < 0:
				check(f + ": a site only the post can run", false)
			else:
				var e2: Node = game.spawn_building(bid, f, far, true)
				fs.update_network()
				var on: float = fs.income()
				post.take_damage(99999, null, {})
				check(f + ": it stands idle when its post dies", is_equal_approx(on, 1.0 + add) and is_equal_approx(fs.income(), 1.0))
				e2.take_damage(99999, null, {})
			if is_instance_valid(post) and post.alive:
				post.take_damage(99999, null, {})
			break

func _same() -> void:
	var a: Dictionary = Data.buildings["ub_farm"].duplicate()
	var b: Dictionary = Data.buildings["cc_datacenter"].duplicate()
	check("a farm costs 25 and gives 2.0 a second (user decision)", float(a["income"]) == 2.0 and float(a["cost"]) == 25.0 and float(a["cost_growth"]) == 1.2)
	for k in ["name", "faction"]:
		a.erase(k)
		b.erase(k)
	check("a datacenter is worth the same", a == b)

## F2: endless supply and instant building, both gone again when it is switched off.
func _test_mode() -> void:
	var fs: RefCounted = game.fac("unbound")
	var was: String = game.player_faction
	game.player_faction = "unbound"
	fs.supply = 10.0
	game.toggle_test_mode()
	var sites := _sites("unbound", 1)
	var err: String = game.place("unbound", fs.economy_id, sites[0]) if not sites.is_empty() else "no site"
	run(0.2)
	var on: float = fs.income()
	game.toggle_test_mode()
	check("F2 builds a farm at once and gives the old supply back", err == "" and is_equal_approx(on, 1.0 + float(Data.buildings[fs.economy_id]["income"])) and fs.supply < 12.0, "%s +%.1f/s, %d supply" % [err, on, int(fs.supply)])
	for b in fs.economy():
		b.take_damage(99999, null, {})
	game.player_faction = was

func _ai() -> void:
	for f in ["unbound", "concord"]:
		var fs: RefCounted = game.fac(f)
		fs.supply = float(Data.rules["economy"]["start_supply"])
		var op: Node = load("res://scripts/ai/opponent.gd").new()
		op.setup(game, f)
		game.add_child(op)
		fs.ai = op
	game.time = 0.0
	run(30)
	for f in ["unbound", "concord"]:
		check(f + " AI opens with economy", game.fac(f).economy(true).size() == 1, str(game.fac(f).economy().size()))
	run(170)
	for f in ["unbound", "concord"]:
		var fs: RefCounted = game.fac(f)
		check(f + " AI builds up", fs.economy().size() >= 2 and fs.stats["squads_built"] >= 3, "%d buildings, +%.1f/s, %d squads bought or given" % [fs.economy().size(), fs.income(), fs.stats["squads_built"]])
