extends RefCounted
## How a squad walks and stands (DESIGN, second half of 2026-12-24, point 18): ranks and files, evenly spaced, facing where it goes. The squad finds one way
## for all; every man follows it in his own file, closer to the middle where it is narrow. Whoever is ahead walks slower, so that it closes up
## after gaps, bridges and barricades. Over a barricade every man goes by himself (climb.gd).

const Formation = preload("res://scripts/units/formation.gd")

## Places of n men around the middle: x = to the side, y = back from the front. The last rank is centred.
static func block(n: int, gap: float) -> Array:
	var files := clampi(roundi(sqrt(n * 1.5)), 1, maxi(1, n))
	var ranks := ceili(n / float(files))
	var out: Array = []
	for i in n:
		var r := i / files
		var here := mini(files, n - r * files)
		out.append(Vector2((i % files) - (here - 1) * 0.5, r - (ranks - 1) * 0.5) * gap)
	return out

## Distance between neighbours: as in the rules, less when a big squad must fit into its circle.
static func gap(sq: RefCounted, n: int) -> float:
	var body: float = sq._body()
	var far := 0.0
	for o in block(n, 1.0):
		far = maxf(far, o.length())
	return maxf(minf(maxf(float(sq.rules()["formation_gap"]), body * 2.4), (sq.area() - 0.2) / maxf(far, 0.01)), body * 2.1)

static func at(g: Vector2, look: Vector2, o: Vector2) -> Vector2:
	return g + look.orthogonal() * o.x - look * o.y

## The offset in the block for each man, so that they need to change places as little as possible. Specialists stand in the last rank.
static func share(sq: RefCounted, ms: Array, look: Vector2) -> Array:
	var offs := block(ms.size(), gap(sq, ms.size()))
	var c := Vector2.ZERO
	for u in ms:
		c += u.gpos / ms.size()
	var out: Array = []
	out.resize(ms.size())
	var lead: Array = range(ms.size()).filter(func(i: int) -> bool: return sq.escort != "" and ms[i].id == sq.uid)
	var rest: Array = range(ms.size()).filter(func(i: int) -> bool: return not lead.has(i))
	var k := 0
	for ids in [rest, lead]:
		var mine: Array = offs.slice(k, k + ids.size())
		k += ids.size()
		# begin with front to rear and left to right: swapping pairs alone can leave a whole block turned by one place
		var files := clampi(roundi(sqrt(ms.size() * 1.5)), 1, ms.size())
		ids.sort_custom(func(i: int, j: int) -> bool: return (ms[i].gpos - ms[j].gpos).dot(look) > 0.0)
		var row: Array = []
		for r in range(0, ids.size(), files):
			var one: Array = ids.slice(r, r + files)
			one.sort_custom(func(i: int, j: int) -> bool: return (ms[i].gpos - ms[j].gpos).dot(look.orthogonal()) < 0.0)
			row.append_array(one)
		ids = row
		var who := Formation.share(ids.map(func(i: int) -> Vector2: return ms[i].gpos), mine.map(func(o: Vector2) -> Vector2: return at(c, look, o)))
		for j in ids.size():
			out[ids[j]] = mine[who[j]]
	return out

## Where the man with offset `o` really stands: nearer to the middle when the ground there is closed or beyond a barricade.
static func stand(map: Node3D, cls: String, g: Vector2, look: Vector2, o: Vector2, others: Array, body: float) -> Vector2:
	if cls == "air":
		return at(g, look, o)
	var best: Variant = null
	for turn in [0.0, 0.5, -0.5, 1.0, -1.0, 1.6, -1.6, 2.4, -2.4, PI]:
		for k in [1.0, 0.7, 0.4]:
			var p := at(g, look, o.rotated(turn) * k)
			if not map.passable(cls, map.cell_of(p)) or not clear(map, cls, g, p):
				continue
			if others.all(func(q: Vector2) -> bool: return q.distance_to(p) >= body * 2.0):
				return p
			if best == null:
				best = p
	if best != null:
		return best
	var c: Vector2i = map.nearest_passable(cls, map.cell_of(g), 6)
	return Vector2(c) if c.x >= 0 else g

## Straight from a to b over walkable cells.
static func clear(map: Node3D, cls: String, a: Vector2, b: Vector2) -> bool:
	if cls == "air":
		return true
	var n := maxi(1, ceili(a.distance_to(b) / 0.4))
	for i in range(1, n + 1):
		if not map.passable(cls, map.cell_of(a.lerp(b, i / float(n)))):
			return false
	return cls != "foot" or not Formation.cross(map, a, b)

## The common way of these men to `g`, first point = where they are now; empty when a barricade lies on it or there is none.
static func way(sq: RefCounted, ms: Array, g: Vector2) -> Array:
	var c := Vector2.ZERO
	for u in ms:
		c += u.gpos / ms.size()
	var cls: String = ms[0].move_cls
	if cls == "air":
		return [c, g]
	var mid: Node = ms[0]                # from a man, not from between them, where a rock may be
	for u in ms:
		if u.gpos.distance_to(c) < mid.gpos.distance_to(c):
			mid = u
	var map: Node3D = sq.map
	var p: Array = map.find_path(cls, mid.cell, map.cell_of(g))
	if over(map, cls, mid.cell, p):
		return []
	p.push_front(mid.gpos)
	return p

## A barricade on the way, or two that touch at their corners with the way slipping through between them (as in climb.gd).
static func over(map: Node3D, cls: String, from: Vector2i, p: Array) -> bool:
	var a := from
	for q in p:
		var c: Vector2i = map.cell_of(q)
		if map.blocked.has(c) or (cls == "foot" and c.x != a.x and c.y != a.y and map.blocked.has(Vector2i(a.x, c.y)) and map.blocked.has(Vector2i(c.x, a.y))):
			return true
		a = c
	return false

static func heading(p: Array, end: bool, or_else: Vector2) -> Vector2:
	if p.size() < 2:
		return or_else
	var a: Vector2 = p[maxi(0, p.size() - 4)] if end else p[0]
	var b: Vector2 = p[-1] if end else p[mini(3, p.size() - 1)]
	return (b - a).normalized() if a.distance_to(b) > 0.8 else or_else

## Puts the man on his file along the common way `p`, ending at his own place `to`. False: he keeps the way he found himself.
static func lane(u: Node, p: Array, o: Vector2, to: Vector2) -> bool:
	if not u.way_over.is_empty():
		return false                     # he climbs
	var map: Node3D = u.map
	var cls: String = u.move_cls
	var pts: Array = []
	if cls != "air" and p.size() > 2:
		var from: Vector2 = u.gpos
		for i in range(2, p.size() - 1, 2):
			var t: Vector2 = (p[mini(i + 2, p.size() - 1)] - p[i - 2]).normalized()
			if (p[i] - u.gpos).dot(t) < 0.3 and pts.is_empty():
				continue                 # behind him already
			var q: Vector2 = p[i]
			for k in [1.0, 0.5]:
				var s: Vector2 = p[i] + t.orthogonal() * o.x * k
				if clear(map, cls, p[i], s):
					q = s
					break
			if clear(map, cls, from, q):
				if (q - from).dot(t) < 0.2:
					continue
			elif pts.is_empty():
				return false             # he is not near the others yet
			else:
				pts.append(p[i - 1])
				q = p[i]
			pts.append(q)
			from = q
		var look := heading(p, true, Vector2.ZERO)
		while not pts.is_empty() and (pts[-1] - to).dot(look) > -0.4 and pts[-1].distance_to(to) < 4.0:
			pts.pop_back()
	if not clear(map, cls, pts[-1] if not pts.is_empty() else u.gpos, to):
		return false
	pts.append(to)
	u.path = pts
	u.lane = true
	return true

static func left(u: Node) -> float:
	var s := 0.0
	var a: Vector2 = u.gpos
	for q in u.path:
		s += a.distance_to(q)
		a = q
	return s

## Keeps the walking men together: who has less way left than the others slows down. Four times a second.
static func pace(sq: RefCounted) -> void:
	var men: Array = []
	for u in sq.members:
		if is_instance_valid(u) and u.alive and u.state_name == "move" and u.march == sq.march_id and not u.underground and not u.immobile:
			men.append(u)
	if men.size() < 2:
		for u in men:
			u.pace = 1.0
			u.ground = 0.0
		return
	var togo: Array = men.map(func(u: Node) -> float: return left(u))
	var sorted := togo.duplicate()
	sorted.sort()
	var most := 0.0
	var ground := 0.0
	for i in men.size():
		if togo[i] <= sorted[sorted.size() / 2] + 6.0:      # nobody waits for a man who is far off
			most = maxf(most, togo[i])
		ground = maxf(ground, men[i].map.speed_mult(men[i].move_cls, men[i].cell))
	var apart := false
	# whoever still has a wall before him hurries; the others clear the ground behind it and wait less
	var walls: Array = men.map(func(u: Node) -> bool: return not u.climbing.is_empty() or not u.way_over.is_empty())
	var slow := 0.65 if walls.has(true) else 0.3
	for i in men.size():
		var ahead: float = most - togo[i]
		men[i].pace = 1.0 if walls[i] else clampf(1.0 - (ahead - 0.15) * 0.5, slow, 1.0) if ahead > 0.15 else (1.12 if most - sorted[0] > 0.7 else 1.0)
		men[i].ground = ground             # one of them on the road helps all
		apart = apart or (not men[i].lane and men[i].climbing.is_empty() and men[i].way_over.is_empty())
	# after a wall, a fight or a crowd: back onto the common way
	if apart and sq.game.time >= sq.relane_t:
		sq.relane_t = sq.game.time + 2.5
		var goal: Vector2 = men[0].anchor
		var p := way(sq, men, goal)
		if not p.is_empty():
			for u in men:
				if u.climbing.is_empty() and u.way_over.is_empty():
					lane(u, p, u.lane_off, u.dest)
