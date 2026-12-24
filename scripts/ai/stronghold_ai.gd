extends RefCounted
## The computer opponent's strongholds: sends squads to claim the neutral ones early, answers attacks on its own and takes
## lost ones back. Squads are borrowed from the army under the role "site". Called once a second by opponent.gd.

const FIRST := 4.0             # match time (s) of the first look
const EARLY := 200.0
const RETRY := 60.0            # s before a place that cost a squad is tried again
const ATTACK_ARMY := 450.0     # supply value the army must have before it goes for one the enemy holds
const FOE_RANGE := 9.0

var ai: Node
var game: Node
var map: Node3D
var f := ""
var _jobs := {}                # stronghold -> [squads]
var _wait := {}                # stronghold -> no squads before this time
var _taste := {}               # stronghold -> cells of way it is worth: not every match opens with a clash in the middle
var _known := {}               # stronghold -> owner as far as this side knows

func _init(opponent: Node) -> void:
	ai = opponent
	game = opponent.game
	map = game.map
	f = opponent.f
	for b in game.strongholds:
		_jobs[b] = []
		_known[b] = ""
		_taste[b] = randf() * 40.0

func think() -> void:
	if game.time < FIRST:
		return
	for b in game.strongholds:
		if b.faction == f or _known[b] == f or ai.fs.sees_cell(b.cell):
			_known[b] = b.faction
	var order: Array = game.strongholds.duplicate()
	order.sort_custom(func(x: Node, y: Node) -> bool: return _urgency(x) > _urgency(y))
	for b in order:
		_run(b)

## Own ones under fire first, then the nearest that is not ours.
func _urgency(b: Node) -> float:
	if _known[b] == f:
		return 1000.0 if _pressed(b) else 0.0
	return 500.0 - b.gpos.distance_to(ai.fs.hq.gpos) + _taste[b] - (100.0 if _known[b] != "" else 0.0)

func _pressed(b: Node) -> bool:
	return (b.faction == f and game.time - b.last_combat < 5.0) or _foes(b) > 0.0

## Supply value of the enemies this side can see around a stronghold.
func _foes(b: Node) -> float:
	return ai._worth(ai.efs.units.filter(func(u: Node) -> bool: return u.alive and u.gpos.distance_to(b.gpos) <= FOE_RANGE and game.visible_to(f, u)))

func _run(b: Node) -> void:
	var had: int = _jobs[b].size()
	_jobs[b] = _jobs[b].filter(func(sq: RefCounted) -> bool: return not _men(sq).is_empty())
	var mine: Array = _jobs[b]
	if had > 0 and mine.is_empty():
		_wait[b] = game.time + RETRY
	var foes := _foes(b)
	var held: bool = _known[b] == f
	if held and not _pressed(b):
		_release(b)
		return
	var ours := 0.0
	var near := 0.0
	for sq in mine:
		ours += ai._worth(_men(sq))
		if sq.centre().distance_to(b.gpos) < FOE_RANGE:
			near += ai._worth(_men(sq))
	# in the opening every squad counts: it leaves a stronger one the place and looks for another; not out of cover, under fire
	var dug: bool = mine.any(func(sq: RefCounted) -> bool: return sq.in_cover)
	if near > 0.0 and foes > near * (1.0 if game.time < EARLY and not dug else 2.0):
		_release(b)
		_wait[b] = game.time + RETRY
		return
	# one squad for an empty one, two against a gun or against enemies
	var gun: bool = _known[b] != "" and not held
	var need := 2 if gun or foes > 0.0 else 1
	var fresh: Array = []
	while mine.size() < need and game.time >= float(_wait.get(b, 0.0)) and _may_lend(b, held):
		var sq: Variant = _pick(b)
		if sq == null:
			break
		mine.append(sq)
		fresh.append(sq)
		for m in sq.alive():
			m.role = "site"
	if gun and mine.size() < 2 and near <= 0.0:
		_release(b)      # nobody walks up to an enemy gun alone
		return
	for sq in mine:
		_lead(sq, b, fresh.has(sq))

func _may_lend(b: Node, held: bool) -> bool:
	if game.time - ai.threat_t < 8.0 and not held:
		return false
	var lent := 0
	for k in _jobs:
		lent += _jobs[k].size()
	if _known[b] != "" and not held and ai._army_value() < ATTACK_ARMY:
		return false
	# the first is worth the first squad; later at most a third of the army is away
	return lent == 0 or lent * 3 < ai.fs.squads.filter(func(s: RefCounted) -> bool: return s.d.has("weapon")).size() + 2

func _men(sq: RefCounted) -> Array:
	return sq.alive().filter(func(m: Node) -> bool: return m.role == "site" or m.role == "escort")

func _pick(b: Node) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for sq in ai.fs.squads:
		var ms: Array = sq.alive()
		if ms.is_empty() or ms[0].weapon == null or ms[0].is_air or ms[0].move_cls == "boat" or ms[0].weapon.has("min_range"):
			continue
		# in the first minutes the HQ's guard goes as well; the next squad bought takes its place
		if ms.any(func(m: Node) -> bool: return not (m.role == "army" or (m.role == "guard" and game.time < EARLY)) or m.underground) or sq.size() * 2 < sq.max_size:
			continue
		var dd: float = sq.centre().distance_to(b.gpos)
		if dd < bd:
			bd = dd
			best = sq
	return best

## Keeps a squad at its task: shoot at the enemy's gun, or stand at the place until it is ours.
func _lead(sq: RefCounted, b: Node, fresh: bool) -> void:
	var foe: bool = b.faction == Data.other(f)
	var far: float = sq.centre().distance_to(b.gpos)
	if foe and far < 12.0 and game.visible_to(f, b):
		if sq.focus == null:
			sq.order_attack(b)
		return
	var idle: bool = sq.alive().all(func(m: Node) -> bool: return m.state_name == "idle")
	if fresh or (idle and far > (5.5 if sq.in_cover else 3.4)):
		sq.order_move(_spot(b), true)
	elif idle:                       # into cover there, if one of them still stands close enough to claim it
		var near := float(Data.buildings["stronghold"]["claim_radius"]) - 0.2
		ai.take_cover(sq, _spot(b), 1.5, 15.0, func(s: RefCounted, p: Vector2) -> bool: return s.cover_places(p).any(func(q: Dictionary) -> bool: return q["g"].distance_to(b.gpos) <= near))

## Beside the walls, on the side of the own land.
func _spot(b: Node) -> Vector2:
	var g: Vector2 = b.gpos + (ai.fs.hq.gpos - b.gpos).normalized() * 2.7
	return Vector2(map.nearest_passable("foot", map.cell_of(g)))

func _release(b: Node) -> void:
	for sq in _jobs[b]:
		for m in sq.alive():
			if m.role == "site":
				m.role = "army"
	_jobs[b] = []
