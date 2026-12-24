extends RefCounted
## Defences nobody has to build (docs/DESIGN.md, points 17, 22, 23): the ring both HQs start with, and what grows round a finished building
## step by step: walls, foxholes, a turret, a gun. Growing is free; it stops while the place is under attack or cut off, and lost pieces come
## back one at a time in quiet times. Areas that meet share one outline. Numbers and layouts: data/fortify.json.

const Cover = preload("res://scripts/units/cover.gd")
const CLASSES := ["walk", "wheeled", "tracked"]      # who must still get through after a piece is set
const WINDOW := 7                                    # cells within which the way round it must be found

var game: Node
var map: Node3D
var cfg := {}
var on := true
var areas := {}               # building -> area {b, plan, f, dir, age, step, pieces, next_t, why}
var home := {"unbound": [], "concord": []}      # pieces of the starting defences
var dug := {"unbound": [], "concord": []}       # cells of grown foxholes
var _t := 0.0

func _init(g: Node) -> void:
	game = g
	map = g.map
	cfg = JSON.parse_string(FileAccess.get_file_as_string("res://data/fortify.json"))
	# staged checks keep their bare ground, unless they ask for the defences
	var staged: bool = game.args.has("probe") and not ["fort", "map", "ecorace"].has(game.args["probe"])
	on = not game.args.has("bare") and (game.args.has("fort") or not (staged or game.args.has("uicheck")))

# ------------------------------------------------------------------ the HQs
func setup() -> void:
	if on:
		_homes()

## The start: one line of heavy walls round each HQ, from map edge to map edge, with a gate where a road crosses it. Both sides follow the same
## rules on their own ground; where hills stand in the line they are the wall.
func _homes() -> void:
	var h: Dictionary = cfg["home"]
	var plan := {}
	for f in home:
		plan[f] = _line(f)
	for f in home:
		var s: int = 1 if f == "unbound" else -1          # both are seen as if from the Unbound corner: enemies come from the top right
		var hq: Vector2i = map.hq_cells[f]
		var gates: Array = plan[f]["gates"]
		var kinds: Array = h["beside_gate"][f]
		for i in gates.size():
			var g: Dictionary = gates[i]
			for k in 2:
				if i * 2 + k >= kinds.size():
					break
				var end: Vector2i = g["ends"][k]
				var c := _near(Vector2(end) - g["out"] * 1.2 + (Vector2(g["at"]) - Vector2(end)).normalized() * 0.8, func(o: Vector2i) -> bool: return _ring(o) <= _ring(end) and not plan[f]["cells"].has(o) and not _hidden(hq + o * s) and why_not(f, hq + o * s, true) == "", 3)
				if c.x < 90:
					_add(f, kinds[i * 2 + k], hq + c * s, g["out"] * s)
		for o in plan[f]["walls"]:
			if why_not(f, hq + o * s, true) == "":
				_add(f, "wall", hq + o * s, Vector2.ZERO)
				home[f][-1]["ent"].set_tier(int(h["tier"]), cfg["tier"][str(int(h["tier"]))])
		for g in gates:
			# before the gate, off the road: a plain barricade and a foxhole
			var side: Vector2 = g["out"].orthogonal()
			for k in [1.0, -1.0]:
				var at: Vector2 = Vector2(g["at"]) + g["out"] * float(h["in_front"]) + side * k * 2.2
				var c := _near(at, func(o: Vector2i) -> bool: return why_not(f, hq + o * s, true) == "", 1)
				if c.x >= 90:
					continue
				_add(f, "wall" if k > 0.0 else "hole", hq + c * s, Vector2.ZERO)
				if k > 0.0:
					var c2 := c + Vector2i(side.round())
					if why_not(f, hq + c2 * s, true) == "":
						_add(f, "wall", hq + c2 * s, Vector2.ZERO)
					g["next"] = [c2 + Vector2i(side.round()), Vector2i(side.round())]
	# as many walls for both: whose line is shorter gets longer barricades before the gates
	for i in 12:
		var n := {}
		for f in home:
			n[f] = home[f].filter(func(p: Dictionary) -> bool: return p["kind"] == "wall").size()
		if n["unbound"] == n["concord"]:
			break
		var poor: String = "unbound" if n["unbound"] < n["concord"] else "concord"
		var s: int = 1 if poor == "unbound" else -1
		var g: Dictionary = plan[poor]["gates"][i % plan[poor]["gates"].size()]
		if g.has("next"):
			var c: Vector2i = map.hq_cells[poor] + g["next"][0] * s
			if why_not(poor, c, true) == "":
				_add(poor, "wall", c, Vector2.ZERO)
			g["next"][0] += g["next"][1]
	for f in home:
		_camp(f)

func _add(f: String, kind: String, c: Vector2i, dir: Vector2) -> void:
	home[f].append({"kind": kind, "cell": c, "ent": _put(f, kind, c, dir)})
	if home[f][-1]["ent"] != null:
		home[f][-1]["ent"].at_home = true

## How far out a place is in the corner of the map, the HQ at 0 (offsets as seen from the Unbound corner).
func _ring(o: Vector2i) -> int:
	return maxi(o.x, -o.y)

## {cells, walls, gates}: the cheapest way from the left edge to the bottom edge about `wall_ring` cells out. Hills cost least (they are wall already),
## stones and other things nobody can build on most. gates = [{at, ends, out}].
func _line(f: String) -> Dictionary:
	var h: Dictionary = cfg["home"]
	var s: int = 1 if f == "unbound" else -1
	var hq: Vector2i = map.hq_cells[f]
	var r := int(h["wall_ring"])
	var slack := int(h["slack"])
	var cost := {}
	for y in range(-r - slack, 20):
		for x in range(-20, r + slack + 1):
			var o := Vector2i(x, y)
			var c := hq + o * s
			if absi(_ring(o) - r) > slack or not map.in_bounds(c):
				continue
			var w := 1.0 + 0.35 * absi(_ring(o) - r)
			if map.terr(c) == "mountain":
				w = 0.5
			elif map.terr(c) != "road" and why_not(f, c, true, false) != "":
				w = 5.0
			cost[o] = w
	var dist := {}
	var from := {}
	var open: Array = []
	for o in cost:
		if not map.in_bounds(hq + (o + Vector2i(-1, 0)) * s):
			dist[o] = cost[o]
			open.append(o)
	var last := Vector2i(99, 99)
	while not open.is_empty():
		var o: Vector2i = open[0]
		for q in open:
			if dist[q] < dist[o]:
				o = q
		open.erase(o)
		if not map.in_bounds(hq + (o + Vector2i(0, 1)) * s):
			last = o
			break
		for d in map.DIRS8:
			var n: Vector2i = o + d
			if cost.has(n):
				var nd: float = dist[o] + cost[n] * (1.3 if d.x != 0 and d.y != 0 else 1.0)
				if nd < dist.get(n, 1e9):
					dist[n] = nd
					from[n] = o
					if not open.has(n):
						open.append(n)
	var cells: Array = []
	while last.x < 90:
		cells.push_front(last)
		last = from.get(last, Vector2i(99, 99))
	var near_road := func(o: Vector2i) -> bool:
		for y in [-1, 0, 1]:
			for x in [-1, 0, 1]:
				var c := hq + (o + Vector2i(x, y)) * s
				if Vector2(x, y).length() <= float(h["gate"]) and map.in_bounds(c) and map.terr(c) == "road":
					return true
		return false
	var walls: Array = []
	var gates: Array = []
	var gap: Array = []
	for i in cells.size():
		if near_road.call(cells[i]):
			gap.append(i)
			continue
		if not gap.is_empty() and gap[0] > 0:
			var mid := Vector2.ZERO
			for k in gap:
				mid += Vector2(cells[k]) / gap.size()
			var along := Vector2(cells[i] - cells[gap[0] - 1]).normalized()
			gates.append({"at": Vector2i(mid.round()), "ends": [cells[gap[0] - 1], cells[i]], "out": along.rotated(-PI / 2)})
		gap = []
		if map.terr(hq + cells[i] * s) != "mountain":
			walls.append(cells[i])
	return {"cells": cells, "walls": walls, "gates": gates}

## Would a hill stand between this cell and the camera, which looks from the south-east?
func _hidden(c: Vector2i) -> bool:
	for k in range(1, 5):
		for side in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1)]:
			var q: Vector2i = c + Vector2i(k, k) + side
			if map.in_bounds(q) and (map.terr(q) == "mountain" and k <= 3 or map.lvl(q) - map.lvl(c) >= k):
				return true
	return false

## Crates, boards and nets in the yard, close to the HQ where no farm finds room. Only to look at.
func _camp(f: String) -> void:
	if map.world == null or not game.visuals:
		return
	var left := int(cfg["home"]["camps"])
	for p in cfg["home"]["camp"]:
		var at: Vector2 = Vector2(map.hq_cells[f]) + Vector2(p[0], p[1]) * 1.15
		if left <= 0 or map.terr(map.cell_of(at)) == "road" or _hidden(map.cell_of(at)) or home[f].any(func(q: Dictionary) -> bool: return Vector2(q["cell"]).distance_to(at) < 1.6):
			continue
		left -= 1
		var g: Node3D = load("res://scripts/world/growth.gd").new()
		game.units_layer.add_child(g)
		g.position = map.g2s(at)
		g.setup(map.world, "ub_post" if f == "unbound" else "cc_post")
		g.set_step(int(p[2]))

func _at(dir: Vector2, deg: float, r: float) -> Vector2:
	return dir.rotated(deg_to_rad(deg)) * r

## Cells of an arc on the ring, one beside the other, relative to its centre.
func _arc(dir: Vector2, arc: Array, r: float) -> Array:
	var out: Array = []
	for i in 41:
		var c := Vector2i(_at(dir, lerpf(arc[0], arc[1], i / 40.0), r).round())
		if not out.has(c):
			out.append(c)
	return out

## The accepted offset nearest to `at` within `r` cells, or (99, 99).
func _near(at: Vector2, good: Callable, r: int) -> Vector2i:
	var c := Vector2i(at.round())
	var list: Array = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			list.append(c + Vector2i(dx, dy))
	list.sort_custom(func(p: Vector2i, q: Vector2i) -> bool:
		var dp := Vector2(p).distance_squared_to(at)
		var dq := Vector2(q).distance_squared_to(at)
		return dp < dq if not is_equal_approx(dp, dq) else (p.x < q.x if p.x != q.x else p.y < q.y))
	for o in list:
		if good.call(o):
			return o
	return Vector2i(99, 99)

# ------------------------------------------------------------------ setting pieces
func id_of(f: String, kind: String) -> String:
	if kind == "wall":
		return str(Data.factions[f]["barricade"])
	return ("ub_" if f == "unbound" else "cc_") + ("gun" if kind == "gun" else "turret")

func _put(f: String, kind: String, c: Vector2i, dir: Vector2) -> Variant:
	if kind == "hole":
		map.set_feature(c, map.F_FOXHOLE)
		return null
	var b: Node = game.spawn_building(id_of(f, kind), f, c, true)
	b.grown = true
	if b.is_gun:
		game.guns.add(b, dir)
	elif b.is_turret:
		if b.model != null and b.model.has_method("set_look"):
			b.model.call("set_look", dir)
		b.aim(dir)
	return b

## Why nothing grows on `c` for `f` ("" when it can). Stricter than for the player's own buildings: it must never be in anybody's way.
## `start`: for the ring at the HQ, which may reach beyond its land. `way`: ask too whether it would cut one off.
func why_not(f: String, c: Vector2i, start: bool = false, way: bool = true) -> String:
	if not map.in_bounds(c) or not map.buildable(c) or map.terr(c) == "road" or map.feature[map.idx(c)] != 0:
		return "ground"
	if not map.passable("walk", c):
		return "ground"
	for p in map.cover_near(Vector2(c), 0.45):
		if p["kind"] != "tree":
			return "prop"
	if not start and game.can_build_field(f, c) != "":
		return "land"
	for e in game.tunnels.entrances:
		if e.alive and maxi(absi(e.cell.x - c.x), absi(e.cell.y - c.y)) <= 1:
			return "tunnel"
	for e in game.entities:
		if not e.alive or e.is_air or e.underground:
			continue
		if not e.is_building:
			if e.gpos.distance_to(Vector2(c)) < 0.95:
				return "unit"
		elif not e.is_barricade:
			var gap: int = int(e.d.get("footprint", 0)) + ((1 if start else 2) if e.is_hq or e.is_post else (0 if e.is_turret else 1))      # room for those who are trained there
			if maxi(absi(e.cell.x - c.x), absi(e.cell.y - c.y)) <= gap:
				return "building"
	return "" if not way or _stays_open(c, 14 if start else WINDOW) else "way"

## With `c` closed, can everybody who gets from one side of it to the other now still do so close by?
func _stays_open(c: Vector2i, window: int) -> bool:
	for cls in CLASSES:
		var sides: Array[Vector2i] = []
		for i in range(0, 8, 2):
			if map.passable(cls, c + map.DIRS8[i]):
				sides.append(c + map.DIRS8[i])
		if sides.size() < 2:
			continue
		var seen := {sides[0]: true, c: true}
		var open: Array[Vector2i] = [sides[0]]
		while not open.is_empty():
			var q: Vector2i = open.pop_back()
			for i in range(0, 8, 2):
				var n: Vector2i = q + map.DIRS8[i]
				if not seen.has(n) and maxi(absi(n.x - c.x), absi(n.y - c.y)) <= window and map.passable(cls, n):
					seen[n] = true
					open.append(n)
		if not sides.all(func(s: Vector2i) -> bool: return seen.has(s)):
			return false
	return true

# ------------------------------------------------------------------ growing
func plan_of(b: Node) -> Dictionary:
	return cfg["plans"].get(cfg["types"].get(b.id, ""), {})

func tick(dt: float) -> void:
	_t += dt
	if _t < 1.0 or not on:
		return
	var step := _t
	_t = 0.0
	for f in game.factions:
		for b in game.fac(f).buildings:
			if not areas.has(b.eid) and b.alive and b.build_left <= 0.0 and not plan_of(b).is_empty():
				_begin(b)
	for k in areas.keys():
		var a: Dictionary = areas[k]
		if not is_instance_valid(a["b"]) or not a["b"].alive:
			_fall(a)
			areas.erase(k)
		else:
			_grow(a, step)

func _begin(b: Node) -> void:
	var foe := Vector2(map.hq_cells[Data.other(b.faction)])
	var a := {"b": b, "g": b.gpos, "f": b.faction, "plan": plan_of(b), "dir": (foe - b.gpos).normalized(), "age": 0.0, "step": 0, "pieces": [], "next_t": 0.0, "why": ""}
	areas[b.eid] = a
	# grown walls that now stand in the middle of the common area go, whoever they came from
	for c in map.blocked.keys():
		if gives_way(b.faction, c) and not map.blocked[c].at_home and Vector2(c).distance_to(a["g"]) < float(a["plan"]["wall_ring"]) - 0.6:
			_take_away(map.blocked[c])

## A grown wall of one's own, the line round the HQ too, makes room for a farm or datacenter, which then closes the gap itself.
func gives_way(f: String, c: Vector2i) -> bool:
	return map.blocked.has(c) and map.blocked[c].faction == f and map.blocked[c].get("grown") == true

func make_room(f: String, cells: Array) -> void:
	for c in cells:
		if gives_way(f, c):
			_take_away(map.blocked[c])

func _take_away(w: Node) -> void:
	w.alive = false
	game.fac(w.faction).buildings.erase(w)
	map.set_block(w.cell, null)
	if game.controller != null:
		game.controller.forget(w)
	game.remove_silent(w)

## Is the piece standing?
func _held(p: Dictionary) -> bool:
	if p["kind"] == "hole":
		return p["cell"].x >= 0
	return p["ent"] != null and is_instance_valid(p["ent"]) and p["ent"].alive

## Why it does not grow now, for the player ("" when it does).
func _pause(a: Dictionary) -> String:
	var b: Node = a["b"]
	if not b.active:
		return "cut off"
	var last: float = b.last_combat
	for p in a["pieces"]:
		if p["ent"] != null and _held(p):
			last = maxf(last, p["ent"].last_combat)
	return "under attack" if game.time - last < float(cfg["calm"]) else ""

func _grow(a: Dictionary, dt: float) -> void:
	for p in a["pieces"]:
		if p["ent"] != null and not _held(p):
			p["ent"] = null
			p["cell"] = Vector2i(-1, -1)
			p["wait"] = game.time + float(cfg["regrow"])
	a["why"] = _pause(a)
	if a["why"] != "":
		return
	a["age"] += dt
	var steps: Array = a["plan"]["steps"]
	while a["step"] < steps.size() and a["age"] >= float(steps[a["step"]]["at"]):
		_plan_step(a, steps[a["step"]])
		a["step"] += 1
		_show_step(a)
	var tier := 1
	for i in a["step"]:
		tier = maxi(tier, int(steps[i].get("tier", 1)))
	for p in a["pieces"]:
		if p["ent"] != null:
			p["ent"].hp = minf(p["ent"].max_hp, p["ent"].hp + p["ent"].max_hp * float(cfg["mend"]) * dt)
	if game.time < a["next_t"]:
		return
	for p in a["pieces"]:
		if _held(p):
			if p["ent"] != null and p["ent"].tier < tier:
				p["ent"].set_tier(tier, cfg["tier"][str(tier)])
				a["next_t"] = game.time + float(cfg["place_every"])
				return
		elif game.time >= p["wait"] and game.time >= p["again"]:
			if _try(a, p):
				a["next_t"] = game.time + float(cfg["place_every" if p["wait"] <= 0.0 else "regrow"])
				return
			p["again"] = game.time + 5.0      # no room now

func _show_step(a: Dictionary) -> void:
	var m: Variant = a["b"].model
	if m != null and m.has_method("set_growth"):
		m.call("set_growth", a["step"])

func _plan_step(a: Dictionary, s: Dictionary) -> void:
	var c: Vector2i = map.cell_of(a["g"])
	for arc in s.get("walls", []):
		for o in _arc(a["dir"], arc, float(a["plan"]["wall_ring"])):
			_want(a, "wall", Vector2(c + o))
	for kind in [["holes", "hole"], ["auto", "auto"], ["gun", "gun"], ["light", str(cfg["light"][a["f"]])]]:
		for at in s.get(kind[0], []):
			_want(a, kind[1], a["g"] + _at(a["dir"], at[0], at[1]))

func _want(a: Dictionary, kind: String, at: Vector2) -> void:
	a["pieces"].append({"kind": kind, "at": at, "cell": Vector2i(-1, -1), "ent": null, "wait": 0.0, "again": 0.0})

## Sets one piece where it belongs or close to it. False when there is no place for it now.
func _try(a: Dictionary, p: Dictionary) -> bool:
	var f: String = a["f"]
	var kind: String = p["kind"]
	if kind == "wall":
		var c: Vector2i = map.cell_of(p["at"])
		if _inside_other(a, p["at"]):
			return false
		if map.blocked.has(c) and map.blocked[c].faction == f:
			p["ent"] = map.blocked[c]         # somebody's line runs here already
			p["cell"] = c
			return false
		if _count(f, "walls") >= int(cfg["limits"]["walls"]) or why_not(f, c) != "":
			return false
		p["cell"] = c
		p["ent"] = _put(f, kind, c, a["dir"])
		return true
	if kind != "hole":
		var old: Variant = _left_over(a, id_of(f, kind))
		if old != null:
			if kind == "auto":
				old.passive = false
				old.set_anim("idle")
				if not game.fac(f).buildings.has(old):
					game.fac(f).buildings.append(old)
			p["ent"] = old
			p["cell"] = old.cell
			return true
	if _count(f, "holes" if kind == "hole" else "guns") >= int(cfg["limits"]["holes" if kind == "hole" else "guns"]):
		return false
	var walls: Array = a["pieces"].filter(func(q: Dictionary) -> bool: return q["kind"] == "wall").map(func(q: Dictionary) -> Vector2i: return map.cell_of(q["at"]))
	var c := _near(p["at"], func(q: Vector2i) -> bool: return not walls.has(q) and why_not(f, q) == "", 2)
	if c.x >= 90:
		return false
	p["cell"] = c
	p["ent"] = _put(f, kind, c, a["dir"])
	if kind == "hole":
		dug[f].append(c)
	return true

## Inside the ground of another own area: the outline runs round both.
func _inside_other(a: Dictionary, g: Vector2) -> bool:
	if g.distance_to(Vector2(map.hq_cells[a["f"]])) < float(cfg["home"]["wall_ring"]) - 0.6:
		return true
	for o in areas.values():
		if o != a and o["f"] == a["f"] and g.distance_to(o["g"]) < float(o["plan"]["wall_ring"]) - 0.6:
			return true
	return false

## Grown pieces of a side by what limits them, those of fallen buildings too; the ring of the HQ is not counted.
func _count(f: String, what: String) -> int:
	if what == "holes":
		dug[f] = dug[f].filter(func(c: Vector2i) -> bool: return map.feature[map.idx(c)] == map.F_FOXHOLE)
		return dug[f].size()
	var n := 0
	for e in game.entities:
		if e.is_building and e.alive and e.grown and not e.at_home and e.faction == f and (e.is_barricade if what == "walls" else e.is_turret):
			n += 1
	return n

## The building is gone: its turrets fall silent, walls and holes stay as field works.
func _fall(a: Dictionary) -> void:
	for p in a["pieces"]:
		if p["ent"] != null and _held(p) and p["kind"] == "auto":
			var t: Node = p["ent"]
			t.passive = true
			t.set_anim("inactive")
			game.fac(a["f"]).buildings.erase(t)

## A turret or gun a fallen building left in this area, which nobody else keeps.
func _left_over(a: Dictionary, id: String) -> Variant:
	for e in game.entities:
		if e.alive and e.is_building and e.is_turret and e.id == id and e.faction == a["f"] and e.gpos.distance_to(a["g"]) <= float(a["plan"]["wall_ring"]) + 2.0:
			var kept := func(p: Dictionary) -> bool: return p["ent"] != null and is_instance_valid(p["ent"]) and p["ent"] == e
			if not e.at_home and not areas.values().any(func(o: Dictionary) -> bool: return o["pieces"].any(kept)):
				return e
	return null

# ------------------------------------------------------------------ for the player
## Which side of a post is fortified first. What stands stays; as many pieces as are still missing go to the new side.
func face(b: Node, g: Vector2) -> void:
	if not areas.has(b.eid) and b.alive and not plan_of(b).is_empty():
		_begin(b)
	var a: Variant = areas.get(b.eid)
	if a == null or g.distance_to(b.gpos) < 0.5:
		return
	a["dir"] = (g - b.gpos).normalized()
	var old: Array = a["pieces"]
	var room := {}
	for p in old:
		room[p["kind"]] = int(room.get(p["kind"], 0)) + (0 if _held(p) else 1)
	a["pieces"] = []
	for i in a["step"]:
		_plan_step(a, a["plan"]["steps"][i])
	var fresh: Array = a["pieces"]
	a["pieces"] = old.filter(func(p: Dictionary) -> bool: return _held(p))
	for p in fresh:
		if room.get(p["kind"], 0) > 0 and not a["pieces"].any(func(q: Dictionary) -> bool: return Vector2(q["cell"]).distance_to(p["at"]) < 0.7):
			room[p["kind"]] -= 1
			a["pieces"].append(p)

## {step, steps, name, next, left, why} for a building that grows, else {}. left = s to the next step, -1 when all are done.
func info(b: Node) -> Dictionary:
	var a: Variant = areas.get(b.eid)
	if a == null:
		return {}
	var steps: Array = a["plan"]["steps"]
	var n: int = a["step"]
	var more := n < steps.size()
	return {"step": n, "steps": steps.size(), "name": str(steps[n - 1]["name"]) if n > 0 else "", "next": str(steps[n]["name"]) if more else "",
		"left": maxf(0.0, float(steps[n]["at"]) - a["age"]) if more else -1.0, "why": a["why"]}
