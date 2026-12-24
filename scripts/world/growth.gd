extends Node3D
## What grows round a post, a farm or a datacenter (owner: structures; models camp_*: tools/blender/structures_base.py). Made by structure_node.set_growth().
## One mesh per step, bent to the ground once when it appears; the ground itself: trodden paths and boards (Unbound), plates and lit seams (Concord).
const CAMP := {"ub_post": "camp_ub_post", "cc_post": "camp_cc_post", "ub_farm": "camp_ub_farm", "cc_datacenter": "camp_cc_data"}

var _w: Node
var _camp: Node3D
var _side := "ub"
var _wide := false               # farm, datacenter
var _step := 0
var _lit := true
var _bent := {}
var _walk: Array = []            # points of the ways, in groups by step
var _seams: Array = []
var _boards: Array = []          # [MultiMeshInstance3D, step]

func setup(w: Node, building: String) -> void:
	_w = w
	_side = building.substr(0, 2)
	_wide = not building.ends_with("post")
	_camp = w.structures.make(CAMP[building])
	add_child(_camp)
	_camp.set_process(false)
	for p in _camp.parts:
		p.visible = false
		if "glow" in str(p.name): p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# ways: out of the building toward the camera's side and one to the back
	var r0 := 6.3 if _wide else 2.3
	var r1 := 9.0 if _wide else 5.4
	_walk = [[[Vector2(0.4, r0), Vector2(0.1, r1)], [Vector2(r0, -0.6), Vector2(r1, -0.2)]], [[Vector2(-r0, 0.4), Vector2(-r1, 0.0)], [Vector2(0.4, r0), Vector2(r0, -0.6)]]]

func set_lit(on: bool) -> void:
	_lit = on
	for p in _camp.parts: _show(p)
	for m in _seams: m.transparency = 0.0 if on else 0.9

func _show(p: MeshInstance3D) -> void:
	p.visible = int(str(p.name)[1]) <= _step and (_lit or _side == "ub" or not "glow" in str(p.name))

func set_step(n: int) -> void:
	if n == _step: return
	var old := _step
	_step = n
	var wait := 0.0
	for p in _camp.parts:
		var s := int(str(p.name)[1])
		if s > old and s <= n:
			if not _bent.has(p): _bend(p)
			p.scale = Vector3(1, 0.03, 1)
			p.create_tween().tween_property(p, "scale", Vector3.ONE, 0.7).set_delay(wait).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
			wait += 0.12
		_show(p)
	for s in range(old + 1, n + 1):
		if s <= _walk.size(): _ways(s)
	for b in _boards: b[0].visible = b[1] <= n

## Heights every metre, smoothed between: fences and pipes follow the ground, crates only lean a little.
func _bend(p: MeshInstance3D) -> void:
	_bent[p] = true
	var h := {}
	var to: Transform3D = global_transform.affine_inverse()
	var at := func(x: int, z: int) -> float:
		var k := Vector2i(x, z)
		if not h.has(k): h[k] = clampf((to * Vector3(0, _w.ground_at(global_transform * Vector3(x, 0, z)), 0)).y, -1.2, 1.2)
		return h[k]
	var out := ArrayMesh.new()
	for s in p.mesh.get_surface_count():
		var a: Array = p.mesh.surface_get_arrays(s)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		for i in v.size():
			var x := floori(v[i].x); var z := floori(v[i].z)
			var fx := v[i].x - x; var fz := v[i].z - z
			v[i].y += lerpf(lerpf(at.call(x, z), at.call(x + 1, z), fx), lerpf(at.call(x, z + 1), at.call(x + 1, z + 1), fx), fz)
		a[Mesh.ARRAY_VERTEX] = v
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	var mats: Array = []
	for s in out.get_surface_count(): mats.append(p.get_surface_override_material(s))
	p.mesh = out
	for s in mats.size(): p.set_surface_override_material(s, mats[s])

func _free_spot(g: Vector3) -> bool:
	return _w.dug_dist(g) > 2.6 and _w.normal_at(g).y > 0.975 and not _w.kind_at(g) in [_w.K.WATER, _w.K.BRIDGE]

func _ways(s: int) -> void:
	var places: Array = []               # [world position, direction, distance along]
	for way in _walk[s - 1]:
		var a: Vector2 = way[0]; var b: Vector2 = way[1]
		var n := maxi(1, roundi((b - a).length() / (0.7 if _side == "ub" else 1.36)))
		for i in n + 1:
			var q := a.lerp(b, float(i) / n) + (Vector2(-(b - a).y, (b - a).x).normalized() * 0.18 * sin(i * 1.9) if _side == "ub" else Vector2.ZERO)
			var g: Vector3 = global_transform * Vector3(q.x, 0, q.y)
			if _free_spot(g): places.append([g, (b - a).normalized(), i])
	if _side == "ub":
		for q in places: _w.carve(q[0], 0.75, 0.04, 0.4)
		_lay(_w.structures.mesh_of("duckboard"), "planks_dark", places.filter(func(q): return q[2] % 3 == 1), s, 0.0, Vector3(0.8, 1, 0.8))
	else:
		_lay(_w.structures.mesh_of("ground_plate"), "dmetal", places, s, 0.0, Vector3(1.2, 1, 0.9))
		var seam := BoxMesh.new()
		seam.size = Vector3(1.3, 0.02, 0.05)
		_lay(seam, "glow", places, s, 0.06, Vector3.ONE)

func _lay(mesh: Mesh, mat: String, places: Array, s: int, up: float, size: Vector3) -> void:
	if places.is_empty(): return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = places.size()
	for i in places.size():
		var g: Vector3 = places[i][0]
		var d := Vector3(places[i][1].x, 0, places[i][1].y)
		var nrm: Vector3 = _w.normal_at(g)
		var z := (global_basis * d).normalized().cross(nrm).normalized()
		var b := Basis(nrm.cross(z), nrm, z).scaled_local(size)
		g.y = _w.ground_at(g) + 0.02
		mm.set_instance_transform(i, global_transform.affine_inverse() * Transform3D(b, g + nrm * up))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = _w.structures.material(mat)
	if mat == "glow": _seams.append(mi)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.position.y = -0.2
	mi.create_tween().tween_property(mi, "position:y", 0.0, 0.5).set_delay(0.2)
	_boards.append([mi, s])
