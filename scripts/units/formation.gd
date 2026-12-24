extends RefCounted
## Which man of a squad stands where, inside the fixed circle the squad holds (Squad.area). Every man takes the cover closest to
## himself; is that taken, the next closest, never outside the circle. Between places about equally close the stronger one wins. Of a barricade
## line only the part inside counts, and its places are spread evenly. Ways do not cross. Used on arrival and, in quiet times,
## whenever the cover near the squad, its size or the danger changes (Squad._tick_places). In a fight each man decides by himself (brain.gd).
##
## A place: {g: where, look: a point to face, low: kneel there, v: share of the fire it stops, lean: drawn this much closer to the barricade}.

const Cover = preload("res://scripts/units/cover.gd")

## One place, or null, for each man; `from`: where each man is, or will be when he arrives. `g`, `r`: the circle. `own`: the men themselves.
## `foe`: {g: where the danger is, known: seen or remembered (not just the enemy HQ)}.
static func places(game: Node, faction: String, g: Vector2, r: float, from: Array, foe: Dictionary, own: Array) -> Array:
	var map: Node3D = game.map
	var out: Array = []
	out.resize(from.size())
	if from.is_empty():
		return out
	var hub: Vector2i = map.nearest_passable("foot", map.cell_of(g))
	var free := func(p: Dictionary) -> bool: return p["g"].distance_to(g) <= r and not Cover.taken(game, faction, p["g"], own)
	var lines := _lines(map, g, r, foe)
	var ref := _ref(lines, g)
	var all: Array = _holes(map, g, r, foe["g"]).filter(func(p: Dictionary) -> bool: return free.call(p) and not cross(map, ref, p["g"]))
	for ln in lines:
		all.append_array(_spread(ln["places"].filter(free), from.size(), g))
	for list in [_walls(map, g, r, foe["g"]), Cover.spots(map, g, foe["g"], r)]:
		for p in list:
			if not p.has("look"):
				p = {"g": p["g"], "look": foe["g"], "low": not map.is_dug(map.cell_of(p["g"])), "v": p["v"]}
			if free.call(p) and not cross(map, ref, p["g"]) and all.all(func(o: Dictionary) -> bool: return o["g"].distance_to(p["g"]) >= 0.5):
				all.append(p)
	var worth := float(Cover.rules()["strength_worth"])
	var cost := func(i: int, k: int) -> float: return from[i].distance_to(all[k]["g"]) - worth * clampf((float(all[k]["v"]) - 0.35) / 0.1, 0.0, 1.0)
	var pairs: Array = []
	for i in from.size():
		for k in all.size():
			pairs.append([cost.call(i, k), i, k])
	pairs.sort()
	var who: Array = []
	who.resize(from.size())
	who.fill(-1)
	var used := {}
	for p in pairs:
		if who[p[1]] >= 0 or used.has(p[2]):
			continue
		used[p[2]] = true
		if Cover.reachable(map, "foot", hub, all[p[2]]["g"], int(r * 2.0) + 4):
			who[p[1]] = p[2]
	_uncross(who, func(i: int, k: int) -> float: return 0.0 if k < 0 else from[i].distance_squared_to(all[k]["g"]))
	for i in from.size():
		if who[i] >= 0:
			out[i] = all[who[i]]
	return out

static func _holes(map: Node3D, g: Vector2, rad: float, foe: Vector2) -> Array:
	var out: Array = []
	var r := int(ceil(rad)) + 1
	var gc: Vector2i = map.cell_of(g)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := gc + Vector2i(dx, dy)
			if not map.in_bounds(c) or not map.is_dug(c) or not map.passable("foot", c) or Vector2(c).distance_to(g) > rad:
				continue
			if map.feature[map.idx(c)] == map.F_FOXHOLE:
				out.append({"g": Vector2(c), "look": foe, "low": false, "v": 0.45})
			else:
				for s in [-0.27, 0.27]:
					out.append({"g": Vector2(c) + Vector2(s, s), "look": foe, "low": false, "v": 0.45})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["g"].distance_squared_to(g) < b["g"].distance_squared_to(g))
	return out

# ------------------------------------------------------------------ barricade lines
## The barricade lines within reach, nearest first: {d: distance, places: [place with "t", its position along the line]}.
static func _lines(map: Node3D, g: Vector2, rad: float, foe: Dictionary) -> Array:
	var cells := {}
	var r := int(ceil(rad)) + 1
	var gc: Vector2i = map.cell_of(g)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := gc + Vector2i(dx, dy)
			if map.blocked.has(c) and Vector2(c).distance_to(g) <= rad + 1.0:
				cells[c] = true
	var out: Array = []
	while not cells.is_empty():
		var todo: Array = [cells.keys()[0]]
		cells.erase(todo[0])
		var line: Array = []
		while not todo.is_empty():
			var c: Vector2i = todo.pop_back()
			line.append(c)
			for d: Vector2i in map.DIRS8:
				if cells.has(c + d):
					cells.erase(c + d)
					todo.append(c + d)
		out.append(_line(map, line, g, foe))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["d"] < b["d"])
	return out

## A point on the side of the barricades where the squad stands: `g`, or the place at the nearest line closest to it.
static func _ref(lines: Array, g: Vector2) -> Vector2:
	for ln in lines:
		var best: Variant = null
		for p in ln["places"]:
			if best == null or p["g"].distance_to(g) < best.distance_to(g):
				best = p["g"]
		if best != null:
			return best
	return g

static func side(map: Node3D, g: Vector2, rad: float, foe: Dictionary) -> Vector2:
	return g if map.blocked.is_empty() else _ref(_lines(map, g, rad, foe), g)

## True when a barricade lies between the two points.
static func cross(map: Node3D, a: Vector2, b: Vector2) -> bool:
	if map.blocked.is_empty():
		return false
	var lo := Vector2i(a.min(b).floor()) - Vector2i.ONE
	var hi := Vector2i(a.max(b).ceil()) + Vector2i.ONE
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var c := Vector2i(x, y)
			if not map.blocked.has(c):
				continue
			if Geometry2D.get_closest_point_to_segment(Vector2(c), a, b).distance_to(Vector2(c)) < 0.25:
				return true
			for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 1)]:
				if map.blocked.has(c + d) and Geometry2D.segment_intersects_segment(a, b, Vector2(c), Vector2(c + d)) != null:
					return true
	return false

static func _axis(cells: Array) -> Vector2:
	var m := Vector2.ZERO
	for c in cells:
		m += Vector2(c)
	m /= cells.size()
	var xx := 0.0
	var yy := 0.0
	var xy := 0.0
	for c in cells:
		var v := Vector2(c) - m
		xx += v.x * v.x
		yy += v.y * v.y
		xy += v.x * v.y
	return Vector2.from_angle(0.5 * atan2(2.0 * xy, xx - yy))

static func _line(map: Node3D, line: Array, g: Vector2, foe: Dictionary) -> Dictionary:
	var mid := Vector2.ZERO
	var near := 1e9
	for c in line:
		mid += Vector2(c) / line.size()
		near = minf(near, Vector2(c).distance_to(g))
	var to_foe: Vector2 = (foe["g"] - mid).normalized()
	var axis: Vector2 = _axis(line) if line.size() > 1 else to_foe.orthogonal()
	# the side to stand on: away from an enemy seen or remembered; else the side the squad was sent to, wherever the enemy's HQ lies; sent
	# onto the line itself, the side away from that HQ
	var front := axis.orthogonal()
	var facing := front.dot(to_foe)
	var piece: Vector2 = Vector2(line[0])
	for c in line:
		if Vector2(c).distance_to(g) < piece.distance_to(g):
			piece = Vector2(c)
	if not foe["known"] and absf((g - piece).dot(front)) > 0.3:
		facing = -(g - piece).dot(front)
	if facing < 0.0:
		front = -front
	var marks: Array = line.map(func(c: Vector2i) -> Vector2: return Vector2(c))
	if line.size() == 1:              # two men behind a single piece
		marks = [Vector2(line[0]) - axis * 0.27, Vector2(line[0]) + axis * 0.27]
	for c: Vector2i in line:
		for d: Vector2i in map.DIRS8:
			if (d.x > 0 or (d.x == 0 and d.y > 0)) and line.has(c + d):
				marks.append(Vector2(c) + Vector2(d) * 0.5)
	var out: Array = []
	for m: Vector2 in marks:
		# a bent line has its own front at every piece
		var here: Array = line.filter(func(c: Vector2i) -> bool: return Vector2(c).distance_to(m) < 1.6)
		var f := front
		if here.size() > 1 and line.size() > 2:
			f = _axis(here).orthogonal()
			if f.dot(front) < 0.0:
				f = -f
		for dist in [0.35, 0.45, 0.55, 0.65, 0.75, 0.85]:
			var p: Vector2 = m - f * dist
			if not map.passable("foot", map.cell_of(p)):
				continue
			p -= f * 0.03
			if map.passable("foot", map.cell_of(p)) and Cover.mult_at(map, p + f * 8.0, p) < 0.75 and not _in_prop(map, p):
				out.append({"g": p, "look": p + f * 8.0, "low": true, "v": 0.5, "t": m.dot(axis), "lean": f * maxf(0.0, dist + 0.03 - float(Data.rules["cover"]["wall_gap"]))})
			break
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["t"] < b["t"])
	return {"d": near, "places": out}

## `n` of the places along a line, as evenly as it allows, at most 1.5 cells apart, centred on the point the squad was sent to.
static func _spread(free: Array, n: int, g: Vector2) -> Array:
	var out: Array = []
	if free.is_empty() or n <= 0:
		return out
	var a: float = free[0]["t"]
	var b: float = free[-1]["t"]
	var at: Dictionary = free[0]
	for p in free:
		if p["g"].distance_to(g) < at["g"].distance_to(g):
			at = p
	var gap := minf((b - a) / maxf(1.0, n - 1.0), 1.5)
	var half := gap * (n - 1) * 0.5
	var from := clampf(float(at["t"]), a + half, maxf(a + half, b - half)) - half
	var left := free.duplicate()
	for i in n:
		var best: Variant = null
		for p in left:
			if best == null or absf(p["t"] - from - gap * i) < absf(best["t"] - from - gap * i):
				best = p
		if best == null:
			break
		out.append(best)
		left = left.filter(func(p: Dictionary) -> bool: return p["g"].distance_to(best["g"]) >= 0.45)
	# where rocks or gaps took places away: the inner men move to the middle between their neighbours
	for rounds in 3:
		for i in range(1, out.size() - 1):
			var want: float = (float(out[i - 1]["t"]) + float(out[i + 1]["t"])) * 0.5
			for p in free:
				if absf(p["t"] - want) < absf(out[i]["t"] - want) - 0.05 and p["g"].distance_to(out[i - 1]["g"]) >= 0.45 and p["g"].distance_to(out[i + 1]["g"]) >= 0.45:
					out[i] = p
	return out

static func _in_prop(map: Node3D, p: Vector2) -> bool:
	for ob in map.cover_near(p, 0.1):
		if ob["pos"].distance_to(p) < float(ob["radius"]) + 0.1:
			return true
	return false

# ------------------------------------------------------------------ walls
static func _walls(map: Node3D, g: Vector2, far: float, foe: Vector2) -> Array:
	var raw: Array = []
	for ob in map.cover_near(g, far):
		if ob["kind"] == "ruin":
			var away: Vector2 = (ob["pos"] - foe).normalized()
			for a in [-0.25, 0.25, -0.78, 0.78]:
				raw.append(ob["pos"] + away.rotated(a) * (float(ob["radius"]) + 0.26))
	var r := int(ceil(far))
	var gc: Vector2i = map.cell_of(g)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := gc + Vector2i(dx, dy)
			if not map.solid.has(c):
				continue
			var back: Vector2 = (Vector2(c) - foe).normalized()
			for dist in [0.6, 0.75, 0.9]:
				if map.passable("foot", map.cell_of(Vector2(c) + back * dist)):
					raw.append(Vector2(c) + back * dist)
					break
	var out: Array = []
	for p: Vector2 in raw:
		if p.distance_to(g) <= far and map.passable("foot", map.cell_of(p)) and not _in_prop(map, p) and Cover.mult_at(map, foe, p) < 0.75:
			out.append({"g": p, "look": foe, "low": true, "v": 0.5})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["g"].distance_squared_to(g) < b["g"].distance_squared_to(g))
	return out

# ------------------------------------------------------------------ who goes where
## Shares `spots` among men standing at `men` (points, as many of each) so that the ways are short: for each man the index of his spot.
static func share(men: Array, spots: Array) -> Array:
	var who: Array = range(men.size())
	_uncross(who, func(i: int, k: int) -> float: return men[i].distance_squared_to(spots[k]))
	return who

## Swaps places while that makes the squares of the ways smaller, which also keeps them from crossing.
static func _uncross(who: Array, cost: Callable) -> void:
	for rounds in 12:
		var better := false
		for i in who.size():
			for j in range(i + 1, who.size()):
				if cost.call(i, who[j]) + cost.call(j, who[i]) < cost.call(i, who[i]) + cost.call(j, who[j]) - 0.01:
					var k: int = who[i]
					who[i] = who[j]
					who[j] = k
					better = true
		if not better:
			break

## A number that changes when holes, barricades or walls in or near the circle appear or go.
static func signature(map: Node3D, g: Vector2, rad: float) -> int:
	var h := 17
	var r := int(ceil(rad)) + 1
	var gc: Vector2i = map.cell_of(g)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := gc + Vector2i(dx, dy)
			if not map.in_bounds(c):
				continue
			var k := int(map.feature[map.idx(c)]) + (8 if map.blocked.has(c) else 0) + (16 if map.solid.has(c) else 0)
			h = (h * 31 + k) & 0x3fffffff
	return h
