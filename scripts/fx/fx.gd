extends Node
## Fx autoload (owner: world). All combat and sorcery effects in 3D.
## Register in project.godot as autoload "Fx" (res://scripts/fx/fx.gd).
## Positions are world-space Vector3. Effects parent themselves under `layer` (set_layer) or the current scene.
##
## Flipbooks (assets/fx/flip/*.png) are Mantaflow simulations rendered in Blender from the fixed isometric
## camera and lit by the game sun (tools/blender/world_fx_flipbooks.py); they are shown on camera-facing quads.

const Bodies := preload("res://scripts/art/bodies.gd")
const FLIP := "res://assets/fx/flip/"
const CAM_PITCH := 35.264
const CAM_YAW := 45.0
const MAX_DECALS := 220
const MAX_FLIPS := 170        # beyond this, small puffs are skipped (overdraw budget)
const DRY_START := 30.0       # blood and bodies start to darken after this many seconds
const DRY_TIME := 60.0        # and are done after this many more; they never go away
const SUN_DIR := Vector3(1.0, -0.62, -0.38)

var layer: Node3D
var cam_basis := Basis.from_euler(Vector3(deg_to_rad(-CAM_PITCH), deg_to_rad(CAM_YAW), 0))
var rng := RandomNumberGenerator.new()

var _flip_mats := {}          # name -> ShaderMaterial
var _flip_info := {"explosion": [8, 8, 17.0, 0.17], "dirt": [8, 6, 12.0, 0.2], "puff": [8, 8, 8.4, 0.16], "fire": [8, 4, 4.2, 0.1]}  # cols, rows, metres, ground frac
var _flips: Array = []        # active flipbooks: dictionaries
var _now := 0.0              # clock of the flipbook shaders
var _clocked: Array[ShaderMaterial] = []
var _quad: QuadMesh
var _tex := {}                # procedural textures
var _decals: Array = []
var _gibs: Array = []         # flying limbs / gibs
var _gib_count := 0
var _bodies: Array:           # nodes of the dead (benches count and hide them)
	get: return Bodies.at(_root()).nodes()
var _mat_cache := {}
var _timers: Array = []       # [time_left, Callable]
var _beams: Array = []

func _ready() -> void:
	rng.randomize()
	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	_make_textures()
	var w := _world()
	if w != null and w.has_signal("built"):
		w.built.connect(func(): prewarm.call_deferred())

## Loads the flipbooks and puts one of every effect material under the map for a moment, so the first shot and the
## first shell do not stall on texture loading and pipeline compilation (the first explosion cost 120 ms).
func prewarm() -> void:
	var w := _world()
	var parent: Node3D = w.root if w != null and is_instance_valid(w.root) else _root()
	if not parent.is_inside_tree():
		return
	for t in ["scorch", "scorch_line", "sigil", "chevron"]:
		_emis_tex(t)
	var keep := layer
	var box := Node3D.new()
	parent.add_child(box)
	layer = box
	var p := Vector3(100, -60, 100)
	for f in _flip_info:
		_flip(f, p, 0.1, 0.5, Color.WHITE)
		_cast(0.5)
	for k in ["streak", "beam", "soft", "star", "ring"]:
		var mi := MeshInstance3D.new(); mi.mesh = _quad; mi.material_override = _add_mat(k); mi.position = p
		box.add_child(mi)
	_sparks(p, Vector3.UP, 1, 1.0, 0.3, Color(1.0, 0.7, 0.3), 1.0)
	_clods(p, 1, 1.0, 0.05); _droplets(p, Vector3.UP, 1, 1.0, 0.05); _droplets(p, Vector3.UP, 1, 1.0, 0.05, true)
	_shards(p, 1); _motes(p, 1, Color.WHITE, 1.0, 1.0, 0.3, true)
	_light(p, Color.WHITE, 0.1, 1.0, 0.3)
	_decal("sigil", p, Vector2.ONE, 0.0, Color.BLACK, 0.5, Color.WHITE, 1.0, 0.3)
	layer = keep
	_after(1.2, func():
		if is_instance_valid(box): box.queue_free())

## Clock of the effects in seconds; stands still while the game is paused.
func now() -> float:
	return _now

func set_layer(n: Node3D) -> void:
	layer = n

# =============================================================================================== public API

func muzzle(pos: Vector3, dir: Vector3, kind := "rifle") -> void:
	var s := {"rifle": 0.55, "mg": 0.8, "mortar": 1.5, "laser": 0.5}.get(kind, 0.6) as float
	if kind == "laser":
		_glow(pos, 0.9, Color(1.0, 0.25, 0.2), 0.12, 6.0)
		_light(pos, Color(1.0, 0.3, 0.25), 2.5, 5.0, 0.1)
		return
	_glow(pos + dir * 0.25 * s, 1.6 * s, Color(1.0, 0.78, 0.4), 0.06, 9.0, "star")
	_light(pos, Color(1.0, 0.8, 0.5), 3.0 * s, 6.0 * s, 0.07)
	_sparks(pos, dir, 5 if kind != "mortar" else 14, 6.0 * s, 0.25, Color(1.0, 0.75, 0.35), 0.35)
	if kind == "mortar":
		_flip("puff", pos, 0.45, 1.6, Color(0.8, 0.78, 0.74, 0.7), dir * 0.6 + Vector3.UP * 0.8)
	elif rng.randf() < 0.5:
		_flip("puff", pos + dir * 0.3, 0.12 * s + 0.05, 0.9, Color(0.85, 0.85, 0.85, 0.35), dir * 0.8 + Vector3.UP * 0.3)

## kind: "rifle" (fast bright streak), "mg" (same, fatter), "rocket"/"mortar" (slow, with a smoke trail)
func tracer(from: Vector3, to: Vector3, kind := "rifle") -> void:
	var heavy := kind == "rocket" or kind == "mortar"
	var speed := 70.0 if heavy else 260.0
	var d := to - from
	var dist := d.length()
	if dist < 0.05:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _add_mat("streak")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var col := Color(1.0, 0.82, 0.45) if not heavy else Color(1.0, 0.6, 0.3)
	mi.set_instance_shader_parameter(&"tint", Color(col.r, col.g, col.b, 1.0))
	mi.set_instance_shader_parameter(&"emis", 7.0)
	_root().add_child(mi)
	var length := minf(dist, 2.2 if heavy else (7.0 if kind == "mg" else 5.0))
	_beams.append({"n": mi, "from": from, "dir": d / dist, "dist": dist, "t": 0.0, "speed": speed, "len": length,
		"w": 0.16 if heavy else (0.1 if kind == "mg" else 0.07), "trail": heavy, "next_puff": 0.0})

func laser(from: Vector3, to: Vector3, power := 1.0) -> void:
	var d := to - from
	var dist := d.length()
	if dist < 0.05:
		return
	var dn := d / dist
	for i in 2:
		var mi := MeshInstance3D.new()
		mi.mesh = _quad
		mi.material_override = _add_mat("beam")
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var w := (0.09 + 0.05 * power) * (1.0 if i == 0 else 3.6)
		mi.set_instance_shader_parameter(&"tint", Color(1.0, 0.16, 0.12, 1.0 if i == 0 else 0.35))
		mi.set_instance_shader_parameter(&"emis", (14.0 if i == 0 else 4.0) * power)
		_place_ribbon(mi, from, to, w)
		_root().add_child(mi)
		var tw := mi.create_tween()
		tw.tween_method(func(v: float): mi.set_instance_shader_parameter(&"emis", v), (14.0 if i == 0 else 4.0) * power, 0.0, 0.22 + 0.1 * power)
		tw.tween_callback(mi.queue_free)
	_light(to, Color(1.0, 0.25, 0.15), 5.0 * power, 5.0, 0.3)
	_glow(to, 1.3 * power, Color(1.0, 0.45, 0.25), 0.25, 10.0)
	_sparks(to, -dn + Vector3.UP * 0.6, int(12 * power), 5.0, 0.5, Color(1.0, 0.6, 0.25), 0.6)
	_flip("puff", to, 0.14, 1.2, Color(0.5, 0.5, 0.5, 0.5), Vector3.UP * 0.7)
	# glowing scorch line burnt into the ground where the beam ends
	var g := to; g.y = _h(to)
	if absf(to.y - g.y) < 2.5:
		var along := Vector3(dn.x, 0, dn.z).normalized() if Vector2(dn.x, dn.z).length() > 0.05 else Vector3.RIGHT
		var side := along.cross(Vector3.UP)
		var sweep := side * rng.randf_range(-1.0, 1.0) + along * rng.randf_range(-0.4, 0.4)
		_decal("scorch_line", g, Vector2(0.5, 1.6 + power), atan2(sweep.x, sweep.z), Color(0.06, 0.05, 0.05, 0.95), 40.0,
			Color(1.0, 0.35, 0.08), 6.0 * power, 2.5)

func impact(pos: Vector3, kind := "dirt") -> void:
	if kind == "metal":
		_sparks(pos, Vector3.UP, 10, 6.0, 0.35, Color(1.0, 0.8, 0.45), 0.8)
		_glow(pos, 0.5, Color(1.0, 0.8, 0.5), 0.06, 8.0)
	else:
		_flip("puff", pos, 0.1 + rng.randf() * 0.05, 0.8, Color(0.62, 0.55, 0.45, 0.6), Vector3.UP * 0.5)
		_clods(pos, 5, 2.5, 0.05)

func explosion(pos: Vector3, size := 1.0) -> void:
	size = clampf(size, 0.25, 4.0)
	var g := pos; g.y = _h(pos)
	var air := pos.y - g.y > 2.0
	var s := pow(size, 0.8)
	var root := sqrt(size)
	var c := pos if air else g
	_flip("explosion", c, s, 3.4 + 0.9 * size, Color(1, 1, 1, 1), Vector3.ZERO, 1.0, rng.randf() < 0.5)
	_cast(0.9)
	# white-hot flash, then the orange light of the fireball for as long as it burns
	_light(c + Vector3.UP * 2.0 * s, Color(1.0, 0.85, 0.6), 26.0 * root, 22.0 * s, 0.22)
	_light(c + Vector3.UP * 2.0 * s, Color(1.0, 0.52, 0.2), 9.0 * root, 17.0 * s, 1.5 + 0.4 * size)
	_glow(c + Vector3.UP * 1.4 * s, 12.0 * s, Color(1.0, 0.82, 0.5), 0.2, 9.0)
	_sparks(c + Vector3.UP * 0.5, Vector3.UP, int(34 * root), 17.0 * root, 1.3, Color(1.0, 0.62, 0.22), 1.5)
	if not air:
		if ResourceLoader.exists(FLIP + "dirt.png"):
			_flip("dirt", g, s * 0.95, 1.9 + 0.2 * size, Color(0.50, 0.41, 0.31, 1.0), Vector3.ZERO, 0.0, rng.randf() < 0.5)
			_cast(0.8)
		_clods(g, int(60 * root), 12.0 * root, 0.13 * root)
		_ring(g, 8.0 * s, 0.35, Color(0.75, 0.7, 0.62, 0.5))
		var w := _world()
		if w != null:
			w.carve(g, 1.35 * size, 0.5 * size, 0.85)
			w.scorch(g, 3.4 * size, 0.75)
		else:
			_decal("scorch", g, Vector2.ONE * 5.0 * size, rng.randf() * TAU, Color(0.05, 0.045, 0.04, 0.9), 0.0)
		# dust skirt rolling outward along the ground
		for i in 6:
			var a := i * TAU / 6.0 + rng.randf()
			var o := Vector3(cos(a), 0, sin(a))
			_flip("puff", g + o * 1.2 * s, 0.42 * s, 3.4, Color(0.56, 0.49, 0.40, 0.7), o * 3.2 * s + Vector3.UP * 0.4, 0.5)
		# the crater keeps burning after a big one
		if size >= 1.0:
			_after(0.9, func(): _fire_patch(g, 0.55 * s, 3.5 + 1.5 * size))
	# dark column that keeps climbing and leaning with the wind after the fireball
	var n := 5 + int(2.0 * size)
	for i in n:
		_after(0.7 + i * 0.42, func():
			var o := Vector3(rng.randf_range(-0.7, 0.7), 1.0, rng.randf_range(-0.7, 0.7)) * s
			var v := 0.13 + 0.05 * rng.randf()
			_flip("puff", c + o, (0.62 + 0.05 * i) * s, 5.0 + 0.6 * size, Color(v, v * 0.94, v * 0.88, 0.9 - 0.05 * i), Vector3(0.7, 2.1, -0.1) * (0.9 + 0.25 * root), 0.9, rng.randf() < 0.5)
			if i % 3 == 0: _cast(0.7))
	if size >= 1.6:
		_after(2.0, func(): smoke(g, size * 2.5))

## A column of smoke for `amount` seconds (roughly), e.g. burning wrecks.
func smoke(pos: Vector3, amount := 1.0) -> void:
	var n := int(clampf(amount * 3.0, 1, 40))
	for i in n:
		_after(i * 0.4, func():
			var o := Vector3(rng.randf_range(-0.3, 0.3), 0.2, rng.randf_range(-0.3, 0.3))
			_flip("puff", pos + o, rng.randf_range(0.36, 0.56), 5.2, Color(0.2, 0.19, 0.18, 0.85), Vector3(0.7, 2.2, 0.0), 1.1, rng.randf() < 0.5)
			if i % 3 == 0: _cast(0.6))

func blood_hit(pos: Vector3, dir: Vector3) -> void:
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.RIGHT
	_droplets(pos, dir + Vector3.UP * 0.4, 16, 4.5, 0.045)
	_flip("puff", pos, 0.08, 0.5, Color(0.45, 0.02, 0.02, 0.7), dir * 1.2)
	var g := pos + dir * rng.randf_range(0.5, 1.3)
	g.y = _h(g)
	_decal("blood%d" % (rng.randi() % 3), g, Vector2.ONE * rng.randf_range(0.5, 0.9), rng.randf() * TAU, Color(0.34, 0.015, 0.012, 0.92), 0.0)

## Death. unit_node is the whole unit model (already under Fx.layer, owned by Fx from here on); may be null.
## force: 1.0 = bullet, about 3 = shell or explosion. Uses, when the model has them:
##   ragdoll(impulse_dir, strength, hit_point)  else play("death");  limb(name) -> Node3D;  bleeds() -> bool
const BLOOD := Color(0.33, 0.015, 0.012, 0.92)
const OIL := Color(0.025, 0.022, 0.02, 0.95)

const DEATHS_PER_FRAME := 5     # a big blast: the others fall one to three frames later instead of one long frame
var _deaths := [0, 0]           # frame, deaths begun in it

func gore_death(pos: Vector3, dir: Vector3, unit_node: Node = null, force := 1.0) -> void:
	if _deaths[0] != Engine.get_process_frames():
		_deaths = [Engine.get_process_frames(), 0]
	_deaths[1] += 1
	if _deaths[1] > DEATHS_PER_FRAME and unit_node != null:
		var id := unit_node.get_instance_id()
		_after(0.0, func():
			if is_instance_id_valid(id): gore_death(pos, dir, instance_from_id(id), force))
		return
	dir = dir.normalized() if dir.length() > 0.01 else Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
	force = clampf(force, 0.3, 6.0)
	var big := force >= 2.0
	var blood := true
	if unit_node != null and unit_node.has_method("bleeds"):
		blood = bool(unit_node.bleeds())
	var fluid := "blood" if blood else "oil"
	var col := BLOOD if blood else OIL
	var chest := pos + Vector3.UP * 1.1
	_droplets(chest, dir + Vector3.UP * 0.8, 46 if not big else 80, 6.0 * sqrt(force), 0.055, not blood)
	if blood:
		_flip("puff", chest, 0.16 * sqrt(force), 0.7, Color(0.42, 0.02, 0.02, 0.8), dir * 1.5 + Vector3.UP * 0.5)
	else:
		_fizzle(unit_node if unit_node is Node3D else null, chest, 2.2)
		_flip("puff", chest, 0.14, 1.2, Color(0.12, 0.12, 0.13, 0.8), Vector3.UP * 0.8)
	# the body: limp ragdoll, or the death clip when the model has no ragdoll
	if unit_node != null:
		if unit_node.has_method("ragdoll"):
			unit_node.ragdoll(dir + Vector3.UP * (0.25 if not big else 0.7), force, chest)
		elif unit_node.has_method("play"):
			unit_node.play("death")
	# limbs: 1-2 for a bullet, 2-4 and a harder throw for a blast
	var want := (1 + rng.randi() % 2) if not big else (2 + rng.randi() % 3)
	var thrown := 0
	var body0 := _body_pos(unit_node, pos)
	var body_id := unit_node.get_instance_id() if unit_node != null else 0      # the body may be gone when the timers fire
	if unit_node != null and unit_node.has_method("limb"):
		var names := ["arm_l", "arm_r", "head", "leg_l", "leg_r"]
		names.shuffle()
		for nm in names:
			if thrown >= want:
				break
			var l = unit_node.limb(nm)
			if l is Node3D and is_instance_valid(l):
				var gt: Transform3D = l.global_transform if l.is_inside_tree() else l.transform
				if l.get_parent() != null:
					l.get_parent().remove_child(l)
				_root().add_child(l)
				l.global_transform = gt
				_throw(l, dir, fluid, sqrt(force))
				thrown += 1
				# the stump on the body keeps spurting while the limb flies
				var off := gt.origin - body0
				if off.length() > 1.5:
					off = Vector3.UP * 1.0
				for k in 8:
					_after(0.12 * k, func():
						var bp := _body_pos(instance_from_id(body_id) if is_instance_id_valid(body_id) else null, pos) + off * (1.0 - 0.09 * k)
						bp.y = maxf(bp.y, _h(bp) + 0.12)
						_droplets(bp, Vector3.UP + dir * 0.4, 5, 2.6 - 0.25 * k, 0.04, not blood)
						if not blood and k % 2 == 0:
							_sparks(bp, Vector3.UP, 5, 3.0, 0.4, Color(0.6, 0.85, 1.0), 1.0))
	if unit_node is Node3D:
		if unit_node.has_method("corpse_pieces"):
			Bodies.at(_root()).take(unit_node)          # stays for the whole match, see scripts/art/bodies.gd (units)
	if thrown == 0 and (unit_node == null or big):
		for i in (2 + rng.randi() % 3) * (2 if big else 1):
			_throw(_gib_mesh(chest), dir, fluid, sqrt(force))
	# spray on the ground along the hit direction, at once
	var g := pos; g.y = _h(pos)
	for i in (5 if not big else 9):
		var p := g + Vector3(dir.x, 0, dir.z) * rng.randf_range(0.8, 3.2) * sqrt(force) + Vector3(rng.randf_range(-0.8, 0.8), 0, rng.randf_range(-0.8, 0.8))
		p.y = _h(p)
		_decal("blood%d" % (rng.randi() % 3), p, Vector2.ONE * rng.randf_range(0.25, 0.7), rng.randf() * TAU, col, 0.0)
	# the pool forms where the body comes to rest, not where it was hit
	_after(1.5, func():
		var bp := _body_pos(instance_from_id(body_id) if is_instance_id_valid(body_id) else null, pos)
		bp.y = _h(bp)
		var st := _stains()
		if st != null and not st.takes(bp):
			_decal("blood%d" % (rng.randi() % 3), bp, Vector2.ONE * rng.randf_range(1.6, 2.4), rng.randf() * TAU, col, 0.0)
		elif st != null:
			st.pool(st.BLOOD if blood else st.OIL, "blood%d" % (rng.randi() % 3), bp, rng.randf_range(1.6, 2.4), rng.randf() * TAU, 5.0))

## Something that leaves no blood: a wrecked vehicle or aircraft (burnt: already half darkened), or a man who fell where nobody
## saw it (shown once his cell is seen). The model stays for the whole match.
func leave_body(model: Node3D, unseen := false, burnt := false, afloat := false) -> void:
	if not model.has_method("corpse_pieces"):
		model.queue_free()
		return
	model.lie_down()
	Bodies.at(_root()).take(model, unseen, 60.0 if burnt else 0.0, afloat)

## Where the body is now: the ragdoll's pelvis when there is one, else the node, else the fallback.
func _body_pos(unit: Variant, fallback: Vector3) -> Vector3:
	if unit == null or not is_instance_valid(unit) or not (unit is Node3D) or not unit.is_inside_tree():
		return fallback
	if unit.has_method("pelvis_position"):
		return unit.pelvis_position()
	var best: Node3D = null
	for pb in unit.find_children("*", "PhysicalBone3D", true, false):
		var bn := str(pb.get("bone_name")).to_lower()
		if best == null or bn.contains("pelvis") or bn.contains("hip"):
			best = pb
			if bn.contains("pelvis") or bn.contains("hip"):
				break
	if best != null:
		return best.global_position
	return unit.global_position

## Electrical death of a machine: arcs, sparks and a flicker light for a couple of seconds.
func _fizzle(unit: Variant, pos: Vector3, seconds: float) -> void:
	_sparks(pos, Vector3.UP, 36, 7.0, 0.7, Color(0.6, 0.85, 1.0), 1.2)
	_light(pos, Color(0.55, 0.8, 1.0), 3.0, 5.0, 0.25)
	var n := int(seconds / 0.22)
	var id: int = unit.get_instance_id() if unit != null else 0           # the model is freed once the body is at rest
	var last := [pos - Vector3.UP * 0.8]
	for k in n:
		_after(0.22 * (k + 1) + rng.randf() * 0.1, func():
			last[0] = _body_pos(instance_from_id(id) if is_instance_id_valid(id) else null, last[0])
			var bp: Vector3 = last[0] + Vector3(rng.randf_range(-0.3, 0.3), 0.3, rng.randf_range(-0.3, 0.3))
			_sparks(bp, Vector3.UP, 8, 4.0, 0.45, Color(0.6, 0.85, 1.0), 1.0)
			_glow(bp, 0.5, Color(0.6, 0.85, 1.0), 0.09, 5.0, "star")
			if k % 3 == 0:
				_light(bp, Color(0.55, 0.8, 1.0), 2.0, 4.0, 0.12)
				_flip("puff", bp, 0.06, 1.0, Color(0.2, 0.2, 0.22, 0.6), Vector3.UP * 0.7))

func drone_crash(pos: Vector3) -> void:
	explosion(pos, 0.7)
	_sparks(pos, Vector3.UP, 40, 9.0, 1.2, Color(0.7, 0.85, 1.0), 1.4)
	var g := pos; g.y = _h(pos)
	smoke(g, 5.0)
	_fire_patch(g, 0.7, 6.0)

func plane_crash(pos: Vector3) -> void:
	explosion(pos, 2.4)
	var g := pos; g.y = _h(pos)
	for i in 5:
		var o := Vector3(rng.randf_range(-4, 4), 0, rng.randf_range(-4, 4))
		_after(0.15 * i, func(): explosion(g + o, rng.randf_range(0.6, 1.1)))
		_fire_patch(g + o, rng.randf_range(0.9, 1.5), 14.0)
	smoke(g, 14.0)

func hex(pos: Vector3) -> void:
	var g := pos; g.y = _h(pos)
	var d := _decal("sigil", g, Vector2.ONE * 0.6, rng.randf() * TAU, Color(0.08, 0.02, 0.1, 0.85), 6.0, Color(0.65, 0.2, 1.0), 5.0, 5.0)
	if d != null:
		var tw := d.create_tween()
		tw.tween_property(d, "size", Vector3(4.4, 2.0, 4.4), 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_light(g + Vector3.UP, Color(0.6, 0.25, 1.0), 4.0, 7.0, 1.6)
	_motes(g, 40, Color(0.7, 0.3, 1.0), 2.2, 1.8, 2.0, true)
	for i in 4:
		_after(i * 0.2, func(): _flip("puff", g + Vector3(rng.randf_range(-1, 1), 0.2, rng.randf_range(-1, 1)), 0.25, 2.0, Color(0.32, 0.12, 0.45, 0.55), Vector3.UP * 1.2))

func orbital_strike(pos: Vector3) -> void:
	var g := pos; g.y = _h(pos)
	var top := g + Vector3.UP * 60.0
	# targeting thread, then the lance
	# the game applies the damage 2.2 s after this call: a thin targeting thread, then the lance
	_beam_once(top, g, 0.07, Color(0.6, 0.85, 1.0, 0.8), 3.0, 1.9)
	_ring(g + Vector3.UP * 0.05, 4.0, 1.8, Color(0.5, 0.8, 1.0, 0.8), true)
	_after(1.95, func():
		_beam_once(top, g, 1.4, Color(0.75, 0.9, 1.0, 1.0), 22.0, 0.5)
		_beam_once(top, g, 4.5, Color(0.4, 0.65, 1.0, 0.3), 5.0, 0.7)
		_light(g + Vector3.UP * 2.0, Color(0.7, 0.85, 1.0), 40.0, 40.0, 0.9)
		_glow(g + Vector3.UP, 16.0, Color(0.8, 0.9, 1.0), 0.5, 10.0))
	_after(2.2, func():
		explosion(g, 3.2)
		_ring(g, 22.0, 0.7, Color(0.9, 0.92, 1.0, 0.6))
		for i in 6:
			var a := i * TAU / 6.0
			explosion(g + Vector3(cos(a), 0, sin(a)) * 3.5, 1.2)
		_decal("scorch", g, Vector2.ONE * 13.0, 0.0, Color(0.04, 0.04, 0.04, 0.95), 0.0, Color(1.0, 0.4, 0.1), 3.0, 6.0))

func napalm(from: Vector3, to: Vector3) -> void:
	var d := to - from
	var n := 6        # 7 bombs over about 1.3 s; the ground burns for 9 s
	var w := _world()
	for i in n + 1:
		var p := from + d * (float(i) / n) + Vector3(rng.randf_range(-1.2, 1.2), 0, rng.randf_range(-1.2, 1.2))
		p.y = _h(p)
		_after(i * 0.2, func():
			_flip("explosion", p, 0.72, 3.2, Color(1, 0.95, 0.9, 1), Vector3.ZERO, 1.3, rng.randf() < 0.5)
			_cast(0.8)
			_light(p + Vector3.UP * 1.5, Color(1.0, 0.6, 0.25), 7.0, 10.0, 7.0)
			_fire_patch(p, rng.randf_range(1.0, 1.6), rng.randf_range(8.0, 9.5))
			_fire_patch(p + Vector3(rng.randf_range(-2, 2), 0, rng.randf_range(-2, 2)), rng.randf_range(0.7, 1.1), rng.randf_range(7.0, 9.0))
			if w != null:
				w.scorch(p, 2.6, 0.9)
				if w.veg != null: w.veg.burn_area(p, 3.5)
			_after(0.8, func(): smoke(p + Vector3.UP * 1.5, 3.0)))

func elixir(pos: Vector3) -> void:
	_motes(pos + Vector3.UP * 0.2, 36, Color(0.5, 1.0, 0.45), 1.0, 2.2, 1.6, true)
	_motes(pos + Vector3.UP * 0.2, 14, Color(1.0, 0.9, 0.4), 0.8, 2.6, 1.6, true)
	_light(pos + Vector3.UP, Color(0.5, 1.0, 0.5), 2.5, 5.0, 1.2)
	_glow(pos + Vector3.UP * 0.9, 1.6, Color(0.5, 1.0, 0.5), 0.8, 2.5)

func dig(pos: Vector3) -> void:
	var g := pos; g.y = _h(pos)
	_clods(g, 8, 3.2, 0.06)
	if rng.randf() < 0.6:
		_flip("puff", g, 0.14, 1.2, Color(0.55, 0.47, 0.38, 0.5), Vector3.UP * 0.5)

func tunnel_emerge(pos: Vector3) -> void:
	var g := pos; g.y = _h(pos)
	_clods(g, 30, 5.5, 0.09)
	for i in 4:
		var a := rng.randf() * TAU
		_flip("puff", g, 0.3, 1.8, Color(0.56, 0.48, 0.39, 0.75), Vector3(cos(a), 0.5, sin(a)) * 1.6)
	_ring(g, 3.0, 0.4, Color(0.6, 0.52, 0.42, 0.5))

## Dust and dirt thrown up from the ground, in the colour of the land there: light brown on the Unbound's, dark grey on the
## Concord's. size 1 = a falling piece of wall. tint: another colour instead.
const DUST := Color(0.64, 0.54, 0.41, 0.75)
const DUST_CONCORD := Color(0.36, 0.365, 0.39, 0.75)
func dust(pos: Vector3, size := 1.0, tint := Color(0, 0, 0, 0)) -> void:
	var g := pos; g.y = _h(pos)
	var w := _world()
	var grey: bool = w != null and g.y > -75.0 and is_instance_valid(w.biome) and w.biome.concord_at(g)
	if tint.a <= 0.0: tint = DUST_CONCORD if grey else DUST
	var s := clampf(size, 0.2, 3.0)
	_clods(g, int(30 * s), 5.5 * sqrt(s), 0.09, Color(0.55, 0.65, 0.85) if grey else Color.WHITE)
	for i in maxi(1, roundi(4 * s)):
		var a := rng.randf() * TAU
		_flip("puff", g, 0.3 * sqrt(s), 1.8, tint, Vector3(cos(a), 0.5, sin(a)) * 1.6 * sqrt(s))
	if s > 0.5: _ring(g, 3.0 * s, 0.4, Color(tint, 0.5))

func cave_in(pos: Vector3) -> void:
	var g := pos; g.y = _h(pos)
	var w := _world()
	if w != null:
		w.carve(g, 2.6, 0.55, 0.0)
	_clods(g, 50, 4.5, 0.12)
	_ring(g, 7.0, 0.6, Color(0.6, 0.52, 0.42, 0.6))
	for i in 9:
		var a := i * TAU / 9.0
		var o := Vector3(cos(a), 0, sin(a))
		_after(rng.randf() * 0.3, func(): _flip("puff", g + o * rng.randf_range(0.3, 1.8), rng.randf_range(0.4, 0.6), 3.0, Color(0.55, 0.47, 0.38, 0.85), o * 1.2 + Vector3.UP * 0.9))

func seismic_ping(sensor_pos: Vector3, toward: Vector3) -> void:
	var g := sensor_pos; g.y = _h(sensor_pos) + 0.05
	_ring(g, 7.0, 0.9, Color(0.3, 0.95, 1.0, 0.9), true)
	_after(0.25, func(): _ring(g, 5.0, 0.8, Color(0.3, 0.95, 1.0, 0.6), true))
	_glow(g + Vector3.UP * 0.6, 1.0, Color(0.3, 0.95, 1.0), 0.4, 5.0)
	var d := toward - sensor_pos
	d.y = 0
	if d.length() > 0.5:
		var dn := d.normalized()
		var reach := minf(d.length(), 14.0)
		for i in 4:
			_after(0.12 * i, func():
				var p := g + dn * (2.0 + i * reach / 5.0)
				p.y = _h(p) + 0.05
				var dec := _decal("chevron", p, Vector2(1.6, 1.6), atan2(dn.x, dn.z), Color(0.3, 0.95, 1.0, 0.0), 1.2, Color(0.3, 0.95, 1.0), 6.0, 1.0))

func crystal_heal(from: Vector3, to: Vector3) -> void:
	var d := to - from
	var n := int(clampf(d.length() * 2.0, 6, 40))
	for i in n:
		var t := float(i) / n
		var p := from.lerp(to, t) + Vector3.UP * sin(t * PI) * 1.2
		_after(t * 0.35, func(): _glow(p + Vector3(rng.randf_range(-.15, .15), rng.randf_range(-.15, .15), rng.randf_range(-.15, .15)), 0.35, Color(0.45, 1.0, 0.85), 0.5, 5.0))
	_glow(from, 1.6, Color(0.45, 1.0, 0.85), 0.5, 5.0)
	_after(0.35, func():
		_motes(to, 18, Color(0.5, 1.0, 0.85), 0.6, 1.6, 1.0, true)
		_light(to + Vector3.UP, Color(0.45, 1.0, 0.85), 2.0, 4.0, 0.7))

func crystal_shatter(pos: Vector3) -> void:
	_glow(pos + Vector3.UP * 0.8, 4.5, Color(0.6, 1.0, 0.95), 0.2, 9.0)
	_light(pos + Vector3.UP, Color(0.55, 1.0, 0.9), 9.0, 9.0, 0.5)
	_shards(pos + Vector3.UP * 0.7, 34)
	_motes(pos + Vector3.UP * 0.5, 30, Color(0.6, 1.0, 0.95), 2.0, 0.5, 1.4, false)
	_ring(Vector3(pos.x, _h(pos) + 0.05, pos.z), 5.0, 0.4, Color(0.6, 1.0, 0.95, 0.7), true)
	_flip("puff", pos, 0.3, 1.6, Color(0.75, 0.9, 0.9, 0.5), Vector3.UP * 0.8)

## A small charge: a crack, a short lick of flame, dust and a few scraps. It leaves a scorch mark, no crater, and fits a blast radius of
## about one cell (4 m). premature: shot down in the air, about half of that again.
func kamikaze_blast(pos: Vector3, premature := false) -> void:
	var g := pos; g.y = _h(pos)
	var k := 0.55 if premature else 1.0
	var c := pos if pos.y - g.y > 1.5 else g
	_flip("explosion", c, 0.40 * k, 1.5, Color(0.9, 0.86, 0.82, 0.95), Vector3.ZERO, 0.4, rng.randf() < 0.5)
	_light(c + Vector3.UP * 0.8, Color(1.0, 0.72, 0.42), 8.0 * k, 8.0 * k, 0.14)
	_glow(c + Vector3.UP * 0.5, 3.0 * k, Color(1.0, 0.82, 0.5), 0.09, 6.0)
	_sparks(c + Vector3.UP * 0.3, Vector3.UP, int(16 * k), 8.0 * k, 0.6, Color(1.0, 0.7, 0.35), 1.4)
	for i in (2 if premature else 3):
		_scrap(c + Vector3.UP * 0.4, 0.8 * k)
	_after(0.25, func(): _flip("puff", c + Vector3.UP * 0.5 * k, 0.26 * k, 2.0, Color(0.22, 0.21, 0.2, 0.7), Vector3(0.5, 1.2, 0.0), 0.8, rng.randf() < 0.5))
	if c != g:
		return
	_clods(g, 14, 5.0, 0.07)
	var w := _world()
	if w != null:
		w.scorch(g, 1.3 * k, 0.55)
	for i in 4:
		var a := i * TAU / 4.0 + rng.randf()
		var o := Vector3(cos(a), 0, sin(a))
		_flip("puff", g + o * 0.5, 0.24 * k, 1.8, Color(0.58, 0.51, 0.42, 0.6), o * 1.5 * k + Vector3.UP * 0.3, 0.6)

## A bent piece of drone that tumbles away and stays where it lands.
func _scrap(pos: Vector3, power: float) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(rng.randf_range(0.2, 0.45), 0.04, rng.randf_range(0.08, 0.2))
	bm.material = _std("scrap", Color(0.13, 0.135, 0.15))
	mi.mesh = bm
	mi.position = pos
	_root().add_child(mi)
	_throw(mi, Vector3(rng.randf_range(-1, 1), 0.3, rng.randf_range(-1, 1)), "", power)

# =============================================================================================== internals

func _root() -> Node3D:
	if is_instance_valid(layer):
		return layer
	var cs := get_tree().current_scene
	if cs is Node3D:
		return cs
	if not has_node("FxRoot"):
		var n := Node3D.new(); n.name = "FxRoot"; add_child(n)
	return get_node("FxRoot")

func _world() -> Node:
	return get_node_or_null("/root/World")

func _h(p: Vector3) -> float:
	var w := _world()
	if w == null:
		return 0.0
	var h: float = w.height_at(p)
	return 0.0 if is_nan(h) else h

func _after(t: float, c: Callable) -> void:
	_timers.append([t, c])

func _process(dt: float) -> void:
	# timers
	var i := _timers.size() - 1
	while i >= 0:
		_timers[i][0] -= dt
		if _timers[i][0] <= 0.0:
			var c: Callable = _timers[i][1]
			_timers.remove_at(i)
			if c.is_valid(): c.call()
		i -= 1
	# flipbooks
	_now += dt
	for m in _clocked: m.set_shader_parameter(&"now", _now)
	i = _flips.size() - 1
	while i >= 0:
		var f: Dictionary = _flips[i]
		f.t += dt
		var k: float = f.t / f.dur
		var n: Variant = f.n              # untyped: a new match frees the layer under them
		if k >= 1.0 or not is_instance_valid(n):
			if is_instance_valid(n): n.queue_free()
			if f.sh != null and is_instance_valid(f.sh): f.sh.queue_free()
			_flips.remove_at(i)
		else:
			if f.vel != Vector3.ZERO:       # frame and fade run in the shader, only drifting puffs need moving
				n.position += f.vel * dt * (1.0 - 0.6 * k)
				var gs: float = 1.0 + f.grow * k
				n.scale = f.base_scale * gs
				if f.sh != null and is_instance_valid(f.sh):
					f.sh.position += f.vel * dt * (1.0 - 0.6 * k)
					f.sh.scale = f.sh_scale * gs
		i -= 1
	# tracers
	i = _beams.size() - 1
	while i >= 0:
		var b: Dictionary = _beams[i]
		b.t += dt
		var head: float = b.t * b.speed
		var n2: Variant = b.n
		if head - b.len > b.dist or not is_instance_valid(n2):
			if is_instance_valid(n2): n2.queue_free()
			_beams.remove_at(i)
		else:
			var h0: float = clampf(head - b.len, 0.0, b.dist)
			var h1: float = clampf(head, 0.0, b.dist)
			_place_ribbon(n2, b.from + b.dir * h0, b.from + b.dir * maxf(h1, h0 + 0.05), b.w)
			if b.trail and b.t > b.next_puff:
				b.next_puff = b.t + 0.03
				_flip("puff", b.from + b.dir * h1, 0.09, 1.4, Color(0.85, 0.85, 0.85, 0.6), Vector3.UP * 0.25, 1.4)
		i -= 1
	# gibs
	i = _gibs.size() - 1
	while i >= 0:
		var gb: Dictionary = _gibs[i]
		var gn: Variant = gb.n           # untyped: scraps free themselves
		if not is_instance_valid(gn):
			_gibs.remove_at(i)
		elif not gb.rest:
			gb.vel.y -= 14.0 * dt
			gn.position += gb.vel * dt
			gn.rotate(gb.axis, gb.spin * dt)
			gb.drip -= dt
			if gb.bleed and gb.drip <= 0.0:
				gb.drip = 0.045
				_droplets(gn.position, -gb.vel.normalized() * 0.3, 3, 1.2, 0.045, gb.oil)
			var gh := _h(gn.position) + 0.08
			if gn.position.y <= gh:
				gn.position.y = gh
				if gb.bleed:
					_decal("blood%d" % (rng.randi() % 3), Vector3(gn.position.x, gh, gn.position.z), Vector2.ONE * rng.randf_range(0.3, 0.6), rng.randf() * TAU, OIL if gb.oil else BLOOD, 0.0)
				if gb.vel.length() < 2.5:
					gb.rest = true
					gn.set_meta("rest", true)          # limbs become part of their body's mesh, the rest goes into the debris
					if gn is MeshInstance3D:
						Bodies.at(_root()).keep_debris(gn)
					_gibs.remove_at(i)
				else:
					gb.vel = Vector3(gb.vel.x * 0.45, -gb.vel.y * 0.3, gb.vel.z * 0.45)
					gb.spin *= 0.5
		i -= 1

# ---- flipbooks

func _flip_mat(name: String) -> ShaderMaterial:
	if _flip_mats.has(name):
		return _flip_mats[name]
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/fx/flipbook.gdshader")
	var path := FLIP + name + ".png"
	var info: Array = _flip_info[name]
	if ResourceLoader.exists(path):
		m.set_shader_parameter("tex", load(path))
		m.set_shader_parameter("grid", Vector2(info[0], info[1]))
	else:
		m.set_shader_parameter("tex", _tex["soft"])       # fallback: a soft blob until the flipbooks are rendered
		m.set_shader_parameter("grid", Vector2(1, 1))
	m.set_shader_parameter("hot", 1.0 if name != "puff" else 0.0)
	m.render_priority = 2 if name != "puff" else 1
	_flip_mats[name] = m
	_clocked.append(m)
	return m

## scale 1.0 = the simulation's real size. vel drifts the quad; grow widens it over its life.
func _flip(name: String, pos: Vector3, scale: float, dur: float, tint: Color, vel := Vector3.ZERO, grow := 0.6, mirror := false, loop := false) -> MeshInstance3D:
	var info: Array = _flip_info[name]
	if _flips.size() > MAX_FLIPS and name == "puff" and scale < 0.5:
		return null
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _flip_mat(name)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var metres: float = info[2] * scale
	var b := Basis(cam_basis.x * (-metres if mirror else metres), cam_basis.y * metres, cam_basis.z)
	# anchor the simulated ground point at pos; pull toward the camera so the base is not cut by the terrain
	var origin: Vector3 = pos + cam_basis.y * metres * (0.5 - info[3]) + cam_basis.z * (metres * 0.35 + 0.3)
	mi.transform = Transform3D(b, origin)
	mi.set_instance_shader_parameter(&"tint", tint)
	var total: int = info[0] * info[1] if ResourceLoader.exists(FLIP + name + ".png") else 1
	var off := rng.randf() * total
	mi.set_instance_shader_parameter(&"clock", Vector4(_now, dur, off if loop else -1.0, 1.0))
	_root().add_child(mi)
	_flips.append({"n": mi, "t": 0.0, "dur": dur, "vel": vel, "grow": grow, "base_scale": mi.scale, "loop": loop,
		"name": name, "pos": pos, "metres": metres, "sh": null, "sh_scale": Vector3.ONE})
	return mi

## Gives the flipbook spawned last a shadow: a shadow-only quad with the same frames, turned toward the sun.
func _cast(strength: float) -> void:
	if _flips.is_empty() or _flips[-1].sh != null:
		return
	var f: Dictionary = _flips[-1]
	var key: String = "shadow_" + f.name
	if not _mat_cache.has(key):
		var m := ShaderMaterial.new()
		m.shader = load("res://scripts/fx/flipbook_shadow.gdshader")
		m.set_shader_parameter("tex", _flip_mat(f.name).get_shader_parameter("tex"))
		m.set_shader_parameter("grid", _flip_mat(f.name).get_shader_parameter("grid"))
		_mat_cache[key] = m
		_clocked.append(m)
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _mat_cache[key]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	var z := -Vector3(SUN_DIR.x, 0, SUN_DIR.z).normalized()
	var x := Vector3.UP.cross(z)
	var me: float = f.metres
	mi.transform = Transform3D(Basis(x * me, Vector3.UP * me * 1.1, z), f.pos + Vector3.UP * me * (0.5 - _flip_info[f.name][3]))
	mi.set_instance_shader_parameter(&"clock", Vector4(_now, f.dur, -1.0, strength))
	_root().add_child(mi)
	f.sh = mi; f.sh_scale = mi.scale

func _fire_patch(g: Vector3, scale: float, seconds: float) -> void:
	for i in 2:
		var o := Vector3(rng.randf_range(-0.5, 0.5), 0, rng.randf_range(-0.5, 0.5)) * scale
		_flip("fire", g + o, scale * rng.randf_range(0.7, 1.0), seconds * rng.randf_range(0.8, 1.0), Color(1, 1, 1, 1), Vector3.ZERO, 0.0, i == 1, true)
	_light(g + Vector3.UP, Color(1.0, 0.6, 0.25), 3.0 * scale, 6.0 * scale, seconds)

# ---- simple shapes

func _add_mat(kind: String) -> ShaderMaterial:
	if _mat_cache.has(kind):
		return _mat_cache[kind]
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/fx/glow.gdshader")
	m.set_shader_parameter("tex", _tex[{"streak": "streak", "beam": "streak", "soft": "soft", "star": "star", "ring": "ring"}.get(kind, "soft")])
	m.render_priority = 3
	_mat_cache[kind] = m
	return m

func _place_ribbon(mi: MeshInstance3D, a: Vector3, b: Vector3, width: float) -> void:
	var d := b - a
	var l := maxf(d.length(), 0.001)
	var x := d / l
	var view := cam_basis.z
	var y := view.cross(x)
	if y.length() < 0.01:
		y = Vector3.UP.cross(x)
	y = y.normalized()
	var z := x.cross(y)
	mi.transform = Transform3D(Basis(x * l, y * width, z), (a + b) * 0.5)

func _beam_once(a: Vector3, b: Vector3, width: float, col: Color, emis: float, dur: float) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _add_mat("beam")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_instance_shader_parameter(&"tint", col)
	mi.set_instance_shader_parameter(&"emis", emis)
	_place_ribbon(mi, a, b, width)
	_root().add_child(mi)
	var tw := mi.create_tween()
	tw.tween_method(func(v: float): mi.set_instance_shader_parameter(&"emis", v), emis, 0.0, dur).set_ease(Tween.EASE_IN)
	tw.tween_callback(mi.queue_free)

func _glow(pos: Vector3, size: float, col: Color, dur: float, emis: float, kind := "soft") -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _add_mat(kind)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(cam_basis.rotated(cam_basis.z, rng.randf() * TAU).scaled(Vector3.ONE * size), pos + cam_basis.z * 0.5)
	mi.set_instance_shader_parameter(&"tint", Color(col.r, col.g, col.b, 1.0))
	mi.set_instance_shader_parameter(&"emis", emis)
	_root().add_child(mi)
	var tw := mi.create_tween()
	tw.tween_method(func(v: float): mi.set_instance_shader_parameter(&"emis", v), emis, 0.0, dur)
	tw.tween_callback(mi.queue_free)

func _ring(g: Vector3, radius: float, dur: float, col: Color, glow := false) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	mi.material_override = _add_mat("ring")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.rotation_degrees = Vector3(-90, 0, 0)
	mi.position = g + Vector3.UP * 0.25
	mi.scale = Vector3.ONE * 0.5
	mi.set_instance_shader_parameter(&"tint", col)
	mi.set_instance_shader_parameter(&"emis", 5.0 if glow else 0.9)
	_root().add_child(mi)
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * radius * 2.0, dur).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_method(func(v: float): mi.set_instance_shader_parameter(&"tint", Color(col.r, col.g, col.b, v)), col.a, 0.0, dur)
	tw.chain().tween_callback(mi.queue_free)

func _light(pos: Vector3, col: Color, energy: float, range_m: float, dur: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = energy
	l.omni_range = range_m
	l.shadow_enabled = false
	l.position = pos
	_root().add_child(l)
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, dur).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_callback(l.queue_free)

# ---- particles

func _particles(pos: Vector3, count: int, life: float, mesh: Mesh, pm: ParticleProcessMaterial) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(1, count)
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 0.95
	p.process_material = pm
	p.draw_pass_1 = mesh
	p.position = pos
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-30, -10, -30), Vector3(60, 50, 60))
	_root().add_child(p)
	p.emitting = true
	_after(life + 0.6, p.queue_free)
	return p

func _pm(dir: Vector3, spread: float, v0: float, v1: float, gravity: float, s0: float, s1: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.direction = dir.normalized() if dir.length() > 0.01 else Vector3.UP
	pm.spread = spread
	pm.initial_velocity_min = v0
	pm.initial_velocity_max = v1
	pm.gravity = Vector3(0, -gravity, 0)
	pm.scale_min = s0
	pm.scale_max = s1
	pm.angle_min = 0.0; pm.angle_max = 360.0
	pm.angular_velocity_min = -400.0; pm.angular_velocity_max = 400.0
	return pm

func _std(key: String, col: Color, emis := 0.0, unshaded := false) -> StandardMaterial3D:
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.9
	if emis > 0.0:
		m.emission_enabled = true; m.emission = col; m.emission_energy_multiplier = emis
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_cache[key] = m
	return m

## Small debris. One emitter per kind for the whole battle, fed particle by particle: a system of its own for every impact and every
## drop of blood meant some 500 live systems in a big fight and cost over 10 ms a frame. Slots: beyond them, new ones are dropped.
const BURSTS := {"blood": 1500, "oil": 600, "spark": 1200, "clod": 800}
var _bursts := {}            # kind -> GPUParticles3D under the current layer

func _burst_node(kind: String) -> GPUParticles3D:
	var n: Variant = _bursts.get(kind)
	if is_instance_valid(n) and n.get_parent() == _root():
		return n
	if is_instance_valid(n): n.queue_free()
	var mesh: Mesh
	var m := StandardMaterial3D.new()
	if kind == "spark":
		var qm := QuadMesh.new(); qm.size = Vector2(0.035, 0.42); mesh = qm
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		m.albedo_color = Color(4.0, 4.0, 4.0)
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	else:
		var sm := SphereMesh.new(); sm.radius = 0.5; sm.height = 0.8 if kind == "clod" else 1.0; sm.radial_segments = 5; sm.rings = 2; mesh = sm
		m.albedo_color = {"blood": Color(0.36, 0.01, 0.01), "oil": Color(0.02, 0.018, 0.016), "clod": Color(0.2, 0.16, 0.12)}[kind]
		m.roughness = 0.9 if kind == "clod" else 0.25
		m.vertex_color_use_as_albedo = kind == "clod"
	mesh.surface_set_material(0, m)
	var pm := ShaderMaterial.new()
	pm.shader = load("res://scripts/fx/burst.gdshader")
	var p := GPUParticles3D.new()
	p.emitting = false
	p.amount = BURSTS[kind]
	p.lifetime = 3.0
	p.fixed_fps = 0
	p.process_material = pm
	p.draw_pass_1 = mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if kind == "clod" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-50, -80, -50), Vector3(400, 200, 400))
	_root().add_child(p)
	_bursts[kind] = p
	return p

func _burst(kind: String, pos: Vector3, dir: Vector3, spread: float, count: int, v0: float, v1: float, gravity: float, s0: float, s1: float, life: float, col := Color.WHITE) -> void:
	var n := _burst_node(kind)
	var up := dir.normalized() if dir.length() > 0.01 else Vector3.UP
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.UP).normalized()
	var xf := Transform3D(Basis(), pos)
	var flags := GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_ROTATION_SCALE | GPUParticles3D.EMIT_FLAG_VELOCITY | GPUParticles3D.EMIT_FLAG_COLOR | GPUParticles3D.EMIT_FLAG_CUSTOM
	var along := 1.0 if kind == "spark" else 0.0
	for i in count:
		var v := up.rotated(side, deg_to_rad(spread) * sqrt(rng.randf())).rotated(up, rng.randf() * TAU) * rng.randf_range(v0, v1)
		n.emit_particle(xf, v, col, Color(life * rng.randf_range(0.7, 1.0), gravity, rng.randf_range(s0, s1), along), flags)

func _clods(pos: Vector3, count: int, speed: float, size: float, col := Color.WHITE) -> void:
	_burst("clod", pos + Vector3.UP * 0.15, Vector3.UP, 50.0, count, speed * 0.35, speed, 16.0, size * 0.5, size * 2.2, 1.6, col)

func _droplets(pos: Vector3, dir: Vector3, count: int, speed: float, size: float, oil := false) -> void:
	_burst("oil" if oil else "blood", pos, dir, 28.0, count, speed * 0.3, speed, 13.0, size * 0.5, size * 1.6, 0.9)

func _sparks(pos: Vector3, dir: Vector3, count: int, speed: float, life: float, col: Color, grav_scale := 1.0) -> void:
	_burst("spark", pos, dir, 60.0, count, speed * 0.3, speed * 0.85, 9.0 * grav_scale, 0.5, 1.3, life, col)

func _motes(pos: Vector3, count: int, col: Color, radius: float, rise: float, life: float, spiral: bool) -> void:
	var key := "mote_%s" % col.to_html()
	var mesh: Mesh = _mat_cache.get(key)
	if mesh == null:
		var qm := QuadMesh.new(); qm.size = Vector2(0.16, 0.16)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = col * 3.0
		m.albedo_texture = _tex["soft"]
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		qm.material = m
		mesh = qm; _mat_cache[key] = qm
	var pm := _pm(Vector3.UP, 25.0 if spiral else 180.0, rise * 0.4, rise if spiral else radius * 2.0, 0.0 if spiral else 3.0, 0.4, 1.4)
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = radius
	if spiral:
		pm.orbit_velocity_min = 0.4; pm.orbit_velocity_max = 0.9
	var curve := CurveTexture.new()
	var c := Curve.new(); c.add_point(Vector2(0, 0)); c.add_point(Vector2(0.2, 1)); c.add_point(Vector2(1, 0))
	curve.curve = c
	pm.scale_curve = curve
	var p := _particles(pos, count, life, mesh, pm)
	p.explosiveness = 0.3 if spiral else 0.95

func _shards(pos: Vector3, count: int) -> void:
	var mesh: Mesh = _mat_cache.get("shard_mesh")
	if mesh == null:
		var pr := PrismMesh.new(); pr.size = Vector3(0.12, 0.42, 0.1)
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.55, 0.95, 0.9)
		m.roughness = 0.1; m.metallic = 0.2
		m.emission_enabled = true; m.emission = Color(0.4, 1.0, 0.9); m.emission_energy_multiplier = 2.5
		pr.material = m
		mesh = pr; _mat_cache["shard_mesh"] = pr
	var p := _particles(pos, count, 1.8, mesh, _pm(Vector3.UP, 75.0, 3.0, 9.0, 14.0, 0.4, 1.5))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

# ---- gibs

func _gib_mesh(pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = rng.randf_range(0.05, 0.09); cm.height = rng.randf_range(0.25, 0.5); cm.radial_segments = 6; cm.rings = 2
	cm.material = _std("gib%d" % (rng.randi() % 2), Color(0.42, 0.06, 0.05) if rng.randf() < 0.6 else Color(0.5, 0.36, 0.3))
	mi.mesh = cm
	mi.position = pos
	_root().add_child(mi)
	return mi

## fluid: "blood", "oil" or "" (dry debris)
func _throw(n: Node3D, dir: Vector3, fluid := "blood", power := 1.0) -> void:
	var v := (dir + Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(0.7, 1.4), rng.randf_range(-0.5, 0.5))).normalized() * rng.randf_range(4.0, 8.0) * power
	_gibs.append({"n": n, "vel": v, "axis": Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized(),
		"spin": rng.randf_range(6.0, 16.0), "rest": false, "bleed": fluid != "", "oil": fluid == "oil", "drip": 0.0})
	_gib_count += 1

# ---- decals

func _stains() -> Node:
	var w := _world()
	return w.stains if w != null and is_instance_valid(w.stains) else null

## Ground decal. life <= 0 and every soot mark: stays for the whole match, in the ground's own texture (stains.gd); null is returned
## unless it also glows. emis_*: glowing texture that cools over cool_time seconds.
func _decal(tex: String, g: Vector3, size: Vector2, yaw: float, col: Color, life: float, emis_col := Color.BLACK, emis := 0.0, cool_time := 1.0) -> Decal:
	var st := _stains()
	if st != null and st.takes(g) and (life <= 0.0 or tex.begins_with("scorch")):
		var soot := tex.begins_with("scorch")
		st.mark(st.SOOT if soot else (st.OIL if col.r < 0.1 else st.BLOOD), tex, g, size, yaw, col.a)
		if emis <= 0.0:
			return null
		life = cool_time * 1.4
	var d := Decal.new()
	d.texture_albedo = _tex[tex]
	d.modulate = col
	d.albedo_mix = 1.0 if col.a > 0.0 else 0.0
	d.size = Vector3(size.x, 2.0, size.y)
	d.position = g
	d.rotation.y = yaw
	d.upper_fade = 0.3; d.lower_fade = 0.3
	d.normal_fade = 0.2
	if emis > 0.0:
		d.texture_emission = _emis_tex(tex)
		d.emission_energy = emis
		d.modulate = Color(lerpf(col.r, emis_col.r, 0.5), lerpf(col.g, emis_col.g, 0.5), lerpf(col.b, emis_col.b, 0.5), col.a)
		var tw := d.create_tween().set_parallel(true)
		tw.tween_property(d, "emission_energy", 0.0, cool_time).set_ease(Tween.EASE_OUT)
		tw.tween_property(d, "modulate", col, cool_time)
	_root().add_child(d)
	if life > 0.0:
		var tw2 := d.create_tween()
		tw2.tween_interval(life * 0.7)
		tw2.tween_property(d, "albedo_mix", 0.0, life * 0.3)
		tw2.tween_callback(d.queue_free)
	else:
		_decals.append(d)
		while _decals.size() > MAX_DECALS:
			var old = _decals.pop_front()
			if is_instance_valid(old): old.queue_free()
	return d

# ---- procedural textures

func _emis_tex(name: String) -> Texture2D:
	# decal emission ignores alpha: bake the mask into the colour
	var key := name + "_e"
	if not _tex.has(key):
		var img: Image = _tex[name].get_image()
		img.clear_mipmaps()
		for y in img.get_height():
			for x in img.get_width():
				var a := img.get_pixel(x, y).a
				img.set_pixel(x, y, Color(a, a, a, 1.0))
		img.generate_mipmaps()
		_tex[key] = ImageTexture.create_from_image(img)
	return _tex[key]

func _make_textures() -> void:
	_tex["soft"] = _gen(64, func(u: float, v: float) -> Color:
		var r := Vector2(u, v).length()
		var a := pow(clampf(1.0 - r, 0.0, 1.0), 2.2)
		return Color(1, 1, 1, a))
	_tex["streak"] = _gen(64, func(u: float, v: float) -> Color:
		var a := pow(clampf(1.0 - absf(v), 0.0, 1.0), 2.5) * smoothstep(1.0, 0.75, absf(u)) * (0.35 + 0.65 * smoothstep(-1.0, 1.0, u))
		return Color(1, 1, 1, a))
	_tex["star"] = _gen(128, func(u: float, v: float) -> Color:
		var r := Vector2(u, v).length()
		var ang := atan2(v, u)
		var spikes := pow(absf(cos(ang * 2.5)), 6.0) * 0.8 + 0.2
		var a := pow(clampf(1.0 - r / (0.35 + 0.65 * spikes), 0.0, 1.0), 1.6)
		return Color(1, 1, 1, a))
	_tex["ring"] = _gen(128, func(u: float, v: float) -> Color:
		var r := Vector2(u, v).length()
		var a := exp(-pow((r - 0.86) / 0.07, 2.0)) + 0.25 * exp(-pow((r - 0.7) / 0.14, 2.0))
		return Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	var nz := FastNoiseLite.new(); nz.frequency = 3.0; nz.fractal_octaves = 4
	_tex["scorch"] = _gen(128, func(u: float, v: float) -> Color:
		var r := Vector2(u, v).length() + nz.get_noise_2d(u, v) * 0.28
		return Color(1, 1, 1, smoothstep(0.95, 0.25, r)))
	_tex["scorch_line"] = _gen(128, func(u: float, v: float) -> Color:
		var w := absf(u + nz.get_noise_2d(v * 0.8, 3.0) * 0.35)
		var a := smoothstep(0.55, 0.05, w) * smoothstep(1.0, 0.7, absf(v))
		return Color(1, 1, 1, a))
	for i in 3:
		var seedv := i * 7.3
		_tex["blood%d" % i] = _gen(128, func(u: float, v: float) -> Color:
			var r := Vector2(u, v).length()
			var ang := atan2(v, u)
			var lobes := 0.55 + 0.25 * nz.get_noise_2d(cos(ang) * 0.7 + seedv, sin(ang) * 0.7) + 0.2 * nz.get_noise_2d(u * 2.0 + seedv, v * 2.0)
			var a := smoothstep(lobes + 0.05, lobes - 0.08, r)
			# satellite droplets
			var dn := nz.get_noise_2d(u * 5.0 + seedv, v * 5.0 + 9.0)
			a = maxf(a, smoothstep(0.42, 0.5, dn) * smoothstep(1.0, 0.7, r))
			return Color(1, 1, 1, a))
	_tex["sigil"] = _gen(256, func(u: float, v: float) -> Color:
		var r := Vector2(u, v).length()
		var ang := atan2(v, u)
		var a := exp(-pow((r - 0.9) / 0.025, 2.0)) + exp(-pow((r - 0.72) / 0.018, 2.0))
		# six-pointed star lines
		for k in 6:
			var th := k * TAU / 6.0
			var n := Vector2(cos(th), sin(th))
			var dl := absf(Vector2(u, v).dot(n) - 0.36)
			if r < 0.72: a += exp(-pow(dl / 0.016, 2.0))
		# rune ticks between the rings
		if r > 0.74 and r < 0.88:
			a += float(fposmod(ang * 9.0 / TAU * 3.0 + sin(floor(ang * 27.0 / TAU) * 12.9) * 0.3, 1.0) >= 0.6) * 0.8
		a += exp(-pow(r / 0.07, 2.0))
		return Color(1, 1, 1, clampf(a, 0.0, 1.0)))
	_tex["chevron"] = _gen(64, func(u: float, v: float) -> Color:
		var dl := absf(v - (0.3 - absf(u) * 0.7))
		var a := smoothstep(0.16, 0.06, dl) * smoothstep(0.9, 0.7, absf(u))
		return Color(1, 1, 1, a))

func _gen(n: int, f: Callable) -> ImageTexture:
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			img.set_pixel(x, y, f.call((x + 0.5) / n * 2.0 - 1.0, (y + 0.5) / n * 2.0 - 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
