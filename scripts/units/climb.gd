extends RefCounted
## People on foot climb over barricades, their own and the enemy's (docs/DESIGN.md, evening revision, point 13). Vehicles never do.
## The way is planned in GameMap.find_path: for "foot" a barricade's cell can be crossed at a price, but it is never a place to stand in.
## For steps a man decides himself (Unit.shift_to, chasing) the class is "walk", which goes round: only orders lead over a line.
##
## `plan` looks for the first line on a new path and picks the spot where this man goes over it: near his own way, not where a
## comrade goes over, so a squad crosses side by side. `tick` runs the climb itself: up to the wall, over, clear of its cell.
## Once begun it is always finished; orders given meanwhile count from the landing. Numbers: data/rules.json "barricade".

const Formation = preload("res://scripts/units/formation.gd")

static func rules() -> Dictionary:
	return Data.rules["barricade"]

## Sets u.way_over = {s: start, l: landing, p: [points on the wall], n: direction} and leads u.path through it.
static func plan(u: Node, from: Vector2i, at: Vector2) -> void:
	var map: Node3D = u.map
	var prev := from
	var i := -1
	var j := -1
	var corner := false
	for k in u.path.size():
		var c: Vector2i = map.cell_of(u.path[k])
		if map.blocked.has(c):
			i = k
			j = k
			while j + 1 < u.path.size() and map.blocked.has(map.cell_of(u.path[j + 1])):
				j += 1
			break
		if c.x != prev.x and c.y != prev.y and map.blocked.has(Vector2i(prev.x, c.y)) and map.blocked.has(Vector2i(c.x, prev.y)):
			i = k
			j = k - 1
			corner = true
			break
		prev = c
	if i < 0:
		return
	if j + 1 >= u.path.size():        # the goal cannot be reached and the nearest point lies on the wall: stop in front of it
		u.path.resize(i)
		return
	var a := Vector2(prev)
	var z := Vector2(map.cell_of(u.path[j + 1]))
	var dir := (z - a).normalized()
	var mid := (a + z) * 0.5 if corner or j > i else Vector2(map.cell_of(u.path[i]))
	var best := {"s": a, "l": z, "p": [mid], "n": dir}
	if j > i:                         # lines right behind each other: over one after the other
		best["p"] = u.path.slice(i, j + 1).map(func(q: Vector2) -> Vector2: return a + dir * (q - a).dot(dir))
	if j <= i:
		# the cheapest spot that works: looked at in order of what it costs
		var taken := _taken(u)
		var marks := _marks(map, mid, corner, a, dir)
		for m in marks:
			var s: float = at.distance_to(m[0]) + m[0].distance_to(u.dest) + 0.15 * mid.distance_to(m[0])
			for t in taken:
				if t[0].distance_to(m[0]) < t[2]:
					s += t[1]
			m.append(s)
		marks.sort_custom(func(p: Array, q: Array) -> bool: return p[2] < q[2])
		for m in marks:
			var way := _way(map, m[0], m[1])
			if not way.is_empty() and _dry(map, a, way["s"]) and _dry(map, way["l"], z) and not Formation.cross(map, a, way["s"]) and not Formation.cross(map, way["l"], z):
				best = way
				break
	var rest: Array = u.path.slice(j + 1)
	var to: Array = map.find_path("walk", from, map.cell_of(best["s"]))
	if to.is_empty() or map.cell_of(to[-1]) != map.cell_of(best["s"]):
		to = u.path.slice(0, i)
		to.append(best["s"])
	to[-1] = best["s"]
	to.append(best["l"])
	to.append_array(rest)
	u.path = to
	u.way_over = best

## Points where one can go over the line around `mid`, each with the direction across: pieces and the joins between them.
static func _marks(map: Node3D, mid: Vector2, corner: bool, a: Vector2, dir: Vector2) -> Array:
	var out: Array = []
	var todo: Array[Vector2i] = [map.cell_of(mid)]
	if corner:
		var z := mid * 2.0 - a
		todo = [Vector2i(int(a.x), int(z.y)), Vector2i(int(z.x), int(a.y))]
	var seen := {}
	for c in todo:
		seen[c] = true
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		var g := Vector2(c)
		var links: Array = []
		for d: Vector2i in map.DIRS8:
			var n := c + d
			if not map.blocked.has(n):
				continue
			links.append(Vector2(d).normalized())
			if d.x > 0 or (d.x == 0 and d.y > 0):
				out.append([g + Vector2(d) * 0.5, Vector2(d).orthogonal().normalized()])
			if not seen.has(n) and mid.distance_to(Vector2(n)) <= float(rules()["spread"]):
				seen[n] = true
				todo.append(n)
		match links.size():
			0: out.append([g, dir])
			1: out.append([g, links[0].orthogonal()])
			2:
				var t: Vector2 = links[0] - links[1]
				out.append([g, t.orthogonal().normalized()])
	for m in out:
		if m[1].dot(dir) < 0.0:
			m[1] = -m[1]
	return out.filter(func(m: Array) -> bool: return m[1].dot(dir) > 0.2)

## From open ground to open ground across `p`, or {} when a building, water or another piece is in the way.
static func _way(map: Node3D, p: Vector2, n: Vector2) -> Dictionary:
	var ends: Array = []
	for side in [-1.0, 1.0]:
		for d in [0.52, 0.6, 0.7, 0.8, 0.9]:
			var g: Vector2 = p + n * d * side
			if map.passable("foot", map.cell_of(g)):
				if not Formation.cross(map, p + n * 0.3 * side, g):
					ends.append(g)
				break
	return {} if ends.size() < 2 else {"s": ends[0], "l": ends[1], "p": [p], "n": n}

static func _dry(map: Node3D, a: Vector2, b: Vector2) -> bool:
	var n := ceili(a.distance_to(b) / 0.4)
	for i in range(1, n):
		if not map.passable("foot", map.cell_of(a.lerp(b, i / float(n)))):
			return false
	return true

## Where comrades go over or stand: [[point, what it costs to go there as well, how near]].
static func _taken(u: Node) -> Array:
	var out: Array = []
	for o in u.game.fac(u.faction).units:
		if o == u or o.is_air or o.underground or not o.alive:
			continue
		if not o.climbing.is_empty():
			out.append([o.climbing["p"][0], 2.0, 0.42])
		elif not o.way_over.is_empty() and o.path.has(o.way_over["l"]):
			out.append([o.way_over["p"][0], 4.0, 0.42])
		elif o.path.is_empty():
			out.append([o.gpos, 0.6, 0.8])
	return out

# ------------------------------------------------------------------ the climb
## At the start point. True when he goes over now; false: he waits for the man in front, or needs another way.
static func begin(u: Node) -> bool:
	var w: Dictionary = u.way_over
	if not Formation.cross(u.map, w["s"], w["l"]):      # shot down meanwhile: he just walks through
		u.way_over = {}
		return false
	if not u.map.passable("foot", u.map.cell_of(w["l"])):
		u.set_path(u.dest, u.own_way)
		return false
	for o in u.game.fac(u.faction).units:
		if o != u and not o.climbing.is_empty() and o.climbing["p"][0].distance_to(w["p"][0]) < 0.3 and o.climbing["legs"].size() > 1:
			return false
	var gap := float(rules()["gap"])
	var pace: float = maxf(u.speed_now(), 0.4)
	var each := float(rules()["time_slow"].get(u.id, rules()["time"]))
	var legs: Array = []              # [to, seconds, over the wall]
	var g: Vector2 = u.gpos
	for p: Vector2 in w["p"]:
		var a: Vector2 = p - w["n"] * gap
		legs.append([a, g.distance_to(a) / pace, false])
		g = p + w["n"] * gap
		legs.append([g, each, true])
	legs.append([w["l"], g.distance_to(w["l"]) / pace, false])
	u.climbing = {"l": w["l"], "n": w["n"], "p": w["p"], "legs": legs, "from": u.gpos, "t": 0.0, "time": each}
	u.way_over = {}
	u.path.pop_front()
	return true

static func tick(u: Node, dt: float) -> void:
	var c: Dictionary = u.climbing
	c["t"] += dt
	while c["t"] >= c["legs"][0][1]:
		c["t"] -= c["legs"][0][1]
		c["from"] = c["legs"].pop_front()[0]
		if c["legs"].is_empty():
			_land(u)
			return
	var leg: Array = c["legs"][0]
	u.gpos = c["from"].lerp(leg[0], c["t"] / leg[1])
	u.moving = true
	u.facing = c["n"]
	if u.model != null and leg[2] and u._cur_anim != "climb" and u.model.has_method("set_time"):
		u.play_anim("climb")
		u.model.set_time("climb", c["time"])
	u.sync_pos()

## Is he on the wall itself (the animation), not walking up to it or away from it?
static func on_top(u: Node) -> bool:
	return not u.climbing.is_empty() and u.climbing["legs"][0][2]

static func _land(u: Node) -> void:
	var to: Vector2 = u.climbing["l"]
	u.climbing = {}
	var c: Vector2i = u.map.cell_of(to)
	if not u.map.passable("foot", c):
		c = u.map.nearest_passable("foot", c, 4)
		to = Vector2(c) if c.x >= 0 else to
	u.gpos = to
	u.sync_pos()
	if u.map.blocked.has(u.map.cell_of(u.anchor)):      # stopped or sent nowhere while he was up there
		u.anchor = to
	if not u.path.is_empty():
		u.set_path(u.dest, u.own_way)
