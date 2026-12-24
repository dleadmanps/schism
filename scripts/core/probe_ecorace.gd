extends Node
## Measures both economies in a match of two computer opponents (tools/godot.sh -- --probe=ecorace [--seed=N]): supply earned and farms
## and datacenters standing after 3, 5 and 10 minutes. --dcost=N and --dincome=X try another datacenter without touching data/.

const SIDES := ["unbound", "concord"]
var game: Node

func _ready() -> void:
	await get_tree().process_frame
	var dc: Dictionary = Data.buildings["cc_datacenter"]
	dc["cost"] = float(game.args.get("dcost", str(dc["cost"])))
	dc["income"] = float(game.args.get("dincome", str(dc["income"])))
	var earned := {}
	var built := {}
	var seen := {}
	var held := {}             # why it did not build although one was wanted, in seconds
	for f in SIDES:
		var op: Node = load("res://scripts/ai/opponent.gd").new()
		op.setup(game, f)
		game.add_child(op)
		game.fac(f).ai = op
		earned[f] = 0.0
		built[f] = 0
		held[f] = {"threat": 0, "wait": 0, "site": 0, "supply": 0, "rich": 0}
		print("ECORACE room %s: %d fit around the HQ alone" % [f, _room(f)])
	for t in 1200:
		for f in SIDES:
			earned[f] += game.fac(f).income()
			var e: Variant = game.fac(f).ai.eco_ai
			if e != null and game.fac(f).economy().size() < e._wanted():
				var why := "supply"
				if game.fac(f).supply >= e.ENOUGH:
					why = "rich"
				elif not e._due():
					why = "threat"
				elif e._no_site:
					why = "site"
				elif game.time < e._wait_t:
					why = "wait"
				held[f][why] += 1
			for b in game.fac(f).economy():
				if not seen.has(b.eid):
					seen[b.eid] = true
					built[f] += 1
		for i in 20:
			if not game.over:
				game.sim_step(0.05)
		if game.over or [180, 300, 600].has(t + 1):
			for f in SIDES:
				var fs: RefCounted = game.fac(f)
				print("ECORACE %4d s %s: earned %5d, now +%.1f/s, %d standing, %d built, posts %d, squads built %d, unspent %d, held back %s" % [t + 1, f, int(earned[f]), fs.income(),
					fs.economy().size(), built[f], fs.posts(true).size(), fs.stats["squads_built"], int(fs.supply), held[f]])
		if game.over:
			break
	print("ECORACE end at %d s, HQ hp %d / %d" % [int(game.time), int(game.fac("unbound").hq.hp) if is_instance_valid(game.fac("unbound").hq) else 0, int(game.fac("concord").hq.hp) if is_instance_valid(game.fac("concord").hq) else 0])
	get_tree().quit()

## How many fit within reach of the HQ at the present spacing, packed simply from the top left.
func _room(f: String) -> int:
	var bd: Dictionary = Data.buildings[game.fac(f).economy_id]
	var got: Array = []
	for y in 64:
		for x in 64:
			var c := Vector2i(x, y)
			if game.map.buildable(c) and got.all(func(o: Vector2i) -> bool: return Vector2(o).distance_to(Vector2(c)) >= float(bd["min_spacing"])) and game.can_place(f, game.fac(f).economy_id, c) == "":
				got.append(c)
	return got.size()
