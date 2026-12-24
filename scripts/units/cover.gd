extends RefCounted
## Cover, in one place: what protects whom (hit_mult, splash_mult) and where to stand (spots).
## Only soldiers on foot use it: infantry and androids. Vehicles, boats and aircraft ignore it.
##
## Area cover works against fire from every side: trench, foxhole, crater, forest.
## Directional cover works only against fire from its far side: building wall, barricade, and the map's props
## (GameMap.cover_near: tree, rock, boulder, debris, metal, ruin; the same objects headless and windowed).
## The best single piece of cover counts; pieces do not multiply.

static func rules() -> Dictionary:
	return Data.rules["cover"]

static func uses(t: Node) -> bool:
	return t.kind == "infantry" or bool(t.d.get("humanoid", false))

## Who looks for cover on a move order: workers go exactly where they are sent.
static func seeks(t: Node) -> bool:
	return uses(t) and not bool(t.d.get("worker", false))

static func area_mult(map: Node3D, c: Vector2i) -> float:
	var r := rules()
	var f: int = map.feature[map.idx(c)]
	if f == map.F_TRENCH:
		return float(r["trench_hit_mult"])
	if f == map.F_FOXHOLE:
		return float(r["foxhole_hit_mult"])
	if f == map.F_CRATER:
		return float(r["crater_hit_mult"])
	var t: String = map.terr(c)
	if t == "forest":
		return float(r["forest_hit_mult"])
	return 1.0

## Multiplier for the chance to hit someone standing at `g` when the fire comes from `from`.
static func mult_at(map: Node3D, from: Vector2, g: Vector2) -> float:
	var r := rules()
	var c: Vector2i = map.cell_of(g)
	var m := area_mult(map, c)
	var dir := (from - g).normalized()
	var dist := from.distance_to(g)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var n := c + Vector2i(dx, dy)
			var hard := 1.0
			var near := 0.0
			if map.blocked.has(n):        # a half wall: only for the man right at it
				hard = float(r["barricade_hit_mult"])
				near = float(r["barricade_reach"])
			elif map.solid.has(n):
				hard = float(r["wall_hit_mult"])
				near = float(r["wall_reach"])
			if hard < m:
				var v := Vector2(n) - g
				if v.length() <= near and v.length() < dist and v.normalized().dot(dir) > 0.5:
					m = hard
	for ob in map.cover_near(g, float(r["prop_reach"])):
		var pm := float(r["prop_hit_mult"].get(ob["kind"], 1.0))
		if pm < m:
			var pv: Vector2 = ob["pos"] - g
			if pv.length() < dist and pv.normalized().dot(dir) > 0.6:
				m = pm
	return m

static func hit_mult(map: Node3D, from: Vector2, t: Node) -> float:
	return mult_at(map, from, t.gpos) if uses(t) and not t.is_building and not _up(t) else 1.0

## On top of a barricade nothing covers him.
static func _up(t: Node) -> bool:
	var c: Variant = t.get("climbing")
	return c != null and not c.is_empty()

## Multiplier for blast damage from a burst at `at`. A burst right on top of the target ignores cover.
static func splash_mult(map: Node3D, at: Vector2, t: Node) -> float:
	var r := rules()
	if not uses(t) or _up(t) or t.gpos.distance_to(at) <= float(r["direct_hit_radius"]):
		return 1.0
	var f: int = map.feature[map.idx(t.cell)]
	if f == map.F_TRENCH:
		return float(r["trench_splash_mult"])
	if f == map.F_FOXHOLE:
		return float(r["foxhole_splash_mult"])
	if f == map.F_CRATER:
		return float(r["crater_splash_mult"])
	return 1.0

# ------------------------------------------------------------------ where to stand
## What the faction would take cover from at `g`: the visible enemies nearest to it, else the enemy HQ
## (both sides know where that is). Never uses an enemy the faction cannot see.
static func threat(game: Node, faction: String, g: Vector2) -> Vector2:
	var known: Variant = seen_threat(game, faction, g)
	return known if known != null else Vector2(game.map.hq_cells[Data.other(faction)])

static func seen_threat(game: Node, faction: String, g: Vector2) -> Variant:
	var near: Array = []
	for e in game.targets_for(faction):
		if e.is_barricade or e.weapon == null or e.underground or not game.visible_to(faction, e):
			continue
		var dd: float = e.gpos.distance_to(g)
		if dd <= float(rules()["threat_range"]):
			near.append([dd, e.gpos])
	if near.is_empty():
		return null
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var sum := Vector2.ZERO
	var n := mini(3, near.size())
	for i in n:
		sum += near[i][1]
	return sum / n

## Cover spots within `radius` cells of `g` against fire from `foe`, best first: [{g, v}], where v is the
## share of incoming fire the spot stops. Spots are walkable and do not overlap.
static func spots(map: Node3D, g: Vector2, foe: Vector2, radius: float, cls: String = "foot") -> Array:
	var raw: Array = []
	var gc: Vector2i = map.cell_of(g)
	var ri := int(ceil(radius)) + 1
	for dy in range(-ri, ri + 1):
		for dx in range(-ri, ri + 1):
			var c := gc + Vector2i(dx, dy)
			if not map.in_bounds(c):
				continue
			var cg := Vector2(c)
			var away := (cg - foe).normalized()
			var side := Vector2(-away.y, away.x)
			if map.blocked.has(c) or map.solid.has(c):
				for s in [-0.27, 0.27]:
					for dist in [0.45, 0.6, 0.75, 0.9]:
						var bp: Vector2 = cg + away * dist + side * s
						if map.passable(cls, map.cell_of(bp)):
							raw.append(bp + away * 0.03)
							break
				continue
			var f: int = map.feature[map.idx(c)]
			if f == map.F_FOXHOLE:
				raw.append(cg)
			elif f == map.F_TRENCH or f == map.F_CRATER:
				raw.append(cg + Vector2(0.27, 0.27))
				raw.append(cg - Vector2(0.27, 0.27))
	var props: Array = map.cover_near(g, radius)
	for ob in props:
		var away2: Vector2 = (ob["pos"] - foe).normalized()
		var side2 := Vector2(-away2.y, away2.x)
		var back := float(ob["radius"]) + 0.28
		if float(ob["radius"]) >= 0.4:      # wide enough for two
			raw.append(ob["pos"] + away2 * back + side2 * 0.25)
			raw.append(ob["pos"] + away2 * back - side2 * 0.25)
		else:
			raw.append(ob["pos"] + away2 * back)
	var out: Array = []
	for p in raw:
		if p.distance_to(g) > radius or not map.passable(cls, map.cell_of(p)):
			continue
		var inside := false
		for ob in props:
			if ob["pos"].distance_to(p) < float(ob["radius"]) + 0.1:
				inside = true
				break
		if inside:
			continue
		var v := 1.0 - mult_at(map, foe, p)
		if v > 0.05:
			out.append({"g": p, "v": v, "s": v - 0.04 * p.distance_to(g)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["s"] > b["s"])
	var kept: Array = []
	for o in out:
		var free := true
		for k in kept:
			if k["g"].distance_to(o["g"]) < float(rules()["spot_spacing"]):
				free = false
				break
		if free:
			kept.append(o)
	return kept

## True when another friendly soldier already stands at the spot or is on the way to it.
static func taken(game: Node, faction: String, p: Vector2, except: Array) -> bool:
	var r := float(rules()["spot_spacing"])
	for u in game.fac(faction).units:
		if u.is_air or u.underground or except.has(u):
			continue
		if (u.gpos if u.path.is_empty() else u.dest).distance_to(p) < r:
			return true
	return false

## The spot can be walked to from `from` without a long detour (not across the river, for example).
static func reachable(map: Node3D, cls: String, from: Vector2i, p: Vector2, max_steps: int) -> bool:
	var c: Vector2i = map.cell_of(p)
	if c == from:
		return true
	var way: Array = map.find_path("walk" if cls == "foot" else cls, from, c)      # no place is worth climbing a barricade for
	return not way.is_empty() and way.size() <= max_steps and map.cell_of(way[-1]) == c
