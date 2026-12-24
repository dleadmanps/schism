extends RefCounted
## Who owns which land, where each side may build, and which cells a worker turns next (docs/TERRITORY.md).
## Numbers in data/territory.json. Nothing here scans the whole grid after setup().

signal converted(cells: Array, faction: String)

const IDS := {"": 0, "unbound": 1, "concord": 2}
const NAMES := ["", "unbound", "concord"]

var game: Node
var map: Node3D
var rules := {}
var grid := PackedByteArray()       # 0 neutral, 1 unbound, 2 concord
var version := 0                    # goes up whenever the visible land changes
var workers: Array = []             # worker.gd components with a conversion order
var land_cells := 0
var _count := [0, 0, 0]
var _pending: Array = []            # turned, not yet handed to the map and the world
var _pending_f := ""
var _batch_t := 0.0
var _disc: Array[Vector2i] = []     # offsets within `radius`, nearest first
var _near: Array[Vector2i] = []     # offsets within reach + water_extra, nearest first

func setup(g: Node) -> void:
	game = g
	map = g.map
	rules = _load()
	_disc = _offsets(float(rules["radius"]))
	_near = _offsets(float(rules["reach"]) + float(rules["water_extra"]))
	var n: int = map.SIZE * map.SIZE
	grid.resize(n)
	grid.fill(0)
	var biome: Variant = map.get("biome")
	var given: bool = biome is PackedByteArray and biome.size() == n and (biome.has(1) or biome.has(2))
	for y in map.SIZE:
		for x in map.SIZE:
			var c := Vector2i(x, y)
			if not is_land(c):
				continue
			var o: int = biome[y * map.SIZE + x] if given else _side(c)
			grid[y * map.SIZE + x] = o
			_count[o] += 1
			land_cells += 1

func _load() -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/territory.json"))
	if typeof(d) != TYPE_DICTIONARY:
		push_error("bad json in data/territory.json")
		return {}
	return d

func _offsets(r: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var n := int(ceil(r))
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if x * x + y * y <= r * r + 0.01:
				out.append(Vector2i(x, y))
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var la := a.length_squared()
		var lb := b.length_squared()
		return la < lb if la != lb else (a.y < b.y if a.y != b.y else a.x < b.x))
	return out

## Which HQ's side of the river a cell is on (used only while the map brings no `biome`).
func _side(c: Vector2i) -> int:
	var best := Vector2.ZERO
	var bd := 1e9
	for p in map.river_pts:
		var dd: float = p.distance_squared_to(Vector2(c))
		if dd < bd:
			bd = dd
			best = p
	var hq: Vector2i = map.hq_cells["unbound"]
	var s: float = (c.x - c.y) - (best.x - best.y)
	return 1 if signf(s) == signf(float(hq.x - hq.y)) else 2

# ------------------------------------------------------------------ queries
func is_land(c: Vector2i) -> bool:
	return map.in_bounds(c) and not rules["neutral_terrain"].has(map.terr(c))

func owner_at(c: Vector2i) -> String:
	return NAMES[grid[c.y * map.SIZE + c.x]] if map.in_bounds(c) else ""

func share(faction: String) -> float:
	return float(_count[IDS[faction]]) / maxf(1.0, land_cells)

func is_base(bid: String) -> bool:
	var bd: Dictionary = Data.buildings.get(bid, {})
	return bool(bd.get("base", bd.has("aura")))

func footprint(bid: String, c: Vector2i) -> Array:
	var r := int(Data.buildings.get(bid, {}).get("footprint", 0))
	var out: Array = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			out.append(c + Vector2i(dx, dy))
	return out

func can_build_base(faction: String, cells: Array) -> String:
	for c in cells:
		if owner_at(c) != faction:
			return "Base buildings need your own land: convert it with a worker first"
	return ""

func can_build_field(faction: String, c: Vector2i) -> String:
	var gap := int(rules["field_gap"])
	for b in game.fac(Data.other(faction)).buildings:
		if b.alive:
			var v := _to_footprint(b, c)
			if maxi(v.x, v.y) <= gap:
				return "Too close to an enemy structure"
	return ""

## Cells between a cell and the edge of a building's footprint, per axis (0 = inside).
func _to_footprint(b: Node, c: Vector2i) -> Vector2i:
	var r := int(b.d.get("footprint", 0))
	return Vector2i(maxi(0, absi(c.x - b.cell.x) - r), maxi(0, absi(c.y - b.cell.y) - r))

## Is the cell held by a standing enemy base structure? `known` counts only those the faction has found, so that a
## refused order does not give away a hidden post.
func guarded(faction: String, c: Vector2i, known: bool = false) -> bool:
	var r := float(rules["base_guard"])
	for b in game.fac(Data.other(faction)).buildings:
		if b.alive and is_base(b.id) and Vector2(_to_footprint(b, c)).length() <= r:
			if not known or b.seen_by.get(faction, false):
				return true
	return false

## Distance to the nearest own cell that is within reach, or -1. Water in between does not count.
func reach_from(faction: String, c: Vector2i) -> float:
	var me: int = IDS[faction]
	var reach := float(rules["reach"])
	for o in _near:
		var q := c + o
		if not map.in_bounds(q) or grid[q.y * map.SIZE + q.x] != me:
			continue
		var dd := Vector2(o).length()
		if dd <= reach:
			return dd
		var n := maxi(absi(o.x), absi(o.y))
		var wet := 0
		for i in range(1, n):
			var w := Vector2i(roundi(c.x + o.x * float(i) / n), roundi(c.y + o.y * float(i) / n))
			if rules["water_terrain"].has(map.terr(w)):
				wet += 1
		if dd * (1.0 - float(wet) / n) <= reach:
			return dd
	return -1.0

## The real state of a cell (fog ignored), without the reach: "" when it can turn.
func blocked_reason(faction: String, c: Vector2i) -> String:
	if not is_land(c):
		return "Water and rock belong to nobody"
	if owner_at(c) == faction:
		return "This land is already yours"
	return "An enemy base structure holds this land: destroy it first" if guarded(faction, c) else ""

func can_convert(faction: String, c: Vector2i) -> String:
	if not is_land(c):
		return "Water and rock belong to nobody"
	if owner_at(c) == faction:
		return "This land is already yours"
	if guarded(faction, c, true):
		return "An enemy base structure holds this land: destroy it first"
	if reach_from(faction, c) < 0.0:
		return "Too far from your land"
	return ""

## The cells an order on `c` would turn, as far as the faction knows.
func convert_cells_preview(faction: String, c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if can_convert(faction, c) == "":
		for o in _disc:
			var q := c + o
			if is_land(q) and owner_at(q) != faction and not guarded(faction, q, true):
				out.append(q)
	return out

# ------------------------------------------------------------------ workers
func order_convert(u: Node, c: Vector2i) -> String:
	if u.get("worker") == null:
		return "Only a worker can convert land"
	if not u.can_take_orders() or u.underground:
		return "The worker cannot take orders now"
	var err := can_convert(u.faction, c)
	if err != "":
		return err
	var stand: Vector2i = map.nearest_passable("foot", c, 3)
	if stand.x < 0:
		return "A worker cannot stand there"
	if stand != u.cell:
		var way: Array = map.find_path("foot", u.cell, stand)
		if way.is_empty() or way[-1].distance_to(Vector2(stand)) > 2.0:
			return "No way to get there"
	u.worker.begin(c, Vector2(stand), convert_cells_preview(u.faction, c).size())
	if not workers.has(u.worker):
		workers.append(u.worker)
	return ""

func progress(u: Node) -> Dictionary:
	var w: Variant = u.get("worker")
	if w == null or not w.active():
		return {}
	return {"state": w.state, "goal": w.goal, "cell": w.cell, "cell_progress": clampf(w.spent, 0.0, 1.0), "done": w.done, "total": maxi(w.total, w.done)}

## An enemy fighter or worker on the ground next to a cell stops all work on it.
func contested(faction: String, c: Vector2i) -> bool:
	return not _enemies_near(faction, c, float(rules["contest_range"])).is_empty()

func _enemies_near(faction: String, c: Vector2i, r: float) -> Array:
	var out: Array = []
	for e in game.fac(Data.other(faction)).units:
		if e.alive and not e.is_air and not e.underground and (e.weapon != null or e.get("worker") != null) and e.gpos.distance_to(Vector2(c)) <= r:
			out.append(e.gpos)
	return out

## Work rate of one worker when several share an area: n workers together do n ^ crew_exponent.
func crew_speed(w: RefCounted) -> float:
	var n := 0
	for o in workers:
		if o == w or (o.active() and o.state == "work" and o.unit.faction == w.unit.faction and Vector2(o.goal).distance_to(Vector2(w.goal)) <= float(rules["radius"])):
			n += 1
	return pow(maxi(n, 1), float(rules["crew_exponent"]) - 1.0)

## The next cell for a worker: touching own land if possible, nearest to its goal first.
func next_cell(w: RefCounted) -> Dictionary:
	var f: String = w.unit.faction
	var near := float(rules["contest_range"])
	var foes := _enemies_near(f, w.goal, float(rules["radius"]) + near + 0.5)
	var taken := {}
	for o in workers:
		if o != w and o.active():
			taken[o.cell] = true
	var left := false
	var pressed := false
	var loose: Array[Vector2i] = []
	for o in _disc:
		var c: Vector2i = w.goal + o
		if not is_land(c) or owner_at(c) == f:
			continue
		left = true
		if taken.has(c) or guarded(f, c):
			continue
		var held := false
		for g in foes:
			held = held or g.distance_to(Vector2(c)) <= near
		if held:
			pressed = true
			continue
		if _touches(f, c):
			return {"cell": c, "state": "work"}
		loose.append(c)
	# nothing touches own land (a river in between): the cell that is closest to it
	var best := Vector2i(-1, -1)
	var bd := 1e9
	for c in loose:
		var dd := reach_from(f, c)
		if dd >= 0.0 and dd < bd:
			bd = dd
			best = c
	if best.x >= 0:
		return {"cell": best, "state": "work"}
	return {"cell": best, "state": "contested" if pressed else ("blocked" if left else "done")}

func _waits(w: RefCounted) -> bool:
	return w.auto and is_instance_valid(w.unit) and w.unit.alive and not w.unit.underground

## The closest cell on foot where a worker finds something to turn, or (-1, -1). Only cells next to own land or to water are asked, the rest
## follows from there. `shun`: goals of areas to leave out; areas of other workers and those with enemies in sight are left out too.
func closest_work(w: RefCounted, shun: Array) -> Vector2i:
	var f: String = w.unit.faction
	var a: Dictionary = rules["auto"]
	var taken: Array = shun.duplicate()
	for o in workers:
		if o != w and o.active() and o.unit.faction == f:
			taken.append(o.goal)
	var foes: Array = []
	for e in game.targets_for(f):
		if e.weapon != null and not e.is_air and game.visible_to(f, e):
			foes.append(e.gpos)
	var seen := {w.unit.cell: true}
	var open: Array[Vector2i] = [w.unit.cell]
	var i := 0
	while i < open.size():
		var c := open[i]
		i += 1
		if is_land(c) and owner_at(c) != f and (_touches(f, c) or _by_water(c)) \
				and taken.all(func(g: Vector2i) -> bool: return Vector2(g).distance_to(Vector2(c)) > float(a["apart"])) \
				and foes.all(func(g: Vector2) -> bool: return g.distance_to(Vector2(c)) > float(a["danger"])) and can_convert(f, c) == "":
			return c
		for d in map.DIRS8:
			var n: Vector2i = c + d
			if not seen.has(n) and map.passable("foot", n):
				seen[n] = true
				open.append(n)
	return Vector2i(-1, -1)

func _by_water(c: Vector2i) -> bool:
	for d in map.DIRS8:
		if map.in_bounds(c + d) and rules["water_terrain"].has(map.terr(c + d)):
			return true
	return false

func _touches(f: String, c: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if owner_at(c + Vector2i(dx, dy)) == f:
				return true
	return false

# ------------------------------------------------------------------ changes
func turn(c: Vector2i, faction: String) -> void:
	if not is_land(c) or owner_at(c) == faction:
		return
	if _pending_f != faction:
		_flush()
		_pending_f = faction
	var i: int = c.y * map.SIZE + c.x
	_count[grid[i]] -= 1
	grid[i] = IDS[faction]
	_count[grid[i]] += 1
	_pending.append(c)
	game.stat("land_" + faction)

## Hands over cells at once (probe, scenarios). Cells held by an enemy base structure stay.
func set_owner(cells: Array, faction: String) -> void:
	for c in cells:
		if not guarded(faction, c):
			turn(c, faction)
	_flush()

func tick(dt: float) -> void:
	_batch_t -= dt
	if _batch_t > 0.0:
		return
	_batch_t = float(rules["batch_time"])
	workers = workers.filter(func(w: RefCounted) -> bool: return w.active() or _waits(w))
	for w in workers:
		if not w.active():
			w.seek(float(rules["batch_time"]))
	_flush()

## Land that changed goes to the map (props, cover, paths), then to the visible world, then to everyone else.
func _flush() -> void:
	if _pending.is_empty():
		return
	var cells := _pending
	var f := _pending_f
	_pending = []
	var change: Variant = map.call("convert_cells", cells, f) if map.has_method("convert_cells") else null
	if not change is Dictionary:
		change = {}
	if map.world != null and map.world.has_method("set_biome"):
		map.world.call("set_biome", cells, f, change.get("added", []), change.get("removed", []), change.get("craters", []))
	version += 1
	converted.emit(cells, f)
