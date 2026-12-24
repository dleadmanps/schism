extends RefCounted
## Grenades and the pouches they are carried in (owner: units). The Unbound's is an old stick grenade with a red ribbon and a crystal
## bead for luck, the Concord's a dark disc with a glowing ring. Metres at life size; units are drawn 1.28 times as large.

static var _mats := {}
static var _meshes := {}

static func _mat(key: String, col: Color, metal := 0.0, glow := 0.0) -> StandardMaterial3D:
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = col
		m.metallic = metal
		m.roughness = 0.55 if metal > 0.0 else 0.85
		if glow > 0.0:
			m.emission_enabled = true
			m.emission = col
			m.emission_energy_multiplier = glow
		_mats[key] = m
	return _mats[key]

static func _cyl(on: Node3D, r0: float, r1: float, h: float, at: Vector3, m: Material) -> MeshInstance3D:
	var key := "c%.3f_%.3f_%.3f" % [r0, r1, h]
	if not _meshes.has(key):
		var c := CylinderMesh.new()
		c.top_radius = r1
		c.bottom_radius = r0
		c.height = h
		c.radial_segments = 12
		c.rings = 1
		_meshes[key] = c
	return _put(on, _meshes[key], at, m)

static func _box(on: Node3D, size: Vector3, at: Vector3, m: Material) -> MeshInstance3D:
	var key := "b%s" % size
	if not _meshes.has(key):
		var b := BoxMesh.new()
		b.size = size
		_meshes[key] = b
	return _put(on, _meshes[key], at, m)

static func _put(on: Node3D, mesh: Mesh, at: Vector3, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.position = at
	mi.layers = 1 << 10
	on.add_child(mi)
	return mi

## One grenade, its long axis along Y, held at the origin.
static func make(unbound: bool) -> Node3D:
	var n := Node3D.new()
	if unbound:
		_cyl(n, 0.022, 0.026, 0.24, Vector3(0, 0.02, 0), _mat("wood", Color(0.55, 0.38, 0.2)))
		_cyl(n, 0.055, 0.055, 0.14, Vector3(0, 0.2, 0), _mat("iron", Color(0.23, 0.26, 0.17), 0.4))
		_cyl(n, 0.058, 0.058, 0.02, Vector3(0, 0.2, 0), _mat("band", Color(0.75, 0.62, 0.3), 0.5))
		var rib := _box(n, Vector3(0.05, 0.17, 0.008), Vector3(0.05, 0.04, 0.0), _mat("ribbon", Color(0.85, 0.12, 0.08)))
		rib.rotation.z = 0.35
		_box(n, Vector3(0.035, 0.05, 0.035), Vector3(0.085, -0.06, 0.0), _mat("bead", Color(0.35, 1.0, 0.8), 0.0, 2.0))
	else:
		_cyl(n, 0.1, 0.1, 0.05, Vector3.ZERO, _mat("shell", Color(0.13, 0.14, 0.16), 0.5))
		_cyl(n, 0.108, 0.108, 0.018, Vector3.ZERO, _mat("ring", Color(0.35, 0.95, 1.0), 0.0, 4.0))
		_cyl(n, 0.045, 0.035, 0.03, Vector3(0, 0.035, 0), _mat("ring", Color(0.35, 0.95, 1.0), 0.0, 4.0))
		_cyl(n, 0.045, 0.045, 0.012, Vector3(0, -0.028, 0), _mat("ring", Color(0.35, 0.95, 1.0), 0.0, 4.0))      # it may land upside down
	return n

## A pouch with one grenade in it, for the belt.
static func pouch(unbound: bool, full: bool) -> Node3D:
	var n := Node3D.new()
	if unbound:
		var bag := _mat("canvas", Color(0.62, 0.52, 0.32))
		_box(n, Vector3(0.17, 0.2, 0.1), Vector3.ZERO, bag)
		_box(n, Vector3(0.18, 0.07, 0.115), Vector3(0, 0.08, 0), _mat("flap", Color(0.42, 0.33, 0.19)))
	else:
		_box(n, Vector3(0.2, 0.2, 0.07), Vector3.ZERO, _mat("clip", Color(0.85, 0.45, 0.12)))
		_box(n, Vector3(0.21, 0.04, 0.08), Vector3(0, -0.09, 0), _mat("shell", Color(0.13, 0.14, 0.16), 0.5))
	if full:
		var g := make(unbound)
		n.add_child(g)
		if unbound:
			g.position = Vector3(0, 0.08, 0.03)
			g.rotation = Vector3(0.15, 0, 0.2)
		else:
			g.position = Vector3(0, 0.02, 0.06)
			g.rotation.x = PI / 2
	return n
