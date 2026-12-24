extends RefCounted
## Lines of field works: barricades and foxholes placed cell by cell so that they join. Plans (for the preview) and
## building share the same checks. Also sees that nobody walls himself in, and hands foxhole lines to the diggers.

const OK := 0
const BAD := 1       # cannot be built here
const POOR := 2      # could be, but the supply does not reach this far

var game: Node
var map: Node3D
var orders: Array = []        # foxhole lines being dug: {men: {unit: {cell, tries}}, todo: [cell]}

func _init(g: Node) -> void:
	game = g
	map = g.map

# ------------------------------------------------------------------ plans
## The cells from `a` to `b`: 8-connected, so neighbours always touch.
func line(a: Vector2i, b: Vector2i) -> Array:
	return game.tunnels.line(a, b)

func barricade_of(f: String) -> String:
	return str(Data.factions[f]["barricade"])

## {cells: [{cell, state, why}], count, cost, poor}: `count` pieces can be built for `cost`, `poor` more could with supply.
func plan(f: String, what: String, a: Vector2i, b: Vector2i) -> Dictionary:
	var out := {"cells": [], "count": 0, "cost": 0.0, "poor": 0}
	var hole := what == "dig"
	var price := 0.0 if hole else float(Data.buildings[barricade_of(f)]["cost"])
	var taken := {}
	for c: Vector2i in line(a, b):
		var why := why_no_foxhole(f, c) if hole else why_no_barricade(f, c, taken)
		var state := OK
		if why != "":
			state = BAD
		elif out["cost"] + price > game.fac(f).supply:
			state = POOR
			why = "Not enough supply (%d)" % int(price)
			out["poor"] += 1
		else:
			out["count"] += 1
			out["cost"] += price
			taken[c] = true
		out["cells"].append({"cell": c, "state": state, "why": why})
	return out

func why_no_barricade(f: String, c: Vector2i, planned: Dictionary = {}) -> String:
	return game.can_place(f, barricade_of(f), c, true, planned)

func why_no_foxhole(f: String, c: Vector2i) -> String:
	if not map.in_bounds(c) or not map._ground_ok(c) or not map.passable("foot", c):
		return "Cannot dig on this ground"
	if map.feature[map.idx(c)] != 0:
		return "Already dug"
	return game.can_build_field(f, c)

## Where a piece goes when the cursor is at `g`: close to an own piece it snaps to the free cell beside it.
func snap(f: String, what: String, g: Vector2) -> Vector2i:
	var c: Vector2i = map.cell_of(g)
	var mine := func(q: Vector2i) -> bool:
		if what == "dig":
			return map.in_bounds(q) and map.is_dug(q)
		return map.blocked.has(q) and map.blocked[q].faction == f
	var check := func(q: Vector2i) -> bool: return (why_no_foxhole(f, q) if what == "dig" else why_no_barricade(f, q)) == ""
	var here: bool = check.call(c)
	var best := c
	var bd := 0.75 if here else 1.6        # a free cell under the cursor is only left for one right beside it
	for dy in range(-2, 3):
		for dx in range(-2, 3):
			var q := c + Vector2i(dx, dy)
			var touches := false
			for d in map.DIRS8:
				touches = touches or mine.call(q + d)
			if not touches or mine.call(q):
				continue
			if q == c and here:
				return c
			var dd := g.distance_to(Vector2(q))
			if dd < bd and check.call(q):
				bd = dd
				best = q
	return best

## Builds the valid cells in order from the start. Returns the number of pieces built.
func build(f: String, a: Vector2i, b: Vector2i) -> int:
	var n := 0
	for e in plan(f, "barricade", a, b)["cells"]:
		if e["state"] == OK and game.place(f, barricade_of(f), e["cell"]) == "":
			n += 1
	return n

# ------------------------------------------------------------------ ways that must stay open
func _open(c: Vector2i, planned: Dictionary, cls: String) -> bool:
	return map.passable(cls, c) and not planned.has(c)

## Would a barricade on `c` cut the faction's HQ off from a bridge, a ford or an own post, for its vehicles? People on foot climb over it.
## Vehicles never squeeze diagonally between two blocked cells, so plain 4-neighbour steps decide it.
func seals(f: String, c: Vector2i, planned: Dictionary = {}) -> bool:
	# cheap test first: the open cells beside `c` still reach each other around it
	var cls := "wheeled" if f == "unbound" else "tracked"
	var ring: Array = []
	for d in map.DIRS8:
		ring.append(_open(c + d, planned, cls))
	var runs := 0
	for i in range(0, 8, 2):       # the four sides; a corner joins two sides only when it is open
		if ring[i] and not (ring[(i + 1) % 8] and ring[(i + 2) % 8]):
			runs += 1
	if runs <= 1:
		return false
	var hq: Variant = game.fac(f).hq
	if hq == null or not is_instance_valid(hq):
		return false
	var keys: Array = map.crossings.duplicate()
	for b in game.fac(f).buildings:
		if b.alive and b.is_post:
			keys.append(b.cell)
	var before := _reach(hq.cell, planned, cls)
	var with := planned.duplicate()
	with[c] = true
	var after := _reach(hq.cell, with, cls)
	for k: Vector2i in keys:
		if _near(before, k) and not _near(after, k):
			return true
	return false

func _near(seen: PackedByteArray, c: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var q := c + Vector2i(dx, dy)
			if map.in_bounds(q) and seen[map.idx(q)] != 0:
				return true
	return false

func _reach(from: Vector2i, planned: Dictionary, cls: String) -> PackedByteArray:
	var seen := PackedByteArray()
	seen.resize(map.SIZE * map.SIZE)
	var todo: Array[Vector2i] = []
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			var s := from + Vector2i(dx, dy)
			if map.in_bounds(s) and _open(s, planned, cls):
				seen[map.idx(s)] = 1
				todo.append(s)
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		for i in range(0, 8, 2):
			var q: Vector2i = c + map.DIRS8[i]
			if map.in_bounds(q) and seen[map.idx(q)] == 0 and _open(q, planned, cls):
				seen[map.idx(q)] = 1
				todo.append(q)
	return seen

# ------------------------------------------------------------------ digging a line
## Shares the cells among the men, nearest first; whoever finishes takes the next free cell. Returns the number of
## holes that will be dug.
func dig(units: Array, cells: Array) -> int:
	release(units)
	var men: Array = units.filter(func(u: Node) -> bool: return u.d.get("can_dig", false) and u.can_take_orders() and not u.underground)
	if men.is_empty() or cells.is_empty():
		return 0
	var o := {"men": {}, "todo": cells.duplicate()}
	while not men.is_empty() and not o["todo"].is_empty():
		var bu: Node = null
		var bc := Vector2i.ZERO
		var bd := 1e9
		for u in men:
			for c: Vector2i in o["todo"]:
				var dd: float = u.gpos.distance_squared_to(Vector2(c))
				if dd < bd:
					bd = dd
					bu = u
					bc = c
		men.erase(bu)
		_send(o, bu, bc)
	orders.append(o)
	return cells.size()

func _send(o: Dictionary, u: Node, c: Vector2i) -> void:
	o["todo"].erase(c)
	o["men"][u] = {"cell": c, "tries": 0}
	u.order_move(Vector2(c))

func _next(o: Dictionary, u: Node) -> void:
	o["men"].erase(u)
	var best := Vector2i(-1, -1)
	var bd := 1e9
	for c: Vector2i in o["todo"]:
		if u.gpos.distance_squared_to(Vector2(c)) < bd:
			bd = u.gpos.distance_squared_to(Vector2(c))
			best = c
	if best.x >= 0:
		_send(o, u, best)

## Another order: these men drop what is left of their line.
func release(units: Array) -> void:
	for o in orders:
		for u in units:
			o["men"].erase(u)
	orders = orders.filter(func(o: Dictionary) -> bool: return not o["men"].is_empty())

## Cells still to be dug by these men (for the preview on the ground and the button), and the number of the whole.
func open_cells(f: String) -> Array:
	var out: Array = []
	for o in orders:
		for u in o["men"]:
			if is_instance_valid(u) and u.faction == f:
				out.append_array(o["todo"])
				for v in o["men"]:
					out.append(o["men"][v]["cell"])
				break
	return out

func tick() -> void:
	if orders.is_empty():
		return
	for o in orders:
		for u in o["men"].keys():
			if not is_instance_valid(u) or not u.alive:
				if o["men"].has(u):
					o["todo"].append(o["men"][u]["cell"])
				o["men"].erase(u)
				continue
			var job: Dictionary = o["men"][u]
			var c: Vector2i = job["cell"]
			if u.state_name == "dig" or (u.state_name == "attack" and u.auto_engage):
				continue
			if map.feature[map.idx(c)] != 0:
				_next(o, u)
			elif u.state_name == "move" and u.dest == Vector2(c):
				if u.cell == c and u.gpos.distance_to(Vector2(c)) < 0.35 and not u.order_dig():
					_next(o, u)
			elif u.state_name == "idle":
				if u.cell == c and u.order_dig():
					continue
				job["tries"] += 1
				if job["tries"] > 3 or u.cell == c:
					_next(o, u)          # cannot get there
				else:
					u.order_move(Vector2(c))
			else:
				o["men"].erase(u)        # somebody gave him another order
				o["todo"].append(c)
	orders = orders.filter(func(o: Dictionary) -> bool: return not o["men"].is_empty())

## "Dig in where you stand": as many holes as cells the men occupy now, moved together into one line of neighbours.
func dig_in(f: String, units: Array) -> int:
	var men: Array = units.filter(func(u: Node) -> bool: return u.d.get("can_dig", false) and u.can_take_orders() and not u.underground)
	var held := {}
	var mid := Vector2.ZERO
	for u in men:
		held[u.cell] = true
		mid += u.gpos / men.size()
	if men.is_empty():
		return 0
	var n := held.size()
	var c0: Vector2i = map.cell_of(mid)
	while n > 0:
		var best: Array = []
		var bs := 1e9
		for k in 4:
			var d: Vector2i = map.DIRS8[k]
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var a := c0 + Vector2i(dx, dy) - d * (n / 2)
					var cells: Array = []
					var score := 0.0
					for i in n:
						var c := a + d * i
						if why_no_foxhole(f, c) != "":
							break
						cells.append(c)
						score += mid.distance_to(Vector2(c)) - (0.7 if held.has(c) else 0.0)
						for e in map.DIRS8:
							if map.in_bounds(c + e) and map.is_dug(c + e):
								score -= 0.5         # carries on an existing line
								break
					if cells.size() == n and score < bs:
						bs = score
						best = cells
		if not best.is_empty():
			return dig(men, best)
		n -= 1
	return 0
