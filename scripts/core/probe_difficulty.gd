extends Node
## Difficulty levels (tools/godot.sh -- --probe=difficulty [--difficulty=easy] [--side=concord] [--until=600]): a human who does nothing against the
## computer. Nothing on his ground is attacked before the quiet time ends, and the first attack is small. --side = the computer's side.

var game: Node
var fails := 0

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	var f := str(game.args.get("side", "concord"))
	var me: String = Data.other(f)
	game.player_faction = me
	var lvl: Dictionary = game.level(f)
	check("only the computer is held back", game.level(me) == Data.difficulty["levels"]["hard"] and lvl == Data.difficulty["levels"][game.difficulty])
	var ai: Node = load("res://scripts/ai/opponent.gd").new()
	ai.setup(game, f)
	game.add_child(ai)
	game.fac(f).ai = ai
	check("income factor", is_equal_approx(game.fac(f).income(), float(lvl["income"])) and is_equal_approx(game.fac(me).income(), 1.0), "%.2f and %.2f" % [game.fac(f).income(), game.fac(me).income()])
	# men and a worker well forward on the human's own land, where they are easily found
	var h := Vector2(game.map.hq_cells[me])
	var way: Vector2 = Vector2(game.map.hq_cells[f]) - h
	var g := h + way * 0.36
	for uid in [str(Data.factions[me]["units"][0]), "ub_worker" if me == "unbound" else "cc_worker"]:
		game.spawn_squad(uid, me, Vector2(game.map.nearest_passable("foot", game.map.cell_of(g))))
	print("DIFF men stand on %s land at %s" % [game.owner_at(game.map.cell_of(g)), g])
	var hp := {}
	var first_hit := -1.0
	var aimed := ""
	var early := ""
	var most := 0
	var line := ""
	var bought := 0
	var over_limit := 0.0          # surplus troops ordered although the army is at its limit
	var until := float(game.args.get("until", "600"))
	while game.time < until and not game.over:
		game.sim_step(0.05)
		if ai.eco_ai != null and int(game.time * 20.0) % 20 == 0:
			var had: float = ai._army_value() + ai.eco_ai._in_training()
			var posts: int = game.fac(f).posts().size()
			var spare: float = game.fac(f).supply
			ai.eco_ai._spend()
			if had >= ai.surplus_army and (ai.eco_ai._in_training() + ai._army_value() > had or game.fac(f).posts().size() > posts):
				over_limit = maxf(over_limit, had)
			elif game.fac(f).supply < spare:
				bought += 1
		for e in game.entities:
			if not is_instance_valid(e) or not e.alive or e.faction != me:
				continue
			var was: float = hp.get(e.eid, e.hp)
			hp[e.eid] = e.hp
			if e.hp < was - 0.001 and ai.on_human_ground(e.gpos):
				if first_hit < 0.0:
					first_hit = game.time
				if game.time < float(lvl["quiet"]) and early == "":
					early = "%s hurt at %.0f s" % [e.id, game.time]
		for u in game.fac(f).units:
			if game.time < float(lvl["quiet"]) and u.state_name == "attack" and u.ok(u.target) and u.target.faction == me and ai.on_human_ground(u.target.gpos) and aimed == "":
				aimed = "%s (%s) goes for %s at %.0f s" % [u.id, u.role, u.target.id, game.time]
		if ai.attacks == 1:
			most = maxi(most, ai.sent.size())
			if line == "":
				var ids: Array = []
				for sq in game.fac(f).squads:
					if ai.sent.has(sq.id):
						ids.append("%s x%d" % [sq.uid, sq.size()])
				line = "at %.0f s: %s; the army is worth %d then" % [game.time, ", ".join(ids), ai._army_value()]
	check("the human's ground is left alone in the quiet time", early == "" and aimed == "", "%s %s" % [early, aimed])
	check("no surplus troops above the limit", over_limit == 0.0 and (ai.surplus_army > 0.0 or bought == 0), "limit %s, army %d, %d supply unspent, %d orders below it" % [ai.surplus_army, ai._army_value(), game.fac(f).supply, bought])
	if ai.limited:
		check("the first attack comes, and is small", ai.attacks > 0 and most <= int(lvl["first_attack"]), "%d squads at most" % most)
	var hq: Variant = game.fac(me).hq
	print("DIFF %s %s: first attack %s; first hit on the human's ground %.0f s; %d big attacks by %.0f s; HQ %d" % [game.difficulty, f, line, first_hit, ai.attacks, game.time, int(hq.hp) if is_instance_valid(hq) else 0])
	print("==== PROBE DIFFICULTY %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()
