extends "res://scripts/world/structure_node.gd"
## The small stronghold, World.building("stronghold") (owner: structures; model: tools/blender/structures_fort.py).
## Parts: "main" always; "nt_*" nobody's, "ub_*" and "cc_*" the owner's; "dmg" while shot down or badly hit; "gun", "*_gun*" turn round one pivot.
##   set_owner_look("" | "unbound" | "concord")   blends in about a second
##   set_state("idle" | "claim" | "broken" | "inactive")
##   muzzle()                                      where the shots leave, world space
## It reads `_auto_target`, `fire_anim_t`, `hp` and `max_hp` of the entity it hangs on, if there are any: the gun follows the target by itself.
const PRE := {"": "nt_", "unbound": "ub_", "concord": "cc_"}
const TIP := {"": Vector3(0, 0.4, 2.1), "unbound": Vector3(0, 0.97, 2.15), "concord": Vector3(0, 1.08, 2.65)}
const TURN := 2.6                    # rad/s
const BLEND := 0.9

var side := ""
var _guns: Array = []
var _rest := {}                      # gun part -> its place
var _yaw := 0.6
var _kick := 0.0
var _lit := {"unbound": 0.0, "concord": 0.0}
var _lamps: Array = []               # [light, energy, side]
var _spin: Node3D
var _smoke_t := 0.0
var _look: Tween

func _part(n: String) -> Node3D:
	for p in parts:
		if str(p.name) == n: return p
	return null

## Called once by structures.gd, after parts and materials are set.
func ready_parts() -> void:
	for p in parts:
		var n := str(p.name)
		if n == "gun" or n.contains("_gun"):
			_guns.append(p)
			_rest[p] = p.position
	_spin = _part("cc_spin")
	var pivot: Vector3 = _rest[_part("gun")]
	for q in [[pivot + Vector3(-1.9, 1.2, 1.7), 1.6, "unbound"], [Vector3(3.6, 2.0, 3.6), 2.2, "unbound"], [pivot + Vector3(0, 2.2, 0), 1.3, "concord"], [Vector3(3.4, 1.7, 2.9), 1.6, "concord"]]:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.62, 0.28) if q[2] == "unbound" else Color(0.35, 0.85, 1.0)
		l.omni_range = 6.5
		l.position = q[0]
		add_child(l)
		_lamps.append([l, q[1], q[2]])
	_show()

func set_owner_look(f: String) -> void:
	if f == side: return
	var old := side
	side = f
	_show()
	if not is_inside_tree():
		if f != "": _lit[f] = 1.0
		return
	if _look != null: _look.kill()
	_look = create_tween().set_parallel()
	for p in parts:
		var n := str(p.name)
		if n.begins_with(PRE[f]):            # what the new owner builds rises out of the ground
			p.scale = Vector3(1, 0.04, 1)
			_look.tween_property(p, "scale", Vector3.ONE, BLEND).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		elif n.begins_with(PRE[old]):        # what the old one left sinks away
			p.visible = true
			_look.tween_property(p, "scale", Vector3(1, 0.04, 1), BLEND * 0.6)
	_look.chain().tween_callback(_show)

func dead() -> bool:
	return false

func set_state(s: String) -> void:
	state = s
	_show()

func _hurt() -> bool:
	var e := get_parent()
	return state == "broken" or (side != "" and e != null and e.get("max_hp") != null and e.hp < e.max_hp * 0.35)

func _show() -> void:
	for p in parts:
		var n := str(p.name)
		var on := n == "main" or n == "gun" or n.begins_with(PRE[side])
		if n == "dmg": on = _hurt()
		if on and n != "dmg" and not n.begins_with(PRE[side]) or not on: p.scale = Vector3.ONE
		p.visible = on
	set_process(true)

func muzzle() -> Vector3:
	var g := _part("gun")
	if g == null or not is_inside_tree(): return global_position + Vector3(0, 4, 0)
	return global_transform * (_rest[g] + Basis(Vector3.UP, _yaw) * TIP[side])

func _process(dt: float) -> void:
	_t += dt
	for f in _lit: _lit[f] = move_toward(_lit[f], 1.0 if f == side and state != "inactive" else 0.0, dt / BLEND)
	for m in _glow_mats:
		var f2: String = m[2]
		m[0].emission_energy_multiplier = m[1] * _lit[f2] * (1.0 + (0.10 * sin(_t * 9.0) * sin(_t * 3.7) if f2 == "unbound" else 0.0))
	for l in _lamps:
		l[0].light_energy = l[1] * _lit[l[2]]
		l[0].visible = l[0].light_energy > 0.01
	if not is_visible_in_tree(): return
	var e := get_parent()
	if side != "":
		var want := 0.6 + 0.9 * sin(_t * 0.35)            # looks about
		var t: Variant = e.get("_auto_target") if e != null else null
		if t != null and is_instance_valid(t) and t.alive:
			var d: Vector3 = t.global_position - (global_position + _rest[_guns[0]])
			want = atan2(d.x, d.z) - global_rotation.y
		_yaw = rotate_toward(_yaw, want, dt * TURN)
		_kick = 0.10 if e != null and float(e.get("fire_anim_t") if e.get("fire_anim_t") != null else 0.0) > 0.25 else move_toward(_kick, 0.0, dt * 0.8)
		if side == "concord" and _spin != null: _spin.rotate_y(dt * 1.1)
	for g in _guns:
		g.rotation.y = _yaw
		g.position = _rest[g] - Basis(Vector3.UP, _yaw) * Vector3(0, 0, _kick if str(g.name) != "gun" else 0.0)
	var hurt := _hurt()
	var dmg := _part("dmg")
	if dmg != null and dmg.visible != hurt: dmg.visible = hurt
	if hurt:
		_smoke_t -= dt
		if _smoke_t <= 0.0:
			_smoke_t = 3.4
			var fx := get_node_or_null("/root/Fx")
			if fx != null: fx.smoke(global_transform * Vector3(-3.2, 2.7, -2.6), 0.3)
