extends Node3D
## What is left of a barricade that was shot down (owner: structures): a low heap along each arm, and loose pieces that fall from the wall
## or are thrown a little way and stay where they land. Only looks: no cover, nothing in the way. Made by structure_node.collapse().
## Two draws for the loose pieces of a cell, however many; nothing runs any more once they lie still.
const G := 14.0
# side -> [the many small ones, the few long ones]: [model, material, how many a metre, half its thickness, how far they fly]
const BITS := {
	"ub": [["barr_ub_bit1", "sandbag", 2.6, 0.10, 1.5], ["barr_ub_bit2", "planks", 0.8, 0.04, 2.3]],
	"cc": [["barr_cc_bit1", "oldconc", 2.2, 0.11, 1.7], ["barr_cc_bit2", "dplate", 0.7, 0.04, 2.1]],
}
const FLAT := {"ub": 1.0, "cc": 0.85}

var _sets: Array = []        # [MultiMesh, pieces]
var _low: Array = []         # [heap, its full basis]
var _t := 0.0
var _end := 0.0

## heap: with the low heap; turrets have a ruin of their own and only throw pieces.
## arms: [transform of the arm in the world (+X along it), its length]. push: where the last shot went. moving: false = already lying there.
func setup(w: Node, side: String, arms: Array, push: Vector3, moving: bool, heap := true) -> void:
	var r := RandomNumberGenerator.new()
	r.randomize()
	push.y = 0.0
	push = push.normalized()
	for a in (arms if heap else []):
		var xf: Transform3D = a[0]
		var n: Node3D = w.structures.make("barr_%s_low" % side)
		add_child(n)
		var b := xf.basis * Basis.from_scale(Vector3(float(a[1]) / 2.0, FLAT[side], 1.0))
		n.global_transform = Transform3D(b, xf.origin)
		for p in n.parts: p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_low.append([n, n.basis])
	for bit in BITS[side]:
		var list: Array = []
		for a in arms:
			var xf: Transform3D = a[0]
			for i in maxi(1, roundi(float(a[1]) * bit[2])):
				var from := xf * Vector3(r.randf_range(0.05, 1.0) * float(a[1]), r.randf_range(0.35, 0.95), r.randf_range(-0.3, 0.3))
				var out := Vector3(r.randf_range(-1, 1), 0, r.randf_range(-1, 1)) + push * 0.55
				var to := from + out * float(bit[4]) * r.randf_range(0.35, 1.0)
				var slope: Vector3 = w.normal_at(to)
				var over: float = 0.10 if absf((xf.affine_inverse() * to).z) < 0.5 else 0.0       # on the heap
				to.y = w.ground_at(to) + float(bit[3]) + over
				var lie := Basis(Quaternion(Vector3.UP, slope)) if slope.y < 0.9999 else Basis.IDENTITY
				lie = lie * Basis(Vector3.UP, r.randf() * TAU) * Basis(Vector3.RIGHT, r.randf_range(-0.2, 0.2))
				var size := r.randf_range(0.8, 1.1)
				list.append({"a": from - global_position, "b": to - global_position, "qa": xf.basis.orthonormalized().get_rotation_quaternion() if xf.basis.determinant() > 0.0 else Quaternion.IDENTITY,
					"qb": lie.get_rotation_quaternion(), "size": size, "wait": r.randf_range(0.0, 0.10), "time": 0.35 + 0.22 * Vector2(to.x - from.x, to.z - from.z).length() * r.randf_range(0.8, 1.2),
					"axis": Vector3(r.randf_range(-1, 1), r.randf_range(-0.3, 0.3), r.randf_range(-1, 1)).normalized(), "spin": r.randf_range(2.0, 7.0)})
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = w.structures.mesh_of(bit[0])
		mm.instance_count = list.size()
		for i in list.size():
			var v := r.randf_range(0.72, 1.0)
			mm.set_instance_color(i, Color(v, v * r.randf_range(0.95, 1.0), v * r.randf_range(0.9, 1.0)))
			_end = maxf(_end, list[i].wait + list[i].time)
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = w.structures.material(bit[1])
		mi.custom_aabb = AABB(Vector3(-7, -3, -7), Vector3(14, 7, 14))
		add_child(mi)
		_sets.append([mm, list])
	_t = 0.0 if moving else 99.0
	_place()
	set_process(moving)

func _process(dt: float) -> void:
	_t += dt
	_place()
	if _t > _end:
		_sets.clear()
		_low.clear()
		set_process(false)

func _place() -> void:
	for q in _low:
		q[0].basis = q[1] * Basis.from_scale(Vector3(1, clampf(0.35 + _t * 2.6, 0.0, 1.0), 1))
	for s in _sets:
		for i in s[1].size():
			var p: Dictionary = s[1][i]
			var T: float = p.time
			var t := clampf(_t - p.wait, 0.0, T)
			var u := t / T
			var at: Vector3 = p.a.lerp(p.b, u)
			at.y = p.a.y + ((p.b.y - p.a.y) / T + G * T * 0.5) * t - G * t * t * 0.5
			var rot: Quaternion = p.qa.slerp(p.qb, u) * Quaternion(p.axis, p.spin * (1.0 - u) * u * 2.0)
			s[0].set_instance_transform(i, Transform3D(Basis(rot).scaled(Vector3.ONE * p.size), at))
