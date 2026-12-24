extends Node3D
## The dead of a match (owner: units). They stay until the match ends. One of these hangs under Fx.layer and goes with it.
##
## A dead unit is first a whole model (ragdoll or death clip). Once it and its torn-off limbs lie still, everything of it (body,
## limbs, dropped weapon) becomes one plain mesh in its final pose, made on a worker thread from the simplified pieces the import
## leaves in the skeleton's metadata "corpse"; model, skeleton and physics are freed. Small debris goes into two MultiMeshes.
## Bodies sink with the ground when it is dug, make way for a building, and what fell unseen shows when its cell is first seen.
## After a while they darken: every instance knows its time of death, the shader does the rest (`died`, `now` in unit.gdshader).

const NAME := "Bodies"
const GIB_LIMBS := {"arm_l": 1 << 1, "arm_r": 1 << 2, "leg_l": 1 << 3, "leg_r": 1 << 4, "head": 1 << 5}
const PROP_BIT := 1 << 6
const OWN_NODE := ["prop_shovel", "prop_crystal"]
const FAR_ERROR := 0.09        ## metres; the renderer takes the far triangles once this is about a pixel
const MAX_TASKS := 3
const LOOK_PER_FRAME := 40     ## bodies whose ground and visibility are looked at each frame

var held := []                 # {model, t, unseen, afloat}: still whole
var lying := []                # {node, c, h, up, solid, seen, afloat}
var made_ms := 0.0             # slowest single step on the main thread, for the bench
var _tasks := []               # [task id, job]
var _next := 0
var _mats := {}                # materials in use, they get the clock
var _tick := 0.0
var _own_clock := 0.0
var _fx: Node
var _world: Node
var _game: Node
var _debris := {}              # "gib" or "scrap" -> {mm, list}


static func at(layer: Node) -> Node3D:
	var b := layer.get_node_or_null(NAME)
	if b == null:
		b = load("res://scripts/art/bodies.gd").new()
		b.name = NAME
		layer.add_child(b)
	return b


func _ready() -> void:
	top_level = true
	_fx = get_node_or_null("/root/Fx")
	_world = get_node_or_null("/root/World")
	var g := get_parent().get_parent()
	if g != null and "factions" in g and "map" in g:
		_game = g


## The same clock as the blood's.
func now() -> float:
	if _fx != null and _fx.has_method("now"):
		return _fx.now()
	return _fx._now if _fx != null and "_now" in _fx else _own_clock


func count() -> int:
	return held.size() + _tasks.size() + lying.size()


func nodes() -> Array:
	return held.map(func(q): return q.model) + lying.map(func(e): return e.node)


## Takes over a dead unit model (already lying or falling). age: seconds it is ahead in darkening (burnt wrecks).
func take(model: Node3D, unseen := false, age := 0.0, afloat := false) -> void:
	model.set_died(now() - age)
	if unseen:
		model.visible = false
	held.append({"model": model, "t": 0.0, "unseen": unseen, "afloat": afloat})


func _process(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	_own_clock += dt
	_tick -= dt
	if _tick <= 0.0:
		_tick = 0.2
		for m: ShaderMaterial in _mats:
			m.set_shader_parameter("now", now())
	for i in range(held.size() - 1, -1, -1):
		var q: Dictionary = held[i]
		if not is_instance_valid(q.model):
			held.remove_at(i)
			continue
		q.t += dt
		if _tasks.size() < MAX_TASKS and q.model.at_rest(q.t):
			held.remove_at(i)
			_start(q)
			break
	for i in _tasks.size():
		if WorkerThreadPool.is_task_completed(_tasks[i][0]):
			WorkerThreadPool.wait_for_task_completion(_tasks[i][0])
			var job: Dictionary = _tasks[i][1]
			_tasks.remove_at(i)
			_lay(job)
			break
	for i in mini(LOOK_PER_FRAME, lying.size()):
		_next = (_next + 1) % lying.size()
		if not _look(lying[_next]):
			lying[_next].node.queue_free()
			lying[_next] = lying[-1]
			lying.pop_back()
			if lying.is_empty():
				break
	made_ms = maxf(made_ms, (Time.get_ticks_usec() - t0) / 1000.0)


func _exit_tree() -> void:
	for t in _tasks:
		WorkerThreadPool.wait_for_task_completion(t[0])
	_tasks.clear()


## Collects the poses on the main thread, hands the vertices to a worker.
func _start(q: Dictionary) -> void:
	var m: Node3D = q.model
	var c: Vector3 = m.pelvis_position()
	c.y = _ground(c, m.global_position.y)
	var job := {"q": q, "c": c, "pieces": m.corpse_pieces(c), "out": []}
	_tasks.append([WorkerThreadPool.add_task(_skin.bind(job), false, "body"), job])


## Worker thread: [arrays, matrix per bone] of every piece -> one set of arrays.
static func _skin(job: Dictionary) -> void:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var tg := PackedFloat32Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var near := PackedInt32Array()
	var far := PackedInt32Array()
	for p in job.pieces:
		var a: Array = p[0]
		var mats: Array = p[1]
		var sv: PackedVector3Array = a[0]
		var sn: PackedVector3Array = a[1]
		var st: PackedFloat32Array = a[2]
		var sb: PackedInt32Array = a[5]
		var sw: PackedFloat32Array = a[6]
		var base := v.size()
		var rigid := mats.size() == 1
		for i in sv.size():
			var k := i * 4
			var x := Transform3D()
			if rigid:
				x = mats[0]
			elif sw[k] > 0.98:
				x = mats[sb[k]]
			else:
				var bx := Vector3.ZERO
				var by := Vector3.ZERO
				var bz := Vector3.ZERO
				var o := Vector3.ZERO
				var sum := 0.0
				for j in 4:
					var w := sw[k + j]
					if w > 0.01:
						var mt: Transform3D = mats[sb[k + j]]
						bx += mt.basis.x * w
						by += mt.basis.y * w
						bz += mt.basis.z * w
						o += mt.origin * w
						sum += w
				sum = 1.0 / maxf(sum, 0.01)
				x = Transform3D(Basis(bx * sum, by * sum, bz * sum), o * sum)
			v.append(x * sv[i])
			n.append((x.basis * sn[i]).normalized())
			var t := (x.basis * Vector3(st[k], st[k + 1], st[k + 2])).normalized()
			tg.append(t.x)
			tg.append(t.y)
			tg.append(t.z)
			tg.append(st[k + 3])
		uv.append_array(a[3])
		col.append_array(a[4])
		for i in a[7]:
			near.append(i + base)
		for i in a[8]:
			far.append(i + base)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = v
	out[Mesh.ARRAY_NORMAL] = n
	out[Mesh.ARRAY_TANGENT] = tg
	out[Mesh.ARRAY_TEX_UV] = uv
	out[Mesh.ARRAY_COLOR] = col
	out[Mesh.ARRAY_INDEX] = near
	job.out = [out, far]


## The finished mesh takes the model's place in the same frame.
func _lay(job: Dictionary) -> void:
	var q: Dictionary = job.q
	var m: Node3D = q.model
	if not is_instance_valid(m) or job.out.is_empty() or job.out[0][Mesh.ARRAY_VERTEX].is_empty():
		return
	var mat: Material = m._skin_material()
	var mesh := ArrayMesh.new()
	var far: PackedInt32Array = job.out[1]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job.out[0], [], {FAR_ERROR: far} if far.size() < job.out[0][Mesh.ARRAY_INDEX].size() else {},
		Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.layers = m.UNIT_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = job.c
	mi.set_instance_shader_parameter("readable", 1.0)
	mi.set_instance_shader_parameter("died", m.died)
	if mat is ShaderMaterial and not _mats.has(mat):
		_mats[mat] = true
		mat.set_shader_parameter("now", now())
	var e := {"node": mi, "c": job.c, "h": job.c.y, "up": _up(job.c), "solid": _solid(job.c), "seen": not q.unseen, "afloat": q.afloat}
	mi.visible = e.seen
	lying.append(e)
	m.drop_loose()
	m.queue_free()


func _ground(p: Vector3, other: float) -> float:
	if _world == null or _world.get("data") == null:
		return other
	var h: float = _world.height_at(p)
	return other if is_nan(h) else h


func _up(p: Vector3) -> Vector3:
	const R := 0.6
	var dx := _ground(p + Vector3(R, 0, 0), p.y) - _ground(p - Vector3(R, 0, 0), p.y)
	var dz := _ground(p + Vector3(0, 0, R), p.y) - _ground(p - Vector3(0, 0, R), p.y)
	return Vector3(clampf(-dx, -1.2, 1.2), 2.0 * R, clampf(-dz, -1.2, 1.2)).normalized()


func _cell(p: Vector3) -> Vector2i:
	var s: float = _game.map.CELL
	return Vector2i(int(floor(p.x / s)), int(floor(p.z / s)))


func _solid(p: Vector3) -> bool:
	return _game != null and _game.map.solid.has(_cell(p))


## Ground, buildings and sight around one body. false: a building took its place.
func _look(e: Dictionary) -> bool:
	if _game != null and e.c.y > -75.0:      # not in the tunnels
		var c := _cell(e.c)
		if not e.seen and (_game.view_faction == "" or (_game.map.in_bounds(c) and _game.factions[_game.view_faction].vis[_game.map.idx(c)] != 0)):
			e.seen = true
			e.node.visible = true
		if not e.solid and _game.map.solid.has(c):
			return false
	if not e.afloat:
		var h := _ground(e.c, e.h)
		if absf(h - e.h) > 0.03:
			e.h = h
			var p: Vector3 = Vector3(e.c.x, h, e.c.z)
			e.node.global_transform = Transform3D(Basis(Quaternion(e.up, _up(p))), p)
	return true


## ---- small debris: chunks of flesh and bent drone parts ------------------------------------------------------------

## Takes the place of a small mesh that has come to rest. The node is freed.
func keep_debris(n: MeshInstance3D) -> void:
	var box := n.mesh is BoxMesh
	var kind := "scrap" if box else "gib"
	var size: Vector3 = n.mesh.size if box else Vector3(n.mesh.radius * 2.0, n.mesh.height, n.mesh.radius * 2.0)
	var mat := n.get_active_material(0) as BaseMaterial3D
	if not _debris.has(kind):
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		if box:
			mm.mesh = BoxMesh.new()
		else:
			mm.mesh = CapsuleMesh.new()
			mm.mesh.radius = 0.5
			mm.mesh.height = 2.0
			mm.mesh.radial_segments = 6
			mm.mesh.rings = 1
		var sm := ShaderMaterial.new()
		sm.shader = load("res://scripts/art/debris.gdshader")
		mm.mesh.material = sm
		_mats[sm] = true
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		_debris[kind] = {"mm": mm, "list": []}
	if not box:
		size.y *= 0.5
	var d: Dictionary = _debris[kind]
	d.list.append([Transform3D(n.global_basis.orthonormalized() * Basis.from_scale(size), n.global_position), mat.albedo_color if mat != null else Color.GRAY, now()])
	var mm: MultiMesh = d.mm
	var from: int = d.list.size() - 1
	if mm.instance_count < d.list.size():
		mm.instance_count = maxi(64, mm.instance_count * 2)       # this empties it
		from = 0
	for i in range(from, d.list.size()):
		mm.set_instance_transform(i, d.list[i][0])
		mm.set_instance_color(i, d.list[i][1])
		mm.set_instance_custom_data(i, Color(d.list[i][2], 0, 0, 0))
	mm.visible_instance_count = d.list.size()
	n.queue_free()
