@tool
extends EditorScenePostImport
## Import step of every assets/units/*.glb (import_script/path). Bakes the unit into one mesh with one surface, because every
## separate skinned mesh costs skinning, bounds and several draws each frame:
##   UV2.x  region: 0 body, 1 arm_l, 2 arm_r, 3 leg_l, 4 leg_r, 5 head, 6 held prop (the shader hides the bits in `gone`)
##   COLOR  glowing parts: rgb = colour (sRGB), a = energy / 8; a = 0 everywhere else
## The single limbs and props stay available as meshes in the skeleton's metadata "regions" for gore. Props that only show in
## some actions keep a node of their own.
## Metadata "corpse": the same pieces much simplified, as plain arrays, from which scripts/art/bodies.gd makes the bodies that stay.

const Crouch := preload("res://scripts/art/crouch_clips.gd")
const REGIONS := {"core": 0, "arm_l": 1, "arm_r": 2, "leg_l": 3, "leg_r": 4, "head": 5}
const PROP := 6
## Triangles of a body on the ground, near and far.
const BODY_TRIS := [2400.0, 600.0]
const OWN_NODE := ["prop_shovel", "prop_crystal"]


func _post_import(scene: Node) -> Object:
	for sk: Skeleton3D in scene.find_children("*", "Skeleton3D", true, false):
		_bake(scene, sk)
		for ap: AnimationPlayer in scene.find_children("*", "AnimationPlayer", true, false):
			Crouch.add_clips(ap, sk, "ub_rifleman" in get_source_file() or "cc_android" in get_source_file())
	return scene


func _bake(scene: Node, sk: Skeleton3D) -> void:
	var all := []
	var keep := {}
	var skin: Skin = null
	var first: MeshInstance3D = null
	var total := 0
	for mi in sk.get_children():
		if mi is MeshInstance3D and mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				total += mi.mesh.surface_get_array_index_len(i) / 3
	var corpse := {}
	for mi in sk.get_children():
		if not mi is MeshInstance3D or mi.mesh == null or mi.skin == null:
			continue
		var n := String(mi.name)
		corpse[n] = _simple(mi.mesh, total)
		if OWN_NODE.any(func(p): return n.begins_with(p)):
			mi.mesh = _merge([[mi.mesh, PROP]])
			continue
		if first == null:
			first = mi
			skin = mi.skin
		elif not mi.transform.is_equal_approx(first.transform):
			push_error("%s: %s has a transform of its own" % [get_source_file(), n])
		var r: int = REGIONS.get(n, PROP)
		all.append([mi.mesh, r])
		if r > 0:
			keep[n] = [_merge([[mi.mesh, r]]), mi.skin]
	if first == null:
		return
	var body := MeshInstance3D.new()
	body.mesh = _merge(all)
	body.skin = skin
	body.transform = first.transform
	for mi in sk.get_children():
		if mi is MeshInstance3D and not OWN_NODE.any(func(p): return String(mi.name).begins_with(p)):
			sk.remove_child(mi)
			mi.free()
	body.name = "body"
	sk.add_child(body)
	body.owner = scene
	body.skeleton = NodePath("..")
	sk.set_meta("regions", keep)
	sk.set_meta("corpse", corpse)


## [vertices, normals, tangents, uv, colours, bones, weights, near indices, far indices] with only the vertices still in use.
func _simple(mesh: Mesh, total: int) -> Array:
	var groups: Dictionary = _groups([[mesh, 0]])[0]
	if not groups.has("solid"):
		return []
	var a: Array = groups["solid"]
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a)
	im.generate_lods(60.0, 25.0, [])
	var levels := [a[Mesh.ARRAY_INDEX]]
	for i in im.get_surface_lod_count(0):
		levels.append(im.get_surface_lod_indices(0, i))
	var pick := []
	for want: float in BODY_TRIS:
		var most: float = levels[0].size() * maxf(want / total, 0.06 if want < 1000.0 else 0.25) * 1.3
		var best: PackedInt32Array = levels[0]
		for l in levels:
			if best.size() > most and l.size() < best.size() and l.size() >= 24:
				best = l
		pick.append(best)
	var at := {}
	var out := [PackedVector3Array(), PackedVector3Array(), PackedFloat32Array(), PackedVector2Array(), PackedColorArray(), PackedInt32Array(), PackedFloat32Array()]
	for l: PackedInt32Array in pick:
		var idx := PackedInt32Array()
		for v in l:
			if not at.has(v):
				at[v] = at.size()
				out[0].append(a[Mesh.ARRAY_VERTEX][v])
				out[1].append(a[Mesh.ARRAY_NORMAL][v])
				out[2].append_array(a[Mesh.ARRAY_TANGENT].slice(v * 4, v * 4 + 4))
				out[3].append(a[Mesh.ARRAY_TEX_UV][v])
				out[4].append(a[Mesh.ARRAY_COLOR][v])
				out[5].append_array(a[Mesh.ARRAY_BONES].slice(v * 4, v * 4 + 4))
				out[6].append_array(a[Mesh.ARRAY_WEIGHTS].slice(v * 4, v * 4 + 4))
			idx.append(at[v])
		out.append(idx)
	return out


## -> [{"solid" or a transparent material: arrays}, {the same keys: material}]
func _groups(list: Array) -> Array:
	var groups := {}         # "solid" or a transparent material -> arrays
	var mats := {}
	for q in list:
		var mesh: Mesh = q[0]
		for s in mesh.get_surface_count():
			var m := mesh.surface_get_material(s) as BaseMaterial3D
			var key: Variant = m if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED else "solid"
			if not groups.has(key):
				groups[key] = _empty()
			if key is BaseMaterial3D or m.albedo_texture != null:
				mats[key] = m
			var src := mesh.surface_get_arrays(s)
			var dst: Array = groups[key]
			var n: int = src[Mesh.ARRAY_VERTEX].size()
			var base: int = dst[Mesh.ARRAY_VERTEX].size()
			var col := Color(0, 0, 0, 0)
			if key is String and m.albedo_texture == null:
				var e := m.emission if m.emission_enabled else m.albedo_color
				col = Color(e.r, e.g, e.b, clampf(m.emission_energy_multiplier / 8.0, 0.05, 1.0))
			for a in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS]:
				var v: Variant = src[a]
				if v == null or v.is_empty():
					v = PackedVector2Array() if a == Mesh.ARRAY_TEX_UV else PackedFloat32Array()
					v.resize(n if a == Mesh.ARRAY_TEX_UV else n * 4)
				var arr: Variant = dst[a]
				arr.append_array(v)
				dst[a] = arr
			var uv2 := PackedVector2Array()
			uv2.resize(n)
			uv2.fill(Vector2(q[1], 0))
			var cols := PackedColorArray()
			cols.resize(n)
			cols.fill(col)
			dst[Mesh.ARRAY_TEX_UV2] = dst[Mesh.ARRAY_TEX_UV2] + uv2
			dst[Mesh.ARRAY_COLOR] = dst[Mesh.ARRAY_COLOR] + cols
			var idx: PackedInt32Array = src[Mesh.ARRAY_INDEX]
			for i in idx.size():
				idx[i] += base
			dst[Mesh.ARRAY_INDEX] = dst[Mesh.ARRAY_INDEX] + idx
	return [groups, mats]


func _merge(list: Array) -> ArrayMesh:
	var q := _groups(list)
	var groups: Dictionary = q[0]
	var mats: Dictionary = q[1]
	var im := ImporterMesh.new()
	for key in groups:
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, groups[key], [], {}, mats.get(key), "body" if key is String else "blur")
	im.generate_lods(60.0, 25.0, [])
	return im.get_mesh()


func _empty() -> Array:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	a[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	a[Mesh.ARRAY_TANGENT] = PackedFloat32Array()
	a[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
	a[Mesh.ARRAY_TEX_UV2] = PackedVector2Array()
	a[Mesh.ARRAY_COLOR] = PackedColorArray()
	a[Mesh.ARRAY_BONES] = PackedInt32Array()
	a[Mesh.ARRAY_WEIGHTS] = PackedFloat32Array()
	a[Mesh.ARRAY_INDEX] = PackedInt32Array()
	return a
