extends RefCounted
## Manual guns (docs/DESIGN.md, point 24): silent until one man of the basic infantry stands behind them. He keeps his post until his squad gets
## a move order; when he falls the next of his squad takes over. Whoever finds an empty gun may use it, the enemy too. While he is there the
## gun's weapon is the man's own (`weapon.dir`, `arc` and `mount` say where it points), so range, cover and hits follow the usual rules.
## The computer's squads take guns near them when enemies come.

const MEN := ["ub_rifleman", "cc_android"]
const NEAR := 0.5              # cells from the place behind the gun at which he is there
const BEHIND := 0.33          # his place behind the pivot, cells
const AI_REACH := 9.0
const AI_FOES := 14.0

var game: Node
var list: Array = []           # every gun on the map
var _t := 0.0
var _ai_t := 0.0

func _init(g: Node) -> void:
	game = g

func add(gun: Node, look: Vector2) -> void:
	list.append(gun)
	gun.look = look.normalized()
	gun.gun_arc = deg_to_rad(float(gun.d["gun"]["arc"]))
	for turn in [0.0, 0.5, -0.5, 1.0, -1.0]:       # there must be room behind it
		if game.map.passable("walk", game.map.cell_of(_stand(gun, gun.look.rotated(turn)))):
			gun.look = gun.look.rotated(turn)
			break
	if gun.model != null and gun.model.has_method("set_look"):
		gun.model.call("set_look", gun.look)
	gun.aim(gun.look)

func _stand(gun: Node, look: Vector2) -> Vector2:
	return gun.gpos - look * 0.85

# ------------------------------------------------------------------ orders
## "" when the squad may man it now.
func why_no(gun: Node, sq: RefCounted) -> String:
	if not is_instance_valid(gun) or not gun.alive or not gun.is_gun:
		return "No gun there"
	if not MEN.has(sq.uid) or _men(sq).is_empty():
		return "Only basic infantry can man a gun"
	if gun.gunner != null and is_instance_valid(gun.gunner) and gun.gunner.alive and gun.gunner.squad != sq:
		return "Somebody is at this gun"
	if gun.crew != null and gun.crew != sq and gun.crew.faction == sq.faction:
		return "Another squad is on its way to this gun"
	return ""

func order(gun: Node, sq: RefCounted) -> String:
	var no := why_no(gun, sq)
	if no != "":
		return no
	if sq.gun == gun:
		return ""
	# one man goes behind it, the others take cover round it (Squad keeps the place: when he falls the next one goes there)
	if not sq.order_cover(gun.gpos, {"g": _stand(gun, gun.look), "look": gun.gpos + gun.look * 6.0}):
		return "Nobody can take this gun now"
	gun.crew = sq
	gun.tries = 0
	sq.gun = gun
	gun.gunner = sq.kept_man()
	return ""

func _men(sq: RefCounted) -> Array:
	return sq.alive().filter(func(u: Node) -> bool: return MEN.has(u.id) and not u.underground)

## The squad has another order: gun and crew part.
func drop(sq: RefCounted) -> void:
	var gun: Variant = sq.gun
	sq.gun = null
	if gun == null or not is_instance_valid(gun):
		return
	sq.kept = {}
	for u in sq.alive():
		if u.role == "digger" and u.has_meta("role_before"):
			u.role = str(u.get_meta("role_before"))
			u.remove_meta("role_before")
	if gun.crew == sq:
		gun.crew = null
	if gun.gunner != null and is_instance_valid(gun.gunner):
		_off(gun.gunner)
	_empty(gun)

func _empty(gun: Node) -> void:
	gun.gunner = null
	gun.manned = false
	_look_manned(gun, false)

func _look_manned(gun: Node, on: bool) -> void:
	if gun.model != null and gun.model.has_method("set_manned"):
		gun.model.call("set_manned", on)

## One man gets an order of his own (called from Unit._clear): he leaves, and nobody follows him.
func leave(u: Node) -> void:
	if u.squad != null and u.squad.gun == u.manning:
		drop(u.squad)
	elif u.manning != null:
		_off(u)

func _off(u: Node) -> void:
	u.manning = null
	if u.weapon != null and u.weapon.has("mount"):
		var gun: Node = u.weapon["mount"]
		if u.alive and is_instance_valid(gun):
			u.gpos = _stand(gun, gun.look)      # out of the nest
			u.sync_pos()
		u.weapon = u.d.get("weapon", null)
		u.immobile = false
		u._auto_target = null
		if u.model != null and u.model.has_method("man_gun"):
			u.model.call("man_gun", false)

## An attack order for a squad at a gun: when the gun reaches the target they stay and he fires at it. False = they have to leave.
func aim_at(sq: RefCounted, t: Node) -> bool:
	var u: Variant = sq.kept_man()
	if u == null or u.manning == null or t.underground or not u.can_target(t) or not u.has_shot(t):
		return false
	u._auto_target = t
	u._acq_t = 2.0
	return true

# ------------------------------------------------------------------ the work
func tick(dt: float) -> void:
	if game.visuals:
		_pose()
	_t -= dt
	if _t > 0.0 or list.is_empty():
		return
	_t = 0.2
	for gun in list.duplicate():
		if not is_instance_valid(gun) or not gun.alive:
			list.erase(gun)
		elif gun.crew != null:
			_serve(gun)
	_ai_t -= 0.2
	if _ai_t <= 0.0:
		_ai_t = 1.0
		_ai()

## The man stands on his place in the model and turns with the barrel.
func _pose() -> void:
	for gun in list:
		if is_instance_valid(gun) and gun.manned and gun.model != null and gun.model.has_method("gunner") and is_instance_valid(gun.gunner) and gun.gunner.model != null:
			var at: Transform3D = gun.model.call("gunner")
			gun.gunner.position = at.origin
			gun.gunner.model.rotation.y = atan2(at.basis.z.x, at.basis.z.z)

func _serve(gun: Node) -> void:
	var sq: RefCounted = gun.crew
	var u: Variant = sq.kept_man()
	if gun.manned and u == gun.gunner:
		return
	if gun.manned:                       # he fell
		_empty(gun)
		if not sq.kept.is_empty():
			sq.kept["g"] = _stand(gun, gun.look)
	gun.gunner = u
	if u == null or not MEN.has(u.id):
		if u != null or _men(sq).is_empty():
			drop(sq)
		return
	if u.gpos.distance_to(_stand(gun, gun.look)) < NEAR:
		_mount(gun, u)
	elif u.path.is_empty():
		gun.tries += 1
		if gun.tries > 40:               # 8 s without a way there
			drop(sq)

func _mount(gun: Node, u: Node) -> void:
	gun.manned = true
	u.order_stop()
	u.manning = gun
	u.immobile = true
	u.facing = gun.look
	u.gpos = gun.gpos - gun.look * BEHIND      # in the nest: covered from the front, open from behind
	u.sync_pos()
	u.squad.kept["g"] = u.gpos
	_look_manned(gun, true)
	if u.model != null and u.model.has_method("man_gun"):
		u.model.call("man_gun", true)
	var w: Dictionary = gun.d["gun"].duplicate()
	if gun.tier > 1:
		w["damage"] = float(w["damage"]) * float(game.forts.cfg["tier"][str(gun.tier)]["damage"])
	w["dir"] = gun.look
	w["mount"] = gun
	u.weapon = w
	u._auto_target = null
	if gun.faction != u.faction:
		_change_side(gun, u.faction)

func _change_side(gun: Node, f: String) -> void:
	game.fac(gun.faction).buildings.erase(gun)
	gun.faction = f
	game.fac(f).buildings.append(gun)
	for s in game.factions:
		gun.seen_by[s] = true
	if game.controller != null:
		game.controller.forget(gun)
	game._targets.clear()
	game._show(gun)

## The gun is shot to pieces: the man behind it is hurt and free again.
func lost(gun: Node) -> void:
	var u: Variant = gun.gunner
	var hit: bool = gun.manned and u != null and is_instance_valid(u) and u.alive
	if gun.crew != null:
		drop(gun.crew)
	list.erase(gun)
	if hit:
		u.take_damage(20.0, null, {"ignore_cover": true})

# ------------------------------------------------------------------ the computer's squads
func _ai() -> void:
	for gun in list:
		if gun.crew != null:
			var sq: RefCounted = gun.crew
			if game.fac(sq.faction).ai != null:
				if _foes(sq.faction, gun, AI_FOES + 3.0):
					gun.quiet = 0.0
				else:
					gun.quiet += 1.0
					if gun.quiet > 20.0:
						drop(sq)
			continue
		for f in game.factions:
			var ai: Variant = game.fac(f).ai
			if ai == null or (gun.faction != f and not gun.seen_by.get(f, false)) or not _foes(f, gun, AI_FOES):
				continue
			var best: Variant = null
			var bd := AI_REACH
			for sq in game.fac(f).squads:
				var ms: Array = _men(sq)
				if sq.gun != null or ms.size() < 2 or why_no(gun, sq) != "" or not ["army", "guard"].has(ms[0].role) or ai.wave.has(ms[0]):
					continue
				if sq.centre().distance_to(gun.gpos) < bd:
					bd = sq.centre().distance_to(gun.gpos)
					best = sq
			if best != null and order(gun, best) == "":
				gun.quiet = 0.0
				for u in best.alive():
					if u.role != "digger":
						u.set_meta("role_before", u.role)
						u.role = "digger"          # the role nobody sends anywhere
				break

## Enemies in sight in front of the gun.
func _foes(f: String, gun: Node, r: float) -> bool:
	for e in game.targets_for(f):
		if e.is_building or e.is_air or e.underground or (e.weapon == null and not e.d.has("kamikaze")):
			continue
		var v: Vector2 = e.gpos - gun.gpos
		if v.length() <= r and absf(gun.look.angle_to(v)) < gun.gun_arc + 0.3 and game.visible_to(f, e):
			return true
	return false
