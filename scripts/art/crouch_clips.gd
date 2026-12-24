@tool
extends RefCounted
## ---- crouched clips, made from the standing ones ---------------------------------------------------------------
## The body above the hips and the weapon move as one piece (down, and leaning forward); the legs are solved so that the feet stay
## where they belong. idle_low, fire_low: down on one knee. duck: from standing, down behind cover and up again; duck_low: the same
## from the knee. climb: over a barricade. Sizes are for a man of life size and scale with the hip height.
const KNEEL := 0.41            # hips down, share of the standing hip height
const DUCK := 0.45
const DUCK_LEAN := 26.0
const DUCK_LOW := 0.44
const DUCK_LOW_LEAN := 22.0
const DUCK_TIME := 0.8
## climb: the game moves the man evenly from REACH before the middle of the wall to REACH behind it (data/rules.json "barricade" gap x 4 m)
## while the clip runs once. All keys: [time, ...], places in metres from the middle of the wall, z across it.
const REACH := 1.24
const CLIMB_FOOT := {     # y, z, toes down (degrees)
	"r": [[0.0, 0.09, -1.22, 0], [0.08, 0.09, -1.22, 10], [0.2, 0.82, -0.95, 25], [0.32, 1.15, -0.12, 0], [0.61, 1.15, -0.02, 0], [0.74, 1.05, 0.78, 30], [0.92, 0.09, 1.26, 0], [1.0, 0.09, 1.26, 0]],
	"l": [[0.0, 0.09, -1.22, 0], [0.06, 0.15, -1.16, 0], [0.12, 0.09, -1.08, 0], [0.33, 0.09, -1.08, 20], [0.45, 0.85, -0.85, 45], [0.57, 1.42, -0.02, 30], [0.68, 1.12, 0.8, 10], [0.79, 0.09, 1.14, 0], [0.9, 0.09, 1.14, 5], [1.0, 0.09, 1.26, 0]]}
const CLIMB_HIP := [[0.0, 0.0, -1.24], [0.14, -0.08, -0.98], [0.32, -0.02, -0.6], [0.45, 0.3, -0.2], [0.56, 0.42, 0.1], [0.68, 0.22, 0.5], [0.8, -0.08, 0.95], [0.88, -0.13, 1.1], [1.0, 0.0, 1.24]]      # up, z
const CLIMB_LEAN := [[0.0, 0.0], [0.18, 38.0], [0.35, 42.0], [0.55, 32.0], [0.8, 14.0], [1.0, 0.0]]
const CLIMB_HAND := [[0.0, 0.0], [0.16, 1.0], [0.6, 1.0], [0.74, 0.0], [1.0, 0.0]]      # how much the left hand is on the wall
const CLIMB_ARM := [[0.0, 0.0], [0.16, 58.0], [0.6, 50.0], [0.85, 10.0], [1.0, 0.0]]    # the right arm lifts the weapon clear of the wall
const HAND_AT := Vector3(0.42, 1.16, -0.14)


## `basic`: the basic infantry (rifleman, android), who also throw grenades and man guns.
static func add_clips(ap: AnimationPlayer, sk: Skeleton3D, basic := false) -> void:
	if sk.find_bone("thigh_l") < 0 or not ap.has_animation("idle"):
		return
	var lib := ap.get_animation_library("")
	var fire := "fire" if ap.has_animation("fire") else "idle"
	var hip := sk.get_bone_global_rest(sk.find_bone("pelvis")).origin.y
	var low := _hip_at(lib.get_animation(fire), sk) < hip * 0.8        # the mortar man kneels at his tube anyway
	for q in [["idle_low", "idle", KNEEL, 0.0], ["fire_low", fire, KNEEL, 0.0], ["duck", fire, DUCK, DUCK_LEAN], ["duck_low", fire, DUCK_LOW, DUCK_LOW_LEAN]]:
		if not lib.has_animation(q[0]) and not (low and q[0].ends_with("_low")):
			lib.add_animation(q[0], _crouch(lib.get_animation(q[1]), sk, q[0], hip, q[2], deg_to_rad(q[3])))
	if not lib.has_animation("climb") and sk.find_bone("hand_l") >= 0:
		lib.add_animation("climb", _climb(lib.get_animation("move" if _hip_at(lib.get_animation("idle"), sk) < hip * 0.8 else "idle"), sk))
	if basic and sk.find_bone("prop_r") >= 0 and not lib.has_animation("throw"):
		var idle := lib.get_animation("idle")
		lib.add_animation("throw", _build(idle, sk, THROW_TIME, 36, _throw_pose))
		lib.add_animation("gun_on", _build(idle, sk, GUN_ON, 18, func(k: Dictionary, t: float) -> Array: return _gun_pose(k, t / GUN_ON, 0.0)))
		lib.add_animation("gun_off", _build(idle, sk, GUN_ON, 18, func(k: Dictionary, t: float) -> Array: return _gun_pose(k, 1.0 - t / GUN_ON, 0.0)))
		lib.add_animation("gun_idle", _build(idle, sk, 2.4, 12, func(k: Dictionary, t: float) -> Array: return _gun_pose(k, 1.0, 0.0, 0.006 * sin(t / 2.4 * TAU))))
		lib.add_animation("gun_fire", _build(idle, sk, 0.24, 8, func(k: Dictionary, t: float) -> Array: return _gun_pose(k, 1.0, 1.0 - smoothstep(0.03, 0.2, t) if t > 0.03 else t / 0.03)))
		for n in ["gun_idle", "gun_fire"]:
			lib.get_animation(n).loop_mode = Animation.LOOP_LINEAR


static func _hip_at(a: Animation, sk: Skeleton3D) -> float:
	for t in a.get_track_count():
		if a.track_get_type(t) == Animation.TYPE_POSITION_3D and a.track_get_path(t).get_concatenated_subnames() == "pelvis":
			return (sk.get_bone_global_rest(sk.get_bone_parent(sk.find_bone("pelvis"))) * a.position_track_interpolate(t, 0.0)).y
	return INF


static func _crouch(src: Animation, sk: Skeleton3D, kind: String, hip: float, down: float, lean: float) -> Animation:
	var out: Animation = src.duplicate(true)
	var ducks := kind.begins_with("duck")
	var kneels := kind.ends_with("_low")
	out.length = DUCK_TIME if ducks else src.length
	var prefix := ""
	var pos := {}
	var rot := {}
	for t in src.get_track_count():
		var path := src.track_get_path(t)
		var b := sk.find_bone(path.get_concatenated_subnames())
		prefix = String(path.get_concatenated_names())
		if src.track_get_type(t) == Animation.TYPE_POSITION_3D:
			pos[b] = t
		elif src.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			rot[b] = t
	var id := {}
	for n in ["pelvis", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r", "prop_r", "prop_l"]:
		id[n] = sk.find_bone(n)
	var keyed := ["pelvis", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r", "prop_r", "prop_l"].filter(func(n): return id[n] >= 0)
	for t in range(out.get_track_count() - 1, -1, -1):
		var b := sk.find_bone(out.track_get_path(t).get_concatenated_subnames())
		if ducks or keyed.any(func(n): return id[n] == b):
			out.remove_track(t)
	var tr := {}
	if ducks:            # the arms and the back hold the first pose of the clip
		for b in rot:
			if not keyed.any(func(n): return id[n] == b):
				var t0 := out.add_track(Animation.TYPE_ROTATION_3D)
				out.track_set_path(t0, NodePath(prefix + ":" + sk.get_bone_name(b)))
				out.rotation_track_insert_key(t0, 0.0, src.rotation_track_interpolate(rot[b], 0.0))
	for n in keyed:
		var p := NodePath(prefix + ":" + n)
		tr[n] = [out.add_track(Animation.TYPE_ROTATION_3D), -1]
		out.track_set_path(tr[n][0], p)
		if n in ["pelvis", "prop_l", "prop_r"]:
			tr[n][1] = out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(tr[n][1], p)
	var steps := int(round(out.length * 20.0))
	for i in steps + 1:
		var t := out.length * i / steps
		var g := _pose(src, sk, pos, rot, 0.0 if ducks else t)
		var k := 1.0
		if ducks:
			k = smoothstep(0.0, 0.2, t) * (1.0 - smoothstep(0.6, 0.8, t))
		var pel: Transform3D = g[id["pelvis"]]
		var want := (1.0 - (KNEEL + (down - KNEEL) * k if kneels else down)) * hip
		var h := maxf(pel.origin.y - want, 0.0) * (1.0 if kneels else k)
		var c := pel.origin
		var move := Transform3D(Basis(Vector3.RIGHT, lean * (k if ducks else 0.0)), Vector3.ZERO)
		move = Transform3D(Basis.IDENTITY, c + Vector3(0, -h, 0)) * move * Transform3D(Basis.IDENTITY, -c)
		var now := {"pelvis": move * pel}
		for n in ["prop_r", "prop_l"]:
			if id[n] >= 0:
				now[n] = move * g[id[n]] if g[id[n]].origin.y > -0.5 else g[id[n]]
		for side in ["l", "r"]:
			var th: Transform3D = g[id["thigh_" + side]]
			var ca: Transform3D = g[id["calf_" + side]]
			var fo: Transform3D = g[id["foot_" + side]]
			var hipj := move * th.origin
			var foot := fo
			var pole := Vector3(0.35 if side == "l" else -0.35, 0.25, 1.0)
			if kneels:
				var x := hipj.x + (0.06 if side == "l" else -0.06) * hip
				if side == "l":        # flat on the ground in front
					foot.origin = Vector3(x, fo.origin.y, c.z + 0.36 * hip)
					pole = Vector3(0.15, 0.6, 1.0)
				else:                  # the knee on the ground, the foot behind on its toes
					foot = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(62)) * fo.basis, Vector3(x, 0.15 * hip, c.z - 0.42 * hip))
					pole = Vector3(-0.1, -1.0, 0.75)
			var r := _leg(th, ca, fo, hipj, foot.origin, pole)
			now["thigh_" + side] = r[0]
			now["calf_" + side] = r[1]
			now["foot_" + side] = foot
		for n in keyed:
			var par := sk.get_bone_parent(id[n])
			var pg := Transform3D.IDENTITY
			if par >= 0:
				pg = now[sk.get_bone_name(par)] if now.has(sk.get_bone_name(par)) else g[par]
			var local: Transform3D = pg.affine_inverse() * now[n]
			out.rotation_track_insert_key(tr[n][0], t, local.basis.get_rotation_quaternion())
			if tr[n][1] >= 0:
				out.position_track_insert_key(tr[n][1], t, local.origin)
	return out


## Bone poses in skeleton space at time t.
static func _pose(a: Animation, sk: Skeleton3D, pos: Dictionary, rot: Dictionary, t: float) -> Array:
	var g := []
	for b in sk.get_bone_count():
		var l := sk.get_bone_rest(b)
		if rot.has(b):
			l.basis = Basis(a.rotation_track_interpolate(rot[b], t))
		if pos.has(b):
			l.origin = a.position_track_interpolate(pos[b], t)
		var par := sk.get_bone_parent(b)
		g.append(g[par] * l if par >= 0 else l)
	return g


## Two-bone reach from the hip to the ankle with the knee towards `pole`; each bone keeps its twist.
static func _leg(th: Transform3D, ca: Transform3D, fo: Transform3D, hipj: Vector3, ankle: Vector3, pole: Vector3) -> Array:
	var a := th.origin.distance_to(ca.origin)
	var b := ca.origin.distance_to(fo.origin)
	var to := ankle - hipj
	var d := clampf(to.length(), absf(a - b) + 0.02, a + b - 0.005)
	var dir := to.normalized()
	var along := (a * a - b * b + d * d) / (2.0 * d)
	var side := (pole - dir * pole.dot(dir)).normalized()
	var knee := hipj + dir * along + side * sqrt(maxf(a * a - along * along, 0.0))
	var t1 := Basis(Quaternion((ca.origin - th.origin).normalized(), (knee - hipj).normalized())) * th.basis
	var t2 := Basis(Quaternion((fo.origin - ca.origin).normalized(), (hipj + dir * d - knee).normalized())) * ca.basis
	return [Transform3D(t1, hipj), Transform3D(t2, knee)]


## A line of keys [time, a, b, ...] read at `t`, eased between them.
static func _at(keys: Array, t: float, k: int) -> float:
	for i in range(1, keys.size()):
		if t <= keys[i][0]:
			return lerpf(keys[i - 1][k], keys[i][k], smoothstep(keys[i - 1][0], keys[i][0], t))
	return keys[-1][k]


## Left hand on the wall, right foot up beside it, the left leg over, down on the left foot. The right hand keeps the weapon.
static func _climb(src: Animation, sk: Skeleton3D) -> Animation:
	var pos := {}
	var rot := {}
	var prefix := ""
	for t in src.get_track_count():
		var b := sk.find_bone(src.track_get_path(t).get_concatenated_subnames())
		prefix = String(src.track_get_path(t).get_concatenated_names())
		if src.track_get_type(t) == Animation.TYPE_POSITION_3D:
			pos[b] = t
		elif src.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			rot[b] = t
	var g := _pose(src, sk, pos, rot, 0.0)
	var out := Animation.new()
	out.length = 1.0
	var id := {}
	for n in ["pelvis", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r", "upperarm_l", "lowerarm_l", "hand_l", "upperarm_r", "prop_r", "prop_l"]:
		if sk.find_bone(n) >= 0:
			id[n] = sk.find_bone(n)
	var tr := {}
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b)
		if not id.has(n) and not rot.has(b):
			continue
		tr[b] = [out.add_track(Animation.TYPE_ROTATION_3D), -1]
		out.track_set_path(tr[b][0], NodePath(prefix + ":" + n))
		if n in ["pelvis", "prop_l", "prop_r"]:
			tr[b][1] = out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(tr[b][1], NodePath(prefix + ":" + n))
		if not id.has(n):
			out.rotation_track_insert_key(tr[b][0], 0.0, src.rotation_track_interpolate(rot[b], 0.0))
	var upper := []                # everything that moves with the pelvis
	for b in sk.get_bone_count():
		var up := b
		while up >= 0 and up != id["pelvis"]:
			up = sk.get_bone_parent(up)
		upper.append(up >= 0 or sk.get_bone_name(b) in ["prop_l", "prop_r"])
	var c: Vector3 = g[id["pelvis"]].origin
	var tip := sk.find_bone("muzzle")
	var more := 1.8 if tip >= 0 and (g[tip].origin.y < c.y * 0.5 or g[tip].origin.y > c.y * 1.5) else 1.0      # a hoe or staff held upright has to come up higher
	for i in 25:
		var t := i / 24.0
		var root := lerpf(-REACH, REACH, t)
		var turn := Basis(Vector3.RIGHT, deg_to_rad(_at(CLIMB_LEAN, t, 1)))
		var move := Transform3D(Basis.IDENTITY, c + Vector3(0, _at(CLIMB_HIP, t, 1), _at(CLIMB_HIP, t, 2) - root)) * Transform3D(turn, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -c)
		var now := []
		for b in sk.get_bone_count():
			now.append(move * g[b] if upper[b] and (g[b].origin.y > -0.5) else g[b])
		var joint: Vector3 = move * g[id["upperarm_r"]].origin
		var lift := Transform3D(Basis.IDENTITY, joint) * Transform3D(Basis(Vector3.RIGHT, -deg_to_rad(_at(CLIMB_ARM, t, 1) * more)), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -joint)
		for n in ["upperarm_r", "prop_r"]:
			if id.has(n) and g[id[n]].origin.y > -0.5:
				now[id[n]] = lift * now[id[n]]
		for side in ["l", "r"]:
			var th: Transform3D = g[id["thigh_" + side]]
			var fo: Transform3D = g[id["foot_" + side]]
			var out_x := 1.0 if side == "l" else -1.0
			var y := _at(CLIMB_FOOT[side], t, 1)
			var x: float = fo.origin.x + out_x * 0.1 * clampf(y, 0.0, 1.0)
			var foot := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(_at(CLIMB_FOOT[side], t, 3))) * fo.basis, Vector3(x, y, _at(CLIMB_FOOT[side], t, 2) - root))
			var r := _leg(th, g[id["calf_" + side]], fo, move * th.origin, foot.origin, Vector3(0.45 * out_x, 0.35, 1.0))
			now[id["thigh_" + side]] = r[0]
			now[id["calf_" + side]] = r[1]
			# an ankle out of reach stays on the leg
			var knee: Vector3 = r[1].origin
			var low: float = g[id["calf_" + side]].origin.distance_to(fo.origin)
			foot.origin = knee + (foot.origin - knee).normalized() * low
			now[id["foot_" + side]] = foot
		var k := _at(CLIMB_HAND, t, 1)
		var ua := id["upperarm_l"] as int
		var la := id["lowerarm_l"] as int
		var ha := id["hand_l"] as int
		var free: Transform3D = move * g[ha]
		var at := free.origin.lerp(HAND_AT - Vector3(0, 0, root), k)
		var a := _leg(move * g[ua], move * g[la], free, move * g[ua].origin, at, Vector3(0.6, -0.3, -0.7))
		now[ua] = a[0]
		now[la] = a[1]
		now[ha] = Transform3D(a[1].basis * (g[la].basis.inverse() * g[ha].basis), a[1].origin + (at - a[1].origin).normalized() * g[la].origin.distance_to(g[ha].origin))
		for n in id:
			var b: int = id[n]
			var par := sk.get_bone_parent(b)
			var local: Transform3D = (now[par] if par >= 0 else Transform3D.IDENTITY).affine_inverse() * now[b]
			out.rotation_track_insert_key(tr[b][0], t, local.basis.get_rotation_quaternion())
			if tr[b][1] >= 0:
				out.position_track_insert_key(tr[b][1], t, local.origin)
	return out


# ---------------------------------------------------------------- the basic infantry: grenade and gun
## The left hand throws, the right one keeps the weapon. The grenade leaves the hand at data/abilities.json "grenade" release (0.5 s).
const THROW_TIME := 0.9
const THROW_YAW := [[0.0, 0.0], [0.12, 8.0], [0.34, 48.0], [0.5, -14.0], [0.62, -30.0], [0.72, -22.0], [0.9, 0.0]]
const THROW_LEAN := [[0.0, 0.0], [0.12, 6.0], [0.34, -14.0], [0.5, 12.0], [0.62, 26.0], [0.74, 14.0], [0.9, 0.0]]
const THROW_HIP := [[0.0, 0.0, 0.0], [0.34, -0.07, -0.14], [0.5, -0.02, 0.1], [0.64, -0.08, 0.2], [0.9, 0.0, 0.0]]                        # up, forward
const THROW_FOOT := {"r": [[0.0, 0.0, 0.0], [0.16, 0.1, 0.18], [0.32, 0.0, 0.34], [0.68, 0.0, 0.34], [0.8, 0.07, 0.15], [0.9, 0.0, 0.0]],
	"l": [[0.0, 0.0, 0.0], [0.12, 0.0, -0.08], [0.24, 0.0, -0.16], [0.5, 0.0, -0.16], [0.7, 0.02, -0.12], [0.9, 0.0, 0.0]]}
const THROW_HAND := [[0.0, 0.05, -0.45, 0.2], [0.12, 0.08, -0.58, 0.02], [0.24, 0.32, -0.15, -0.45], [0.36, 0.3, 0.32, -0.46], [0.44, 0.16, 0.6, -0.12],
	[0.5, 0.05, 0.56, 0.38], [0.58, -0.05, 0.2, 0.62], [0.7, -0.1, -0.35, 0.5], [0.9, 0.0, -0.4, 0.35]]      # from the shoulder, turned with the chest
const THROW_FREE := [[0.0, 0.0], [0.12, 1.0], [0.68, 1.0], [0.9, 0.0]]
## Behind a manual gun (ub_gun, cc_gun): where its two grips are, in metres from the gunner's feet (x to his left, z forward), and how far
## behind them his wrists stay.
const GRIP := Vector3(0.2, 1.33, 0.33)
const WRIST := 0.12
const GUN_ON := 0.6


## A clip from the first pose of `src`. `pose` gets {sk, g, id, t...} and returns the pose of all bones in skeleton space.
static func _build(src: Animation, sk: Skeleton3D, length: float, steps: int, pose: Callable) -> Animation:
	var pos := {}
	var rot := {}
	var prefix := ""
	for t in src.get_track_count():
		var b := sk.find_bone(src.track_get_path(t).get_concatenated_subnames())
		prefix = String(src.track_get_path(t).get_concatenated_names())
		if src.track_get_type(t) == Animation.TYPE_POSITION_3D:
			pos[b] = t
		elif src.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			rot[b] = t
	var k := {"sk": sk, "g": _pose(src, sk, pos, rot, 0.0), "id": {}, "upper": []}
	for n in ["pelvis", "spine_03", "thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r", "upperarm_l", "lowerarm_l", "hand_l", "upperarm_r", "lowerarm_r", "hand_r", "prop_r", "prop_l"]:
		if sk.find_bone(n) >= 0:
			k["id"][n] = sk.find_bone(n)
	for b in sk.get_bone_count():
		var up := b
		while up >= 0 and up != k["id"]["pelvis"]:
			up = sk.get_bone_parent(up)
		k["upper"].append(up >= 0 or sk.get_bone_name(b) in ["prop_l", "prop_r"])
	var out := Animation.new()
	out.length = length
	var tr := {}
	for b in sk.get_bone_count():
		var n := sk.get_bone_name(b)
		var keyed: bool = k["id"].has(n)
		if not keyed and not rot.has(b):
			continue
		tr[b] = [out.add_track(Animation.TYPE_ROTATION_3D), -1]
		out.track_set_path(tr[b][0], NodePath(prefix + ":" + n))
		if n in ["pelvis", "prop_l", "prop_r"]:
			tr[b][1] = out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(tr[b][1], NodePath(prefix + ":" + n))
		if not keyed:
			out.rotation_track_insert_key(tr[b][0], 0.0, src.rotation_track_interpolate(rot[b], 0.0))
	for i in steps + 1:
		var t := length * i / steps
		var now: Array = pose.call(k, t)
		for n in k["id"]:
			var b: int = k["id"][n]
			var par := sk.get_bone_parent(b)
			var local: Transform3D = (now[par] if par >= 0 else Transform3D.IDENTITY).affine_inverse() * now[b]
			out.rotation_track_insert_key(tr[b][0], t, local.basis.get_rotation_quaternion())
			if tr[b][1] >= 0:
				out.position_track_insert_key(tr[b][1], t, local.origin)
	return out


static func _line(keys: Array, t: float, k: int) -> float:
	for i in range(1, keys.size()):
		if t <= keys[i][0]:
			return lerpf(keys[i - 1][k], keys[i][k], inverse_lerp(keys[i - 1][0], keys[i][0], t))
	return keys[-1][k]


## The body above the hips turned by `turn` and moved by `shift`, the feet moved by `feet` {l, r}: Vector3.
static func _body(k: Dictionary, turn: Basis, shift: Vector3, feet: Dictionary) -> Array:
	var g: Array = k["g"]
	var id: Dictionary = k["id"]
	var c: Vector3 = g[id["pelvis"]].origin
	var move := Transform3D(Basis.IDENTITY, c + shift) * Transform3D(turn, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -c)
	var now := []
	for b in g.size():
		now.append(move * g[b] if k["upper"][b] and g[b].origin.y > -0.5 else g[b])
	for side in ["l", "r"]:
		var th: Transform3D = g[id["thigh_" + side]]
		var fo: Transform3D = g[id["foot_" + side]]
		var at: Vector3 = fo.origin + feet[side]
		var r := _leg(th, g[id["calf_" + side]], fo, move * th.origin, at, Vector3(0.3 if side == "l" else -0.3, 0.1, 1.0))
		now[id["thigh_" + side]] = r[0]
		now[id["calf_" + side]] = r[1]
		var low: float = g[id["calf_" + side]].origin.distance_to(fo.origin)
		now[id["foot_" + side]] = Transform3D(fo.basis, r[1].origin + (at - r[1].origin).normalized() * low)
	return now


static func _reach(now: Array, k: Dictionary, side: String, at: Vector3, pole: Vector3) -> void:
	var id: Dictionary = k["id"]
	var ua: Transform3D = now[id["upperarm_" + side]]
	var la: Transform3D = now[id["lowerarm_" + side]]
	var ha: Transform3D = now[id["hand_" + side]]
	var a := _leg(ua, la, ha, ua.origin, at, pole)
	now[id["upperarm_" + side]] = a[0]
	now[id["lowerarm_" + side]] = a[1]
	now[id["hand_" + side]] = Transform3D(a[1].basis * (la.basis.inverse() * ha.basis), a[1].origin + (at - a[1].origin).normalized() * la.origin.distance_to(ha.origin))


static func _throw_pose(k: Dictionary, t: float) -> Array:
	var turn := Basis(Vector3.UP, deg_to_rad(_at(THROW_YAW, t, 1))) * Basis(Vector3.RIGHT, deg_to_rad(_at(THROW_LEAN, t, 1)))
	var feet := {}
	for side in ["l", "r"]:
		feet[side] = Vector3(0, _at(THROW_FOOT[side], t, 1), _at(THROW_FOOT[side], t, 2))
	var now := _body(k, turn, Vector3(0, _at(THROW_HIP, t, 1), _at(THROW_HIP, t, 2)), feet)
	var id: Dictionary = k["id"]
	var to: Vector3 = now[id["upperarm_l"]].origin + turn * Vector3(_line(THROW_HAND, t, 1), _line(THROW_HAND, t, 2), _line(THROW_HAND, t, 3))
	_reach(now, k, "l", now[id["hand_l"]].origin.lerp(to, _at(THROW_FREE, t, 1)), turn * Vector3(0.8, -0.35, -0.2))
	return now


## `on`: 0 standing with his weapon in hand, 1 both hands on the grips and the weapon on his back. `kick`: the recoil, 0 to 1.
static func _gun_pose(k: Dictionary, on: float, kick: float, breath := 0.0) -> Array:
	var id: Dictionary = k["id"]
	var g: Array = k["g"]
	var s := smoothstep(0.0, 1.0, on)
	var turn := Basis(Vector3.RIGHT, deg_to_rad(5.0 * s - 4.0 * kick))
	var now := _body(k, turn, Vector3(0, (-0.07 + breath) * s, -0.05 * s - 0.045 * kick), {"l": Vector3(0.03, 0, 0.2) * s, "r": Vector3(-0.05, 0, -0.24) * s})
	# the weapon over the shoulder onto the back
	var prop: Transform3D = now[id["prop_r"]]
	var mz: int = k["sk"].find_bone("muzzle")
	var axis: Vector3 = (g[mz].origin - g[id["prop_r"]].origin).normalized() if mz >= 0 else Vector3(0, 0, 1)
	var chest: Transform3D = now[id["spine_03"]]
	var want: Vector3 = turn * Vector3(0.5, 0.86, 0.0)
	var back := Transform3D(Basis(Quaternion(axis, want)) * g[id["prop_r"]].basis, chest.origin + turn * Vector3(-0.12, -0.2, -0.27))
	var w := smoothstep(0.05, 0.6, on)
	var hold: Transform3D = prop.affine_inverse() * now[id["hand_r"]]
	prop = Transform3D(Basis(prop.basis.get_rotation_quaternion().slerp(back.basis.get_rotation_quaternion(), w)),
		prop.origin.lerp(back.origin, w) + Vector3(-0.3, 0.25, 0.0) * sin(w * PI))
	now[id["prop_r"]] = prop
	var grip := GRIP + Vector3(0, 0, -WRIST - 0.035 * kick)
	_reach(now, k, "l", now[id["hand_l"]].origin.lerp(grip, smoothstep(0.1, 0.55, on)), Vector3(0.8, -0.6, -0.5))
	_reach(now, k, "r", (prop * hold).origin.lerp(Vector3(-grip.x, grip.y, grip.z), smoothstep(0.5, 1.0, on)), Vector3(-0.8, -0.6, -0.5))
	return now
