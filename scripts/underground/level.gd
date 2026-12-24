extends Node3D
## The underground as a place to walk in: a distance field with one value per metre. Below 0 is dug, the value is the
## distance to the wall in map cells. Offers the calls of GameMap that units use, so `unit.map` can point here while
## the unit is below. A "cell" of this level is one point of the field (4 per map cell). See docs/TUNNELS.md.

const F_NONE := 0
const F_FOXHOLE := 1
const F_TRENCH := 2
const F_CRATER := 3
const N := 257
const PER := 4                         # points per map cell
const STEP := 0.25                     # map cells per point
const CELL := 4.0
const FLOOR := -150.0                  # world height of the floor
const CLEAR := 0.15                    # a man's middle keeps this far from the wall
const CHUNK := 16                      # points per side of a piece that is drawn as one
const CHUNKS := 16

var field := PackedFloat32Array()
var known := {}                        # faction -> one byte per point: 1 = this side knows what is there
var version := 0
var dirty := {}                        # chunks (Vector2i) whose picture is out of date
var speed := 0.6                       # walking bent, in poor light
var _grid := AStarGrid2D.new()
var _label := PackedInt32Array()       # number of the connected space each point belongs to
var _labels := 0
var _stale := false                    # spaces were joined or cut: number them again when asked
var _opened := PackedInt32Array()      # every point that was ever walkable
# the rest of GameMap's face: nothing of it exists down here
var feature := PackedByteArray()
var blocked := {}
var solid := {}
var obstacles := {}
var burning := {}

func setup(factions: Array) -> void:
	field.resize(N * N)
	field.fill(9.0)
	feature.resize(N * N)
	_label.resize(N * N)
	for f in factions:
		var k := PackedByteArray()
		k.resize(N * N)
		known[f] = k
	_grid.region = Rect2i(0, 0, N, N)
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.update()
	_grid.fill_solid_region(_grid.region, true)

# ------------------------------------------------------------------ coordinates
func idx(c: Vector2i) -> int:
	return c.y * N + c.x

func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < N and c.y < N

func cell_of(g: Vector2) -> Vector2i:
	return Vector2i(clampi(roundi((g.x + 0.5) * PER), 0, N - 1), clampi(roundi((g.y + 0.5) * PER), 0, N - 1))

func g_of(c: Vector2i) -> Vector2:
	return Vector2(c.x * STEP - 0.5, c.y * STEP - 0.5)

func gxz(g: Vector2) -> Vector3:
	return Vector3((g.x + 0.5) * CELL, 0.0, (g.y + 0.5) * CELL)

func p2g(p: Vector3) -> Vector2:
	return Vector2(p.x / CELL - 0.5, p.z / CELL - 0.5)

func height(_g: Vector2) -> float:
	return FLOOR

func g2s(g: Vector2) -> Vector3:
	return Vector3((g.x + 0.5) * CELL, FLOOR, (g.y + 0.5) * CELL)

func pick_ray(from: Vector3, dir: Vector3) -> Vector2:
	return p2g(from + dir * ((from.y - FLOOR) / maxf(0.001, -dir.y)))

# ------------------------------------------------------------------ what units ask
func lvl(_c: Vector2i) -> int:
	return 0

func terr(_c: Vector2i) -> String:
	return "tunnel"

func speed_mult(_cls: String, _c: Vector2i) -> float:
	return speed

func cover_near(_g: Vector2, _r: float) -> Array:
	return []

func buildable(_c: Vector2i) -> bool:
	return false

func _ground_ok(_c: Vector2i) -> bool:
	return false

func set_feature(_c: Vector2i, _f: int) -> void:
	pass

func passable(_cls: String, c: Vector2i) -> bool:
	return in_bounds(c) and not _grid.is_point_solid(c)

## Inside the walls (not necessarily room for a man's middle).
func open_at(g: Vector2) -> bool:
	return field[idx(cell_of(g))] < 0.0

func nearest_passable(_cls: String, c: Vector2i, max_r: int = 40) -> Vector2i:
	if passable("", c):
		return c
	for r in range(1, max_r + 1):
		var best := Vector2i(-1, -1)
		var bd := 1 << 30
		for k in range(-r, r + 1):
			for n in [c + Vector2i(k, -r), c + Vector2i(k, r), c + Vector2i(-r, k), c + Vector2i(r, k)]:
				var dd: int = (n - c).length_squared()
				if dd < bd and passable("", n):
					bd = dd
					best = n
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)

## Way points (map coordinates), pulled straight where the walls allow it.
func find_path(_cls: String, from: Vector2i, to: Vector2i) -> Array:
	var out: Array = []
	var a := nearest_passable("", from, 6)
	var b := nearest_passable("", to)
	if a.x < 0 or b.x < 0:
		return out
	var ids: Array[Vector2i] = _grid.get_id_path(a, b, true)
	if ids.is_empty():
		return out
	var i := 0
	var last := ids.size() - 1
	while i < last:
		var k := mini(i + 16, last)
		while k > i + 1 and not _walk_line(ids[i], ids[k]):
			k = i + maxi(1, (k - i) / 2)
		out.append(g_of(ids[k]))
		i = k
	if last == 0:
		out.append(g_of(ids[0]))
	return out

func _walk_line(a: Vector2i, b: Vector2i) -> bool:
	var d := b - a
	var n := maxi(absi(d.x), absi(d.y))
	for i in range(1, n):
		if _grid.is_point_solid(Vector2i(roundi(a.x + d.x * float(i) / n), roundi(a.y + d.y * float(i) / n))):
			return false
	return true

func los(a: Vector2i, b: Vector2i, _eye: int = 0) -> bool:
	var dx := b.x - a.x
	var dy := b.y - a.y
	var n := maxi(absi(dx), absi(dy))
	if n < 2:
		return true
	var fx := float(dx) / n
	var fy := float(dy) / n
	for i in range(1, n):
		if field[roundi(a.y + fy * i) * N + roundi(a.x + fx * i)] >= 0.0:
			return false
	return true

## `n` places to stand around `g`, nearest first, a body's width apart: a squad fills a chamber or lines up along a corridor.
## `taken`: places already given away.
func places(g: Vector2, n: int, gap: float, taken: Array = []) -> Array:
	var out: Array = []
	var c0 := nearest_passable("", cell_of(g))
	if c0.x < 0:
		return out
	var seen := {c0: true}
	var open: Array[Vector2i] = [c0]
	var at := 0
	while at < open.size() and out.size() < n and at < 6000:
		var c := open[at]
		at += 1
		var p := g_of(c)
		var free := true
		for q in taken + out:
			if absf(q.x - p.x) < gap and absf(q.y - p.y) < gap and q.distance_squared_to(p) < gap * gap:
				free = false
				break
		if free:
			out.append(p)
		for d in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
			var m: Vector2i = c + d
			if not seen.has(m) and passable("", m):
				seen[m] = true
				open.append(m)
	while out.size() < n:
		out.append(g_of(c0))
	return out

# ------------------------------------------------------------------ digging and filling
## Opens the stretch from a to b with half width r (a == b: a round chamber). `f` knows it at once.
func carve(a: Vector2, b: Vector2, r: float, f: String) -> void:
	var reach := r + 1.0
	var lo := cell_of(a.min(b) - Vector2(reach, reach))
	var hi := cell_of(a.max(b) + Vector2(reach, reach))
	var ab := b - a
	var l2 := ab.length_squared()
	var k: PackedByteArray = known[f]
	var lab := space(a) if not _stale else 0
	if lab == 0:
		_labels += 1
		lab = _labels
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var p := Vector2(x * STEP - 0.5, y * STEP - 0.5)
			var q := a if l2 < 0.0001 else a + ab * clampf((p - a).dot(ab) / l2, 0.0, 1.0)
			var v := p.distance_to(q) - r
			if v > 1.0:
				continue
			var i := y * N + x
			k[i] = 1
			if v < field[i]:
				field[i] = v
				_refresh(x, y, v)
				if v <= -CLEAR and _label[i] != lab:
					_stale = _stale or _label[i] != 0
					_label[i] = lab
					_opened.append(i)
					for d in [1, -1, N, -N]:
						var o: int = _label[clampi(i + d, 0, N * N - 1)]
						_stale = _stale or (o != 0 and o != lab)
	known[f] = k
	_touch(lo, hi)

## Rubble: a round plug of earth.
func fill(g: Vector2, r: float) -> bool:
	var lo := cell_of(g - Vector2(r, r))
	var hi := cell_of(g + Vector2(r, r))
	var hit := false
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var i := y * N + x
			var v := r - Vector2(x * STEP - 0.5, y * STEP - 0.5).distance_to(g)
			if v > field[i] and field[i] < 1.0:
				hit = hit or field[i] < 0.0
				field[i] = v
				_refresh(x, y, v)
	if hit:
		_stale = true
		_touch(lo, hi)
	return hit

func _refresh(x: int, y: int, v: float) -> void:
	var c := Vector2i(x, y)
	var shut := v > -CLEAR
	_grid.set_point_solid(c, shut)
	if not shut:
		_grid.set_point_weight_scale(c, 1.6 if v > -CLEAR - 0.15 else 1.0)

func _touch(lo: Vector2i, hi: Vector2i) -> void:
	version += 1
	# a wall's height depends on what lies up to two chunks' corner behind it
	for y in range(maxi(0, (lo.y - 1) / CHUNK), mini(CHUNKS - 1, (hi.y + 5) / CHUNK) + 1):
		for x in range(maxi(0, (lo.x - 1) / CHUNK), mini(CHUNKS - 1, (hi.x + 5) / CHUNK) + 1):
			dirty[Vector2i(x, y)] = true

## `f` learns what lies within r of g (only inside the circle `clip`, clip_r when that is given: a sensor's range).
func reveal(f: String, g: Vector2, r: float, clip: Vector2 = Vector2.ZERO, clip_r: float = -1.0) -> void:
	var lo := cell_of(g - Vector2(r, r))
	var hi := cell_of(g + Vector2(r, r))
	var k: PackedByteArray = known[f]
	var new := false
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var i := y * N + x
			if k[i] != 0:
				continue
			var p := Vector2(x * STEP - 0.5, y * STEP - 0.5)
			if p.distance_squared_to(g) <= r * r and (clip_r < 0.0 or p.distance_squared_to(clip) <= clip_r * clip_r):
				k[i] = 1
				new = true
	if new:
		known[f] = k
		_touch(lo, hi)

func knows(f: String, g: Vector2) -> bool:
	return f == "" or known[f][idx(cell_of(g))] != 0

# ------------------------------------------------------------------ connected spaces
## Number of the space at `g` (0 = none): two points with the same number can be walked between.
func space(g: Vector2) -> int:
	if _stale:
		_stale = false
		_make_labels()
	var c := cell_of(g)
	if not passable("", c):
		c = nearest_passable("", c, 5)
	return _label[idx(c)] if c.x >= 0 else 0

func _make_labels() -> void:
	var all := {}
	for i in _opened:
		_label[i] = 0
		if field[i] <= -CLEAR:
			all[i] = true
	_opened = PackedInt32Array(all.keys())
	_labels = 0
	for i in _opened:
		if _label[i] != 0:
			continue
		_labels += 1
		_label[i] = _labels
		var open := PackedInt32Array([i])
		while not open.is_empty():
			var q := open[-1]
			open.resize(open.size() - 1)
			for d in [1, -1, N, -N]:
				var m: int = q + d
				if m >= 0 and m < N * N and _label[m] == 0 and field[m] <= -CLEAR:
					_label[m] = _labels
					open.append(m)
