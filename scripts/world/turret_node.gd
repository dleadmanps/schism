extends "res://scripts/world/structure_node.gd"
## Turrets and manned guns (owner: structures; models: tools/blender/structures_base.py): ub_turret, cc_turret (by themselves, two tiers), ub_gun, cc_gun (need a man).
##   set_state("build" | "idle" | "inactive" | "destroyed")    build: only the base; inactive: barrel hanging, lights out
##   aim(dir)            the head turns there; dir = x, y of the map
##   set_look(dir)       turns the whole nest: its front looks there
##   set_tier(2)         the better version (turrets only)
##   set_manned(on)      manned guns: off = barrel hanging, under a tarp or dark
##   muzzle()            where the next shot leaves; twin barrels take turns
##   gunner(), grips()   place of the man (+Z = to the enemy) and of his two hands, world space
const TIP := {"ub_turret1": [Vector3(0, 0.28, 1.9)], "ub_turret2": [Vector3(-0.19, 0.31, 2.13), Vector3(0.19, 0.31, 2.13)],
	"cc_turret1": [Vector3(0, 0.30, 1.55)], "cc_turret2": [Vector3(-0.62, 0.42, 1.83), Vector3(0.62, 0.42, 1.83)],
	"ub_gun1": [Vector3(0, 0.33, 2.24)], "cc_gun1": [Vector3(0, 0.26, 1.86)]}
const TURN := 3.0                # rad/s
const HANG := 0.26               # how far the barrel of a silent gun hangs down
const BEHIND := 1.3              # the man stands this far behind the pivot
const FLOOR := 0.12

var _tier := 1
var _manned := false
var _hand := false               # needs a man
var _yaw := 0.0                  # of the head, in the nest's own space
var _pitch := 0.0
var _want := 0.0                 # world direction asked for
var _want_t := 0.0
var _kick := 0.0
var _side := 0
var _fired := false
var _pivot := {}                 # head part -> its place
var _seed := randf() * 10.0
var _built: Tween

func ready_parts() -> void:
	_hand = id.ends_with("gun")
	for p in parts:
		if str(p.name).begins_with("head") or str(p.name) == "cover": _pivot[p] = p.position

func _body() -> String:
	return "main" if _hand else "a%d_main" % _tier

func _ready() -> void:
	super._ready()
	if _game != null and state != "build" and float(_game.time) > 1.0: _assemble()

func set_look(dir: Vector2) -> void:
	if dir.length() > 0.01: rotation.y = atan2(dir.x, dir.y)

func aim(dir: Vector2) -> void:
	if dir.length() < 0.01: return
	_want = atan2(dir.x, dir.y)
	_want_t = 2.5

func set_tier(n: int) -> void:
	n = clampi(n, 1, 1 if _hand else 2)
	if n == _tier: return
	_tier = n
	for p in parts:
		if str(p.name) == _body(): _box = p.transform * p.get_aabb()
	set_state(state)
	if is_inside_tree() and state != "build": _assemble()

func set_manned(on: bool) -> void:
	if on == _manned: return
	_manned = on
	set_state(state)

func _awake() -> bool:
	return state == "idle" and (_manned or not _hand)

func set_state(s: String) -> void:
	var was := state
	state = s
	var is_dead := dead()
	var half := s == "build" or s == "construct"
	var head := "head%d" % _tier
	var glow := "glow" if _hand else "a%d_glow" % _tier
	for c in parts:
		var n := str(c.name)
		if n == "wreck": c.visible = is_dead
		elif is_dead: c.visible = false
		elif n == _body(): c.visible = true
		elif n == head: c.visible = not half
		elif n == head + "_glow": c.visible = not half and (_awake() or id.begins_with("ub"))
		elif n == glow: c.visible = not half and (_awake() or id.begins_with("ub"))
		elif n == "cover": c.visible = not half and not _awake()
		else: c.visible = false
	set_process(not is_dead)
	if is_dead and _ent != null:
		_ent = null
		_become_ruin()
		if is_visible_in_tree(): _burst()
	elif was == "build" and s != "build" and is_inside_tree(): _assemble(false)

## Put together before the player's eyes: the base rises, then the gun comes down on it.
func _assemble(base := true) -> void:
	if _built != null: _built.kill()
	_built = create_tween().set_parallel()
	var wait := 0.45 if base else 0.0
	for c in parts:
		if not c.visible: continue
		if _pivot.has(c):
			c.scale = Vector3.ONE * 0.01
			_built.tween_property(c, "scale", Vector3.ONE, 0.45).set_delay(wait).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		elif base:
			c.scale = Vector3(1, 0.04, 1)
			_built.tween_property(c, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var fx := get_node_or_null("/root/Fx")
	if base and fx != null and is_visible_in_tree(): fx.dust(global_position, 0.5)

func _burst() -> void:
	var w := get_node_or_null("/root/World")
	var n: Node3D = FallScript.new()
	w.structures.add_child(n)
	n.global_position = global_position
	n.setup(w, id.substr(0, 2), [[global_transform, 1.3], [global_transform * Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO), 1.3]], Vector3.ZERO, true, false)
	w.structures.keep_fallen(n, global_position, 0.6)

func _head() -> Node3D:
	for p in _pivot:
		if str(p.name) == "head%d" % _tier: return p
	return null

func _turned() -> Basis:
	return Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch)

func muzzle() -> Vector3:
	var h := _head()
	if h == null or not is_inside_tree(): return global_position + Vector3(0, 1.6, 0)
	var tips: Array = TIP[id + str(_tier)]
	return global_transform * (_pivot[h] + _turned() * tips[_side % tips.size()])

func gunner() -> Transform3D:
	var h := _head()
	var at: Vector3 = (_pivot[h] if h != null else Vector3.ZERO) + Basis(Vector3.UP, _yaw) * Vector3(0, 0, -BEHIND)
	at.y = FLOOR
	return global_transform * Transform3D(Basis(Vector3.UP, _yaw), at)

func grips() -> Array:
	var h := _head()
	var p: Vector3 = _pivot[h] if h != null else Vector3.ZERO
	return [global_transform * (p + _turned() * Vector3(-0.2, 0.2, -0.95)), global_transform * (p + _turned() * Vector3(0.2, 0.2, -0.95))]

func _process(dt: float) -> void:
	super._process(dt)
	if not is_visible_in_tree() or state == "build": return
	_want_t -= dt
	var to := 0.0
	if _awake():
		if _want_t > 0.0: to = wrapf(_want - global_rotation.y, -PI, PI)
		elif not _hand: to = _yaw if _want_t > -1.5 else 0.7 * sin((_t + _seed) * 0.3)        # looks about
	else: to = _yaw
	_yaw = rotate_toward(_yaw, to, dt * TURN * (1.0 if _want_t > 0.0 else 0.3))
	_pitch = move_toward(_pitch, 0.0 if _awake() else HANG, dt * 0.7)
	var e := get_parent()
	var f: Variant = e.get("fire_anim_t") if e != null else null
	var firing := f != null and float(f) > 0.25
	if firing and not _fired: _side += 1
	_fired = firing
	_kick = 0.09 if firing else move_toward(_kick, 0.0, dt * 0.8)
	var b := _turned()
	for p in _pivot:
		var s: Vector3 = p.scale
		p.transform = Transform3D(b.scaled_local(s), _pivot[p] - b * Vector3(0, 0, _kick))
