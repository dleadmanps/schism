extends "res://scripts/ui/icon_bar.gd"
## Bottom-left grid. Lower row, always there: the buildings the faction can place and its big strike. Upper row: the
## troops, only while the HQ or a post is selected; they are trained there. What selected units
## can do is in action_bar.gd. Portraits are rendered from the real models (scripts/ui/portraits.gd), a silhouette when a
## model is missing. Greyed when unaffordable; build and cooldown progress as a fill; a pip with the queue count.

const CELL := 36.0
const COLS := 8
const FLASH_MS := 2500

var _locked := {}               # ability id -> true while waiting for its unlock time
var _flash := {}                # ability id -> real time (ms) of the unlock

func setup(g: Node, p: Node) -> void:
	game = g
	portraits = p
	var f: String = game.player_faction
	var fd: Dictionary = Data.factions[f]
	var i := 1
	for uid in fd["units"]:
		items.append({"kind": "unit", "id": uid, "tex": uid, "key": str(i)})
		i += 1
	items.append({"kind": "pick", "id": "trainers", "tex": str(fd["hq"]), "key": "."})
	items.append({"kind": "place", "id": str(fd["post"]), "cmd": "post", "tex": str(fd["post"]), "key": "B"})
	var eco: String = g.fac(f).economy_id
	if eco != "":
		items.append({"kind": "place", "id": eco, "cmd": "economy", "tex": eco, "key": "0"})
	items.append({"kind": "place", "id": str(fd["barricade"]), "cmd": "barricade", "tex": str(fd["barricade"]), "key": "V"})
	if f == "concord":
		items.append({"kind": "place", "id": "cc_seismic_sensor", "cmd": "sensor", "tex": "cc_seismic_sensor", "key": "M"})
		items.append({"kind": "ability", "id": "orbital", "cmd": "orbital", "tex": "", "key": "O", "glyph": "orbital"})
	else:
		items.append({"kind": "ability", "id": "napalm", "cmd": "napalm", "tex": "ub_warplane", "key": "N", "glyph": "flame"})

## Portrait render jobs for everything the grid (and the squad cards) can show.
func jobs(extra: Array) -> Array:
	var out: Array = []
	var seen := {}
	for it in items + extra:
		var t: String = it["tex"]
		if t == "" or seen.has(t):
			continue
		seen[t] = true
		var id: String = t.get_slice(":", 0)
		var job := [t, "unit" if Data.units.has(id) else "building", id]
		if t.contains(":"):
			job.append(t.get_slice(":", 1))
		out.append(job)
	for uid in Data.units:
		if uid is String and not seen.has(uid) and Data.units[uid] is Dictionary and str(Data.units[uid].get("faction", "")) == game.player_faction:
			out.append([uid, "unit", uid])
	return out

func _cost(it: Dictionary) -> float:
	var fs: RefCounted = game.fac(game.player_faction)
	match str(it["kind"]):
		"unit":
			return float(Data.units[it["id"]]["cost"])
		"place":
			return fs.build_cost(it["id"])
	return float(Data.abilities.get(it["id"], {}).get("cost", 0))

## 0 = ready; otherwise the fraction of the cooldown still to run.
func _cooldown(it: Dictionary) -> float:
	var id: String = it["id"]
	var fs: RefCounted = game.fac(game.player_faction)
	if fs.cds.has(id):
		return clampf(float(fs.cds[id]) / maxf(1.0, float(Data.abilities[id].get("cooldown", 1))), 0.0, 1.0)
	return 0.0

## Seconds until an ability is unlocked in this match.
func _lock(it: Dictionary) -> float:
	return game.unlock_left(game.player_faction, it["id"]) if Data.abilities.get(it["id"]) is Dictionary else 0.0

## A short highlight and one event line when the wait for an ability is over.
func _watch_locks() -> void:
	for it in items:
		var id: String = it["id"]
		if _lock(it) > 0.0:
			_locked[id] = true
		elif _locked.has(id) and not game.test_mode:
			_locked.erase(id)
			_flash[id] = Time.get_ticks_msec()
			game.event("unlock", "%s available" % Data.abilities[id]["name"], game.player_faction, game.fac(game.player_faction).hq.gpos)

func _available(it: Dictionary) -> bool:
	var fs: RefCounted = game.fac(game.player_faction)
	if fs.supply < _cost(it) or _cooldown(it) > 0.0 or _lock(it) > 0.0:
		return false
	if it["kind"] == "unit":
		var at: Variant = game.controller.trainer()
		return at != null and at.train_problem(it["id"]) == ""
	return true

## [progress 0..1 of the one being trained, number queued] for a unit button, at the selected building.
func _queue(uid: String) -> Array:
	var n := 0
	var prog := -1.0
	var b: Variant = game.controller.trainer()
	if b != null:
		for qi in b.queue.size():
			var q: Dictionary = b.queue[qi]
			if q["id"] == uid:
				n += 1
				if qi == 0:
					prog = maxf(prog, 1.0 - float(q["t"]) / maxf(0.01, float(Data.units[uid]["build_time"])))
	return [prog, n]

## Land conversion under way by workers of this type: the furthest one, 0..1, or -1 when none is at work.
func _converting(uid: String) -> float:
	var best := -1.0
	if game.territory == null:
		return best
	for w in game.territory.workers:
		if w.active() and w.unit.id == uid and w.unit.faction == game.player_faction:
			var pg: Dictionary = game.territory.progress(w.unit)
			best = maxf(best, clampf((pg["done"] + pg["cell_progress"]) / maxf(1.0, pg["total"]), 0.0, 1.0))
	return best

func tip(it: Dictionary) -> String:
	var name_ := ""
	if it["kind"] == "pick":
		return "Train troops: select your HQ or a command post\n[H] HQ   [.] next of HQ and posts"
	var more := ""
	if it["kind"] == "unit":
		var at: Variant = game.controller.trainer()
		if at != null:
			var no: String = at.train_problem(it["id"])
			more = "\nTrained at the selected %s   [.] next" % at.d["name"] + ("\n" + no if no != "" else "")
	match str(it["kind"]):
		"unit":
			var ud: Dictionary = Data.units[it["id"]]
			name_ = "%s (%d)" % [str(ud.get("squad_name", ud["name"])), int(ud.get("squad_size", 1))] if int(ud.get("squad_size", 1)) > 1 else str(ud["name"])
		"place":
			name_ = str(Data.buildings[it["id"]]["name"])
		_:
			name_ = str(Data.abilities[it["id"]].get("name", it["id"]))
	if it["kind"] == "place" and Data.buildings[it["id"]].get("economy", false):
		name_ += "   +%.1f supply per second" % float(Data.buildings[it["id"]]["income"])
	if it["kind"] == "place" and Data.buildings[it["id"]].get("barricade", false):
		more = "\nEveryone on foot climbs over it, friend or enemy; vehicles go round"
	if it["id"] == "cc_seismic_sensor":
		more = "\nShows digging and tunnels inside its circle only"
	var c := _cost(it)
	var wait := _lock(it)
	return "%s%s%s   [%s]%s" % [name_, "   %d supply" % int(c) if c > 0.0 else "", "   unlocks in %s" % game.clock(wait) if wait > 0.0 else "", it["key"], more]

func _rect(i: int) -> Rect2:
	var low: bool = shown[i]["kind"] == "place" or shown[i]["kind"] == "ability"
	var col := i
	if low:
		for it in shown:
			if it["kind"] == "unit" or it["kind"] == "pick":
				col -= 1
	return Rect2(col * CELL, size.y - (1 if low else 2) * CELL, CELL - PAD, CELL - PAD)

func activate(it: Dictionary) -> void:
	var c: Node = game.controller
	if it["kind"] == "unit":
		c.build(str(it["id"]))
	elif it["kind"] == "pick":
		c.command("next_base")
	else:
		c.command(str(it["cmd"]))

func _process(_dt: float) -> void:
	if game == null or not game.started:
		return
	_watch_locks()
	var hide := "pick" if game.controller.trainer() != null else "unit"
	shown = items.filter(func(it: Dictionary) -> bool: return it["kind"] != hide)
	queue_redraw()

func _draw() -> void:
	for i in shown.size():
		var it: Dictionary = shown[i]
		var r := _rect(i)
		var ok := _available(it)
		var base := Color(0.27, 0.30, 0.27, 0.94)
		if it["kind"] == "ability":
			base = Color(0.27, 0.24, 0.34, 0.94)
		elif it["kind"] == "place":
			base = Color(0.33, 0.29, 0.22, 0.94)
		_icon(r, it, base, ok)
		# progress: build queue (fills from the bottom) or cooldown (dark cover shrinking from the top)
		if it["kind"] == "unit":
			var q := _queue(str(it["id"]))
			if q[0] >= 0.0:
				_fill_up(r, float(q[0]))
			var conv := _converting(str(it["id"]))
			if conv >= 0.0:
				draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 4.0), Color(0, 0, 0, 0.7))
				draw_rect(Rect2(r.position.x, r.position.y + 1.0, r.size.x * conv, 2.0), Color(1, 0.85, 0.2))
			for k in mini(int(q[1]), 5):
				draw_circle(Vector2(r.end.x - 4.0 - k * 5.0, r.position.y + 4.0), 2.0, Color(1, 0.9, 0.3))
				draw_arc(Vector2(r.end.x - 4.0 - k * 5.0, r.position.y + 4.0), 2.0, 0, TAU, 8, Color(0, 0, 0), 0.6)
		var cd := _cooldown(it)
		var lock := _lock(it)
		if lock > 0.0:
			var part := 1.0 - lock / float(Data.abilities[it["id"]]["unlock_time"])
			draw_rect(r, Color(0, 0, 0, 0.45))
			draw_rect(Rect2(r.position.x, r.end.y - r.size.y * part, r.size.x, r.size.y * part), Color(0.75, 0.8, 0.9, 0.2))
			_padlock(r.get_center())
		elif cd > 0.0:
			_cool(r, cd)
		var edge := Color(0.3, 0.32, 0.3)
		if i == _hover:
			edge = Color(1, 1, 1)
		elif game.controller.mode != "" and it.get("cmd", "") == game.controller.mode:
			edge = Color(1, 0.9, 0.3)
		draw_rect(r, edge, false, 1.0)
		var age: int = Time.get_ticks_msec() - int(_flash.get(it["id"], -FLASH_MS))
		if age < FLASH_MS:
			var a := (1.0 - age / float(FLASH_MS)) * (0.6 + 0.4 * cos(age * 0.012))
			draw_rect(r, Color(1, 0.9, 0.4, 0.35 * a))
			draw_rect(r.grow(1.0), Color(1, 0.9, 0.4, a), false, 2.0)
