extends RefCounted
## Neutral strongholds (docs/DESIGN.md, evening revision, point 4): three small bases on the border. Ground units that
## stand at one unopposed for a while claim it; it then pays a little supply, shoots at enemies nearby and repairs itself.
## Shot down to 0 it turns neutral again, it never vanishes. Numbers: "stronghold" in data/buildings.json.

signal owner_changed(b: Node, old: String, now: String)
signal claim_changed(b: Node)          # somebody else, or nobody, is claiming now

const ID := "stronghold"

var game: Node
var map: Node3D
var _d := {}

func setup(g: Node) -> void:
	game = g
	map = g.map
	_d = Data.buildings[ID]
	for c in map.stronghold_cells:
		game.strongholds.append(game.spawn_building(ID, "", c, true))

func tick(dt: float) -> void:
	for b in game.strongholds:
		if b.faction == "":
			_claim(b, dt)
		elif b.hp < b.max_hp and game.time - b.last_combat > float(_d["calm_time"]):
			b.hp = minf(b.max_hp, b.hp + float(_d["repair"]) * dt)
		_look(b)

## Ground units of either side at the stronghold: {faction: count}.
func present(b: Node) -> Dictionary:
	var out := {}
	var r := float(_d["claim_radius"])
	for f in game.factions:
		var n := 0
		for u in game.factions[f].units:
			if u.alive and not u.is_air and not u.underground and u.gpos.distance_to(b.gpos) <= r:
				n += 1
		out[f] = n
	return out

func _claim(b: Node, dt: float) -> void:
	var was: String = b.claim_by
	var here := present(b)
	var side := ""
	for f in here:
		if here[f] > 0 and here[Data.other(f)] == 0:
			side = f
	b.contested = here.values().all(func(n: int) -> bool: return n > 0)
	var step := dt / float(_d["claim_time"])
	if b.contested:
		pass
	elif side == "":
		b.claim_part = maxf(0.0, b.claim_part - step * float(_d["claim_decay"]))
	elif b.claim_by != side and b.claim_part > 0.0:
		b.claim_part = maxf(0.0, b.claim_part - step)      # what the other side had begun goes first
	else:
		b.claim_by = side
		b.claim_part += step
	if b.claim_part <= 0.0:
		b.claim_by = ""
	if b.claim_part >= 1.0:
		_give(b, side)
	elif b.claim_by != was:
		b.set_anim("claim" if b.claim_by != "" else "idle")
		claim_changed.emit(b)
		if b.claim_by != "":
			game.event("stronghold_claiming", "Claiming the %s stronghold" % name_of(b), b.claim_by, b.gpos, true)

func _give(b: Node, f: String) -> void:
	b.hp = maxf(b.hp, b.max_hp * float(_d["claimed_hp"]))
	_set_owner(b, f)
	b.set_anim("idle")
	game.event("stronghold_claimed", "%s stronghold claimed: +%.1f supply per second" % [name_of(b).capitalize(), float(_d["income"])], f, b.gpos)

## Called by the building when its hit points are gone.
func fall(b: Node) -> void:
	var old: String = b.faction
	b.hp = 0.0
	_set_owner(b, "")
	b.set_anim("broken")
	FxP.fx("explosion", [b.position, 1.0])
	game.event("stronghold_lost", "%s stronghold lost" % name_of(b).capitalize(), old, b.gpos)

const FxP = preload("res://scripts/core/fxp.gd")

func _set_owner(b: Node, f: String) -> void:
	var old: String = b.faction
	if old != "":
		game.fac(old).buildings.erase(b)
	b.set_faction(f)
	b.claim_by = ""
	b.claim_part = 0.0
	b.contested = false
	b.selected = false
	if game.controller != null:
		game.controller.forget(b)
	if f != "":
		game.fac(f).buildings.append(b)
	for s in game.factions:
		# a landmark: whoever has been there keeps seeing it
		b.seen_by[s] = s == old or s == f or game.factions[s].explored[map.idx(b.cell)] != 0
		for sq in game.factions[s].squads:
			if is_instance_valid(sq.focus) and sq.focus == b:
				sq.focus = null
			for u in sq.alive():
				if is_instance_valid(u.target) and u.target == b:
					u.order_stop()
	game._targets.clear()
	game._show(b)
	owner_changed.emit(b, old, f)
	claim_changed.emit(b)

## The model shows the owner the player knows of, not a change behind the fog.
func _look(b: Node) -> void:
	var vf: String = game.view_faction
	if b.shown_owner != b.faction and (vf == "" or b.faction == vf or b.shown_owner == vf or game.factions[vf].sees_cell(b.cell)):
		b.show_owner(b.faction)

func name_of(b: Node) -> String:
	return ["northern", "central", "southern"][clampi(game.strongholds.find(b), 0, 2)]

## Nothing is built on or right beside a stronghold, and no tunnel opens there. "" or the reason.
func problem(cells: Array) -> String:
	for s in map.stronghold_cells:
		for c in cells:
			if maxi(absi(c.x - s.x), absi(c.y - s.y)) <= int(_d["footprint"]) + 1:
				return "Too close to a stronghold"
	return ""
