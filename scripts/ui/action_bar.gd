extends "res://scripts/ui/icon_bar.gd"
## What the selection can do: a row of larger square buttons above the build grid. A mixed selection shows every
## order any of its units has; a click orders those that can. Buildings and tunnel entrances show theirs too.
## Grey = not possible now, with the reason in the tooltip. The order being aimed stays lit until it is placed or
## cancelled.

const CELL := 46.0

func setup(g: Node, p: Node) -> void:
	game = g
	portraits = p
	var ub: bool = game.player_faction == "unbound"
	var ent := "ub_tunnel_entrance"
	_add("attack_move", "F", "", "attack_move", "Attack-move", "Click where to go: they fight whatever they meet")
	_add("hold_fire", "P", "", "hold", "Hold fire", "Off: they fire at enemies in range. On: only on orders, or back when attacked")
	_add("dive", "P", "", "dive", "Dive freely", "On: these drones dive at enemies in range and are spent. Off: only on orders")
	_add("stop", "X", "", "stop", "Stop", "Halt and drop the present order")
	_add("dig", "G", "ub_rifleman:dig", "", "Dig foxholes", "Click for one, hold and drag for a line. Press again: dig in where they stand")
	_add("tunnel", "T", ent, "pick", "Dig tunnel", "Click where the exit should open, or on an own tunnel for another exit. From below: dig on into the earth")
	_add("enter", "I", ent, "in", "Enter tunnel", "In at the nearest entrance, out at the far end. Right-click an entrance to choose the exit")
	_add("widen", "G", ent, "crater", "Widen tunnel", "Click a place in the tunnel: the men dig a chamber there")
	_add("unload", "U", ent, "out", "Leave tunnel", "Up at the nearest entrance")
	_add("send", "Y", ent, "flag", "Send out elsewhere", "People below: click another entrance, or the ground they should walk to")
	_add("close", "K", ent, "seal", "Close entrance", "Seals this entrance for good. People inside stay below; when it is the last one they come out first. Click twice to confirm")
	_add("grenade", "9", "", "grenade", "Throw a grenade", "Click the spot: one man carries them, and walks up when it is too far. In a fight he throws by himself. Own men are hurt too")
	_add("plant", "Z", "ub_crystal", "", "Plant crystal", "Click a spot: it heals the living around it. In a fight the Shaman does it by himself")
	_add("curse", "C", "ub_hexer:ability", "curse", "Curse", "Click a living enemy. In a fight the Hexer does it by himself")
	_add("elixir", "E", "ub_hexer", "elixir", "Elixir", "Works at once on the men around. In a fight the Hexer does it by himself")
	_add("convert", "L", "", "leaf" if ub else "crater", "Convert land", "Click foreign land next to your own. The worker stays at it until you move him")
	_add("refuel", "R", "", "fuel", "Refuel", "Drive or fly back to the nearest post or HQ")
	_add("reinforce", "Q", str(Data.factions[game.player_faction]["units"][0]), "plus", "Reinforce", "Replaces one lost man, next to an HQ or a working post")
	_add("combine", "J", "", "join", "Combine squads", "Selected squads of one type become one squad")
	_add("rally", "Y", "", "flag", "Rally point", "Click where new squads should gather")

func _add(id: String, key: String, tex: String, glyph: String, name_: String, how: String) -> void:
	var it := {"kind": "action", "id": id, "cmd": id, "key": key, "tex": tex, "name": name_, "how": how}
	if glyph != "":
		it["glyph"] = glyph
	items.append(it)

func _rect(i: int) -> Rect2:
	return Rect2(i * CELL, 0, CELL - PAD, CELL - PAD)

func activate(it: Dictionary) -> void:
	var c: Node = game.controller
	if c.mode == it["cmd"] and c.mode != "dig":
		c.set_mode("")
	else:
		c.command(str(it["cmd"]))

func tip(it: Dictionary) -> String:
	var cost := _cost(it)
	var why: String = game.controller.why_not(it["id"])
	return "%s%s   [%s]\n%s%s" % [it["name"], "   %d supply" % int(cost) if cost > 0.0 else "", it["key"], it["how"], "\n" + why if why != "" else ""]

func _cost(it: Dictionary) -> float:
	match str(it["id"]):
		"tunnel":
			return game.controller.tunnel_cost()
		"reinforce":
			for sq in game.controller.sel_squads():
				var m: Array = sq.missing()
				if not m.is_empty():
					return sq.man_cost(m[0])
	return 0.0

## Share of the cooldown still to run of the readiest selected specialist.
func _cooldown(id: String) -> float:
	var best := 1.0
	var any := false
	for u in game.controller.sel_units():
		if u.ability_cd.has(id):
			any = true
			best = minf(best, clampf(float(u.ability_cd[id]) / maxf(1.0, float(Data.abilities[id].get("cooldown", 1))), 0.0, 1.0))
	return best if any else 0.0

## Work under way: the tunnel dig that has come furthest, a foxhole, land conversion. -1 when there is none.
func _progress(id: String) -> float:
	var best := -1.0
	if id == "tunnel":
		for j in game.tunnels.jobs:
			if j["started"] and j["faction"] == game.player_faction:
				best = maxf(best, j["progress"] / maxf(1.0, j["cells"].size() - 1.0))
	elif id == "dig":
		for u in game.controller.sel_units():
			if u.state_name == "dig":
				best = maxf(best, 1.0 - u.dig_t / float(Data.rules["dig"]["time"]))
	elif id == "convert" and game.territory != null:
		for u in game.controller.sel_workers():
			var pg: Dictionary = game.territory.progress(u)
			if not pg.is_empty():
				best = maxf(best, (pg["done"] + pg["cell_progress"]) / maxf(1.0, pg["total"]))
	elif id == "close":
		for cl in game.tunnels.closings:
			if cl["ent"] == game.controller.sel_building():
				best = 1.0 - maxf(0.0, cl["t"]) / game.tunnels.CLOSE_TIME
	return clampf(best, 0.0, 1.0) if best >= 0.0 else -1.0

func _process(_dt: float) -> void:
	if game == null or not game.started or game.controller == null:
		return
	var ids: Array = game.controller.actions()
	shown = items.filter(func(it: Dictionary) -> bool: return ids.has(it["id"]))
	queue_redraw()

func _draw() -> void:
	for i in shown.size():
		var it: Dictionary = shown[i]
		var r := _rect(i)
		var aimed: bool = game.controller.mode == it["cmd"]
		_icon(r, it, Color(0.2, 0.27, 0.36, 0.96), game.controller.why_not(it["id"]) == "")
		if (it["id"] == "hold_fire" and game.controller.holding()) or (it["id"] == "dive" and game.controller.diving()):
			aimed = true
		var p := _progress(it["id"])
		if p >= 0.0:
			_fill_up(r, p)
		if it["id"] == "close" and game.controller.confirming_close():
			draw_rect(r, Color(1, 0.25, 0.15, 0.3 + 0.25 * sin(Time.get_ticks_msec() * 0.012)))
			draw_rect(r.grow(1.0), Color(1, 0.35, 0.2), false, 2.0)
		var cd := _cooldown(it["id"])
		if cd > 0.0:
			_cool(r, cd)
		if it["id"] == "grenade":           # how many are left
			var n := str(game.controller.grenades())
			var at := Vector2(r.position.x + 4, r.end.y - 5)
			draw_string_outline(get_theme_default_font(), at, n, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color.BLACK)
			draw_string(get_theme_default_font(), at, n, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.9, 0.4))
		if aimed:
			draw_rect(r, Color(1, 0.9, 0.3, 0.25))
		draw_rect(r, Color(1, 0.9, 0.3) if aimed else (Color(1, 1, 1) if i == _hover else Color(0.45, 0.55, 0.65)), false, 2.0 if aimed else 1.0)
