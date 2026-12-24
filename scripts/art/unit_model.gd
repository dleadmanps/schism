extends Node3D
## One unit model instance, returned by Art.unit(). Forward = +Z, origin on the ground
## (aircraft: origin at the airframe centre).

const LOOPING := ["idle", "move", "fire", "dig", "dive", "ability", "idle_low", "fire_low", "gun_idle", "gun_fire"]
## props that only exist during some actions
const SHOW_ONLY := {"prop_shovel": ["dig"], "prop_crystal": ["plant"]}
const LIMB_BONE := {"arm_l": "upperarm_l", "arm_r": "upperarm_r", "leg_l": "thigh_l", "leg_r": "thigh_r", "head": "neck_01"}
const BLEND := 0.14
const LOW_DROP := 0.5           ## how much lower the muzzle is on one knee
## Bits of `gone` in the shaders, see unit_import.gd: which regions of the one baked mesh are no longer there.
const REGION_BIT := {"arm_l": 1 << 1, "arm_r": 1 << 2, "leg_l": 1 << 3, "leg_r": 1 << 4, "head": 1 << 5}
const PROP_BIT := 1 << 6
const HOLE_BIT := 1 << 7

var unit_id := ""
var action := ""
var player: AnimationPlayer
var skeleton: Skeleton3D
var parts := {}                # mesh nodes: "body" and the props that only show in some actions
var regions := {}              # limb or prop name -> [mesh, skin] for gore; shared, do not change
var _gone := 0
var died := -100000.0          # time of death on the bodies' clock (bodies.gd)
var _loose := []               # [region, holder] of limbs torn off: they become part of the body's mesh
var low := false               # fighting from one knee
var _hole := false
var _alias := {}
var _muzzle_bone := -1
static var _fixed := {}
static var _mats := {}         # scene path -> {source material: unit shader material}
static var _bare := {}         # unit shader material -> the same without contour and hidden figure (bodies, portraits)
static var plain := false      ## comparison pictures only: models without any of the readability work

## ---- readability ---------------------------------------------------------------------------
## Units are drawn larger than life; the factor is baked by the importer (nodes/root_scale of each .glb, keep in step).
const SIZE_MEN := 1.28
const SIZES := {"cc_sentinel": 1.15, "cc_kamikaze": 1.15, "cc_recon_drone": 1.15, "cc_strike_drone": 1.15, "ub_technical": 1.12,
	"ub_patrol_boat": 1.12, "ub_warplane": 1.12}
## Where the health bar goes and where shots aim, metres above the unit's origin.
const TOPS := {"cc_android": 2.8, "cc_commander": 2.8, "cc_sentinel": 3.1, "ub_technical": 3.2, "ub_patrol_boat": 3.4, "ub_warplane": 2.0,
	"cc_kamikaze": 0.6, "cc_recon_drone": 0.8, "cc_strike_drone": 1.2}
const CHESTS := {"cc_sentinel": 1.7, "ub_technical": 1.3, "ub_patrol_boat": 1.2}
const UNIT_LAYER := 1 << 10    ## render layer 11, units only: the contact shadow decal skips it
var _mark := 0                 # 0 none, 1 own, 2 enemy
var _shadow: Decal
static var _blob: Texture2D
static var _prop_bind := {}
static var _aim := {}          # scene path -> muzzle in model space while firing
var _path := ""

## ---- animation rate ------------------------------------------------------------------------
## Units in a match advance their clips no more often than anyone can see: every frame close up, 30 times a second at zoom 26,
## 20 at 46, 12 far out, twice a second off screen, not at all in fog. Portraits, galleries and death clips run normally.
const RATES := [[50.0, 0.0], [30.0, 1.0 / 30.0], [15.0, 1.0 / 20.0], [0.0, 1.0 / 12.0]]    ## pixels per metre at 1080 lines, seconds
var _due := 0.0
static var _view_frame := -1
static var _view_inv := Transform3D()
static var _view_half := Vector2(1e6, 1e6)
static var _view_step := 0.0

## ---- ragdoll -------------------------------------------------------------------------------
const RAG_LAYER := 1 << 9          ## physics layer 10: ragdoll bodies and dropped props
## Each live corpse owns one physics layer (11..30) holding a private ground plane that follows the terrain under
## it: no terrain collision needed, no tunnelling, and corpses at different heights never touch each other's
## plane. More simultaneous deaths than slots fall back to the death clip.
const RAG_SLOT0 := 10
const RAG_SLOTS := 20
const RAG_SETTLE_MIN := 1.7
const RAG_SETTLE_MAX := 3.4
## bone, end bone ("" = no child), length scale, radius, mass, joint ("" root, "cone", "hinge"), swing, twist (cone, degrees).
## Hinges: flexion sense (+1 the end bone swings forward: elbow, -1 backward: knee) and the largest flexion.
const RAG_BONES := [
	["pelvis", "spine_02", 1.0, 0.125, 11.0, "", 0.0, 0.0],
	["spine_02", "spine_03", 1.0, 0.130, 9.0, "cone", 22.0, 18.0],
	["spine_03", "neck_01", 1.0, 0.145, 13.0, "cone", 22.0, 18.0],
	["neck_01", "", 0.27, 0.085, 5.5, "cone", 38.0, 35.0],     # neck and head in one (the import renames the bone "head")
	["upperarm_l", "lowerarm_l", 1.0, 0.048, 2.2, "cone", 85.0, 45.0],
	["upperarm_r", "lowerarm_r", 1.0, 0.048, 2.2, "cone", 85.0, 45.0],
	["lowerarm_l", "hand_l", 1.3, 0.040, 1.6, "hinge", 1.0, 112.0],
	["lowerarm_r", "hand_r", 1.3, 0.040, 1.6, "hinge", 1.0, 112.0],
	["thigh_l", "calf_l", 1.0, 0.075, 8.0, "cone", 75.0, 20.0],
	["thigh_r", "calf_r", 1.0, 0.075, 8.0, "cone", 75.0, 20.0],
	["calf_l", "foot_l", 1.12, 0.055, 4.5, "hinge", -1.0, 130.0],
	["calf_r", "foot_r", 1.12, 0.055, 4.5, "hinge", -1.0, 130.0],
]
const LIMB_RAG := {"arm_l": ["upperarm_l", "lowerarm_l"], "arm_r": ["upperarm_r", "lowerarm_r"], "leg_l": ["thigh_l", "calf_l"],
	"leg_r": ["thigh_r", "calf_r"], "head": ["neck_01"]}
var ragdolled := false
var settled := false
var _sim: PhysicalBoneSimulator3D
var _pbs := {}            # bone name -> PhysicalBone3D
var _pb_off := {}         # bone name -> body offset
var _cones := []          # [parent body, body, rest rotation in the parent, max swing, max twist]
var _hinges := []         # [parent body, body, rest rotation in the parent, axis in the body, max flexion]
var _rag_t := 0.0
var _rag_extra: Array[RigidBody3D] = []
var _rag_ground: StaticBody3D
var _rag_slot := -1
var _rag_mask := 1
static var _slots := 0       # bit per live ragdoll


func setup(id: String, scene: PackedScene, alias: Dictionary) -> void:
	unit_id = id
	_alias = alias
	_path = scene.resource_path if scene != null else ""
	set_physics_process(false)
	set_process(false)
	if scene == null:
		_fallback()
		return
	var inst := scene.instantiate()
	add_child(inst)
	var aps := inst.find_children("*", "AnimationPlayer", true, false)
	if not aps.is_empty():
		player = aps[0]
	var sks := inst.find_children("*", "Skeleton3D", true, false)
	if not sks.is_empty():
		skeleton = sks[0]
		_muzzle_bone = skeleton.find_bone("muzzle")
		regions = skeleton.get_meta("regions", {})
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		parts[String(mi.name)] = mi
	if not _fixed.has(scene.resource_path):
		_fixed[scene.resource_path] = true
		_fix_resources()
	if not plain:
		_dress(scene.resource_path)
	if player and skeleton and _muzzle_bone >= 0 and not _aim.has(_path):
		_aim[_path] = null
		if player.has_animation(_resolve("fire")) and _resolve("fire") != "idle":
			player.play(_resolve("fire"))
			player.seek(0.0, true)
			var xf := skeleton.transform
			var up := skeleton.get_parent()
			while up is Node3D and up != self:
				xf = up.transform * xf
				up = up.get_parent()
			_aim[_path] = xf * skeleton.get_bone_global_pose(_muzzle_bone).origin
			player.stop()
	_apply_props("idle")
	play("idle")


func _fix_resources() -> void:
	# materials and animations are shared by every instance of this glb: patch them once
	for mi: MeshInstance3D in parts.values():
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if m == null:
				continue
			m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			if m.roughness_texture != null and m.ao_texture == null:
				# ORM atlas: R = baked ambient occlusion
				m.ao_enabled = true
				m.ao_texture = m.roughness_texture
				m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
				m.ao_light_affect = 0.2
			if m.emission_enabled:
				m.emission_energy_multiplier = maxf(m.emission_energy_multiplier, 1.5)
	if player:
		for n in player.get_animation_list():
			var a := player.get_animation(n)
			a.loop_mode = Animation.LOOP_LINEAR if (String(n) in LOOPING or String(n).begins_with("idle")) else Animation.LOOP_NONE


## Swaps the baked atlas material for the unit shader (sharper, own light) with the contour and hidden-figure passes.
func _dress(path: String) -> void:
	if not _mats.has(path):
		_mats[path] = {}
	var known: Dictionary = _mats[path]
	for mi: MeshInstance3D in parts.values():
		mi.layers = UNIT_LAYER
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null or src.albedo_texture == null:
				continue
			if not known.has(src):
				known[src] = _unit_material(src)
			mi.set_surface_override_material(s, _bare[known[src]])


func _unit_material(src: BaseMaterial3D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/art/unit.gdshader")
	m.set_shader_parameter("albedo_tex", src.albedo_texture)
	m.set_shader_parameter("normal_tex", src.normal_texture)
	m.set_shader_parameter("orm_tex", src.roughness_texture)
	if unit_id.begins_with("ub_"):
		m.set_shader_parameter("gain", Vector3(1.34, 1.22, 1.06))        # warmer and lighter than grass
		m.set_shader_parameter("saturation", 1.12)
		m.set_shader_parameter("rim_color", Color(1.0, 0.90, 0.72))
	else:
		m.set_shader_parameter("gain", Vector3(1.04, 1.10, 1.16))        # paler and colder than black soil
	var contour := ShaderMaterial.new()
	contour.shader = load("res://scripts/art/unit_contour.gdshader")
	contour.render_priority = -1
	var hidden := ShaderMaterial.new()
	hidden.shader = load("res://scripts/art/unit_hidden.gdshader")
	hidden.set_shader_parameter("gap", 5.0 if unit_id in ["ub_technical", "ub_patrol_boat", "ub_warplane"] else 2.4)
	hidden.render_priority = -2
	_bare[m] = m.duplicate()
	m.next_pass = contour
	contour.next_pass = hidden
	return m


## Bodies and portraits do not draw the two extra passes at all.
func _set_passes(on: bool) -> void:
	for mi: MeshInstance3D in parts.values():
		for s in mi.get_surface_override_material_count():
			var m: Material = mi.get_surface_override_material(s)
			if on and _bare.values().has(m):
				mi.set_surface_override_material(s, _bare.find_key(m))
			elif not on and _bare.has(m):
				mi.set_surface_override_material(s, _bare[m])


## Turns the readability look on: 1 for the viewer's own units, 2 for enemies, 0 for bodies (keeps the light, drops
## contour, hidden figure and contact shadow). Models inside an Entity find their side themselves; portraits stay plain.
func set_mark(side: int) -> void:
	if plain or side == _mark:
		return
	_mark = side
	_set_passes(side != 0)
	_bounds_fixed(side != 0)
	set_process(side != 0)
	if player:
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL if side != 0 else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
		_due = randf() / 30.0
	for mi: MeshInstance3D in parts.values():
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter("readable", 1.0)
			mi.set_instance_shader_parameter("mark", float(side))
	if side == 0:
		if _shadow != null:
			_shadow.queue_free()
			_shadow = null
	elif _shadow == null and not unit_id in ["ub_warplane", "ub_patrol_boat", "cc_kamikaze", "cc_recon_drone", "cc_strike_drone"]:
		_shadow = _contact_shadow()
		add_child(_shadow)


## A box with room for every clip: without it the engine walks all bones of all meshes for new bounds each frame.
func _bounds_fixed(on: bool) -> void:
	for mi: MeshInstance3D in parts.values():
		var bb := mi.mesh.get_aabb()
		mi.custom_aabb = bb.grow(maxf(0.5, bb.size.length() * 0.2)) if on else AABB()


func _process(dt: float) -> void:
	if _mark == 0 or player == null:
		set_process(false)
		return
	_due = minf(_due + dt, 3.0)
	if not is_visible_in_tree():
		return
	if Engine.get_process_frames() != _view_frame:
		_look()
	var step := _view_step
	var at := _view_inv * global_position
	if absf(at.x) > _view_half.x or absf(at.y) > _view_half.y:
		step = 0.5
	if _due >= step - 0.004:
		player.advance(_due)
		_due = 0.0


## What the camera sees, once a frame for all units.
func _look() -> void:
	_view_frame = Engine.get_process_frames()
	var cam := get_viewport().get_camera_3d()
	if cam == null or cam.projection != Camera3D.PROJECTION_ORTHOGONAL:
		_view_half = Vector2(1e6, 1e6)
		_view_step = 0.0
		return
	var vp := get_viewport().get_visible_rect().size
	_view_inv = cam.global_transform.affine_inverse()
	_view_half = Vector2(cam.size * 0.5 * vp.x / maxf(vp.y, 1.0), cam.size * 0.5) + Vector2(5, 5)
	for r in RATES:
		if 1080.0 / cam.size >= r[0]:
			_view_step = r[1]
			break


func _notification(what: int) -> void:
	if what == NOTIFICATION_PARENTED:
		_find_side()


## Side from the entity that carries this model.
func _find_side() -> void:
	var e := get_parent()
	if ragdolled or action == "death" or e == null or e.get("faction") == null or e.get("game") == null:
		return
	set_mark(1 if e.game.view_faction in ["", e.faction] else 2)


func _contact_shadow() -> Decal:
	if _blob == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
		g.colors = PackedColorArray([Color(0, 0, 0, 0.72), Color(0, 0, 0, 0.5), Color(0, 0, 0, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(0.5, 0.0)
		t.width = 64
		t.height = 64
		_blob = ImageTexture.create_from_image(t.get_image())
	var d := Decal.new()
	d.texture_albedo = _blob
	d.size = Vector3(3.2, 2.0, 5.2) if unit_id == "ub_technical" else (Vector3(3.0, 2.0, 3.0) if unit_id == "cc_sentinel" else Vector3(1.75, 1.6, 1.75))
	d.cull_mask = 0xFFFFF & ~UNIT_LAYER
	d.upper_fade = 0.2
	d.lower_fade = 0.2
	return d


func _fallback() -> void:
	var mi := MeshInstance3D.new()
	var c := CapsuleMesh.new()
	c.radius = 0.3
	c.height = 1.7
	mi.mesh = c
	mi.position.y = 0.85
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.75, 0.6, 0.4) if unit_id.begins_with("ub_") else Color(0.6, 0.75, 0.9)
	mi.material_override = mat
	add_child(mi)


func has_action(a: String) -> bool:
	return player != null and player.has_animation(_resolve(a))


## Fighting from cover (`kneel`: on one knee instead of standing; men and androids, ignored by the rest) and standing in a foxhole
## or trench (`hole`: its rim does not count as something that hides him, so no ghost of his legs is drawn).
func set_stance(kneel: bool, hole: bool) -> void:
	if hole != _hole:
		_hole = hole
		_gone = (_gone | HOLE_BIT) if hole else (_gone & ~HOLE_BIT)
		if parts.has("body"):
			parts["body"].set_instance_shader_parameter("gone", float(_gone))
	if kneel != low:
		low = kneel
		if action in ["idle", "fire", "duck"]:
			play(action)


func _resolve(a: String) -> String:
	var r: String = _alias.get(a, a)
	if low and player and player.has_animation(a + "_low"):
		return a + "_low"
	if player and not player.has_animation(r):
		if a == "ability" and player.has_animation("fire"):
			return "fire"
		return "idle"
	return r


## Plays duck, idle, move, climb, throw, gun_on, gun_idle, gun_fire, gun_off, fire, death, ability, plant, dig, enter, emerge, dive. Unknown actions fall back to idle.
func play(a: String) -> void:
	action = a
	if a == "death":
		carry_grenades(0)
		set_mark(0)
	else:
		_find_side()
	if player == null:
		return
	var r := _resolve(a)
	if _gun and a in ["idle", "move", "duck", "fire"]:
		r = "gun_fire" if a == "fire" else "gun_idle"
		if a != "fire" and player.current_animation == "gun_on":
			return                                 # still getting on: gun_idle is queued
	_apply_props(r)
	if not player.has_animation(r):
		return
	# off the gun he may walk at once: the weapon needs its time from the back into the hands
	var blend := 0.4 if player.current_animation in ["gun_off", "gun_on"] and not _gun else (0.06 if a == "fire" else BLEND)
	player.play(r, 0.0 if player.current_animation == "" else blend)
	var an := player.get_animation(r)
	if an.loop_mode != Animation.LOOP_NONE:
		# squad members never move in step: random phase and a slightly different pace
		player.seek(randf() * an.length, true)
		player.speed_scale = randf_range(0.92, 1.08)
	else:
		player.speed_scale = 1.0


## The clip `a` lasts this long in the game (climbing takes a mortar team longer).
func set_time(a: String, sec: float) -> void:
	if player != null and action == a and player.has_animation(a):
		player.speed_scale = player.get_animation(a).length / maxf(sec, 0.05)


## ---- manual guns ----------------------------------------------------------------------------
var _gun := false

## Basic infantry only. On: both hands go to the grips, the own weapon onto the back (0.6 s); from then on idle and fire are the gunner's.
## Off: back again. Stand him on the gun's `gunner()` place and turn him with it; hit, he falls away from the gun.
func man_gun(on: bool) -> void:
	if _gun == on or player == null or not player.has_animation("gun_on"):
		return
	_gun = on
	if ragdolled or action == "death":
		return
	action = "idle"
	player.clear_queue()
	player.play("gun_on" if on else "gun_off", BLEND)
	player.speed_scale = 1.0
	player.queue("gun_idle" if on else "idle")


## ---- grenades ------------------------------------------------------------------------------
const Grenades := preload("res://scripts/art/grenades.gd")
## Where the pouches hang on the belt, from the pelvis, in metres: left in front and right behind, so one is seen from every side.
const POUCH_AT := [Vector3(0.2, 0.04, 0.13), Vector3(-0.19, 0.04, -0.15)]
var _belt: BoneAttachment3D
var _held: BoneAttachment3D

## The squad's grenadier wears two pouches, `n` of them filled (more than two look like two). 0 takes them away.
func carry_grenades(n: int) -> void:
	if _belt != null:
		_belt.queue_free()
		_belt = null
	if n <= 0:
		if _held != null:
			_held.queue_free()
			_held = null
		return
	if skeleton == null:
		return
	_belt = _on_bone("pelvis")
	for i in 2:
		var p: Node3D = Grenades.pouch(unit_id.begins_with("ub_"), n > i)
		_belt.add_child(p)
		# the bone has axes of its own: hang the pouch as the standing man would wear it
		var rest := skeleton.get_bone_global_rest(skeleton.find_bone("pelvis"))
		p.transform = rest.affine_inverse() * Transform3D(Basis(Vector3.UP, atan2(POUCH_AT[i].x, POUCH_AT[i].z)).scaled(Vector3.ONE * SIZE_MEN), rest.origin + POUCH_AT[i] * SIZE_MEN)


## The grenade in the throwing hand. Taking it away returns where it was (global).
func hold_grenade(on: bool) -> Vector3:
	var at := global_position + Vector3(0, 2.2, 0)
	if _held != null:
		at = _held.global_position
		_held.queue_free()
		_held = null
	if on and skeleton != null:
		_held = _on_bone("hand_l")
		var g: Node3D = Grenades.make(unit_id.begins_with("ub_"))
		_held.add_child(g)
		g.scale = Vector3.ONE * SIZE_MEN * 1.2
		g.position = Vector3(0, 0.1, 0)
	return at


func _on_bone(bone: String) -> BoneAttachment3D:
	var b := BoneAttachment3D.new()
	skeleton.add_child(b)
	b.bone_name = bone
	return b


func duration(a: String) -> float:
	if player == null or not player.has_animation(_resolve(a)):
		return 0.0
	return player.get_animation(_resolve(a)).length


func _apply_props(r: String) -> void:
	for pn in SHOW_ONLY:
		for key in parts:
			if String(key).begins_with(pn) and is_instance_valid(parts[key]):
				parts[key].visible = r in SHOW_ONLY[pn]


## World position of the weapon muzzle. A shot is fired before its clip has raised the weapon: until then this is the place
## the muzzle is about to reach.
func muzzle() -> Vector3:
	var g := global_transform if is_inside_tree() else transform
	var aim: Variant = _aim.get(_path)
	if skeleton and _muzzle_bone >= 0 and is_inside_tree() and (aim == null or (action == "fire" and player.current_animation_position > BLEND)):
		var p := skeleton.global_transform * skeleton.get_bone_global_pose(_muzzle_bone).origin
		if p.y > g.origin.y + 0.2 or top() < 2.0:
			return p
	if low and aim != null and player.has_animation("fire_low"):
		aim.y -= LOW_DROP
	return g * (aim if aim != null else Vector3(0, 1.6, 0.5))


## Height of the health bar and of the point shots aim at.
func top() -> float:
	return TOPS.get(unit_id, 2.6) - (LOW_DROP if low and player.has_animation("fire_low") else 0.0)


func chest() -> float:
	return CHESTS.get(unit_id, 1.45) - (LOW_DROP if low and player.has_animation("fire_low") else 0.0)


## Detaches a limb for gore: arm_l, arm_r, head, leg_l, leg_r. The skinned limb is hidden on the body
## (a flesh stump shows) and a rigid copy frozen in its current pose is returned, pivoted at the joint,
## as a child of this model at the right world transform: reparent it (e.g. under a RigidBody3D).
## Returns null if the unit has no such limb or it is already gone.
func limb(limb_name: String) -> Node3D:
	if not is_inside_tree():
		return null
	if skeleton == null or not REGION_BIT.has(limb_name) or not regions.has(limb_name) or _gone & REGION_BIT[limb_name]:
		return null
	var pose := _pose_now()
	var holder := Node3D.new()
	holder.name = "limb_" + limb_name
	add_child(holder)
	var b := skeleton.find_bone(LIMB_BONE.get(limb_name, ""))
	var pivot := global_position
	if b >= 0:
		pivot = skeleton.global_transform * pose[b].origin
	# a ragdoll loses the physical bones of that limb as well
	for bn in LIMB_RAG.get(limb_name, []):
		var pb: PhysicalBone3D = _pbs.get(bn)
		if pb != null and is_instance_valid(pb):
			_pbs.erase(bn)
			pb.queue_free()
	holder.global_transform = Transform3D(global_basis.orthonormalized(), pivot)
	# a frozen copy of the skeleton keeps the limb in its pose (cheaper than skinning it on the CPU)
	var sk := Skeleton3D.new()
	for i in skeleton.get_bone_count():
		sk.add_bone(skeleton.get_bone_name(i))
		sk.set_bone_pose(i, pose[i])
	holder.add_child(sk)
	sk.global_transform = skeleton.global_transform
	var m := MeshInstance3D.new()
	m.mesh = regions[limb_name][0]
	m.skin = regions[limb_name][1]
	_copy_look(m)
	sk.add_child(m)
	m.skeleton = NodePath("..")
	_drop_region(REGION_BIT[limb_name])
	_loose.append([limb_name, holder])
	return holder


func _drop_region(bit: int) -> void:
	_gone |= bit
	parts["body"].set_instance_shader_parameter("gone", float(_gone))


## Loose pieces keep the unit's material and light.
func _copy_look(m: MeshInstance3D) -> void:
	m.set_surface_override_material(0, _skin_material())
	if not plain:
		m.layers = UNIT_LAYER
		m.set_instance_shader_parameter("readable", 1.0)


func _skin_material() -> Material:
	var m: Material = parts["body"].get_active_material(0)
	return _bare.get(m, m)


func limb_names() -> Array:
	var out := []
	for n in LIMB_BONE:
		if regions.has(n) and not _gone & REGION_BIT[n]:
			out.append(n)
	return out


## false for machines: Fx uses sparks and oil instead of blood.
func bleeds() -> bool:
	return not unit_id.begins_with("cc_") or unit_id == "cc_commander"


## ---- what bodies.gd needs ------------------------------------------------------------------
func set_died(t: float) -> void:
	died = t
	var all := find_children("*", "MeshInstance3D", true, false)
	for l in _loose:
		if is_instance_valid(l[1]):
			all.append(l[1].get_child(0).get_child(0))
	for mi in all:
		mi.set_instance_shader_parameter("died", t)


## Lies still, limbs included (Fx marks a limb that came to rest). t: seconds since death.
func at_rest(t: float) -> bool:
	if t > 8.0:
		return true
	if ragdolled and not settled:
		return false
	if not ragdolled and player != null and player.is_playing() and player.current_animation == "death":
		return false
	for l in _loose:
		if is_instance_valid(l[1]) and l[1].is_inside_tree() and not l[1].has_meta("rest"):
			return false
	return true


## Goes to the end of the death clip at once (nobody is looking).
func lie_down() -> void:
	set_mark(0)
	action = "death"
	if unit_id in ["ub_warplane", "ub_patrol_boat", "cc_kamikaze", "cc_recon_drone", "cc_strike_drone"]:
		player.pause()               # their clips end far below; the wreck is laid down as it is
	elif player != null and player.has_animation("death"):
		_apply_props("death")
		player.play("death", 0.0)
		player.seek(player.get_animation("death").length, true)
		player.pause()


## [simplified arrays, matrices per bone relative to c] of everything that is left of the unit.
func corpse_pieces(c: Vector3) -> Array:
	if skeleton == null or not parts.has("body"):
		return []
	var src: Dictionary = skeleton.get_meta("corpse", {})
	var to := Transform3D(Basis.IDENTITY, -c)
	var skin: Skin = parts["body"].skin
	var out := []
	var own := _bone_mats(to, skeleton, skin)
	for key: String in src:
		if src[key].is_empty() or key.begins_with("prop_shovel") or key.begins_with("prop_crystal"):
			continue
		var bit: int = REGION_BIT.get(key, PROP_BIT if key.begins_with("prop_") else 0)
		if _gone & bit:
			continue
		if bit == PROP_BIT and (own[src[key][5][0]] * src[key][0][0]).y < -1.5:
			continue                 # put away under the ground
		out.append([src[key], own])
	for l in _loose:
		if is_instance_valid(l[1]) and l[1].is_inside_tree() and src.has(l[0]):
			out.append([src[l[0]], _bone_mats(to, l[1].get_child(0), skin)])
	for rb in _rag_extra:
		var key := String(rb.name).trim_prefix("drop_") if is_instance_valid(rb) else ""
		if src.has(key) and not src[key].is_empty():
			for m in rb.get_children():
				if m is MeshInstance3D:
					out.append([src[key], [to * m.global_transform]])
	return out


func _bone_mats(to: Transform3D, sk: Skeleton3D, skin: Skin) -> Array:
	var out := []
	var base := to * sk.global_transform
	for i in skin.get_bind_count():
		var b := skin.get_bind_bone(i)
		if b < 0:
			b = sk.find_bone(skin.get_bind_name(i))
		out.append(base * sk.get_bone_global_pose(maxi(b, 0)) * skin.get_bind_pose(i))
	return out


func drop_loose() -> void:
	for l in _loose:
		if is_instance_valid(l[1]):
			l[1].queue_free()


func can_ragdoll() -> bool:
	return skeleton != null and skeleton.find_bone("pelvis") >= 0 and skeleton.find_bone("thigh_l") >= 0 and skeleton.find_bone("spine_03") >= 0


## Goes limp from the current animated pose: the animation stops, physical bones take over, and an impulse is
## applied at the bone nearest hit_point (global; ZERO = chest). After a few seconds the pose is baked into the
## skeleton and all physics is freed, so corpses cost nothing. Units without a humanoid skeleton play "death".
func ragdoll(impulse_dir: Vector3, strength := 1.0, hit_point := Vector3.ZERO) -> void:
	if ragdolled:
		return
	if can_ragdoll() and is_inside_tree():
		for i in RAG_SLOTS:
			if not (_slots & (1 << i)):
				_rag_slot = i
				_slots |= 1 << i
				break
	if _rag_slot < 0:
		play("death")
		return
	_rag_mask = 1 | (1 << (RAG_SLOT0 + _rag_slot))
	ragdolled = true
	if _gun:                                  # away from the gun, wherever the shot came from
		var back := -global_basis.z.normalized()
		impulse_dir = (back + impulse_dir.normalized() * 0.4).normalized()
	action = "death"
	carry_grenades(0)
	set_mark(0)
	if player:
		player.pause()
		player.active = false
	var start := _pose_now()
	_sim = PhysicalBoneSimulator3D.new()
	_sim.name = "Ragdoll"
	skeleton.add_child(_sim)
	var sk := skeleton.global_transform
	var scale_k := absf(sk.basis.get_scale().y)
	var gone := []           # limbs already blown off have no bones to simulate
	for ln in LIMB_RAG:
		if _gone & REGION_BIT[ln]:
			gone.append_array(LIMB_RAG[ln])
	for d in RAG_BONES:
		var bi := skeleton.find_bone(d[0])
		if bi < 0 or d[0] in gone:
			continue
		var rest := skeleton.get_bone_global_rest(bi)
		var ei := skeleton.find_bone(d[1]) if d[1] != "" else -1
		var blen: float = float(d[2]) * (rest.origin.distance_to(skeleton.get_bone_global_rest(ei).origin) if ei >= 0 else 1.0)
		var radius: float = d[3] * SIZE_MEN
		blen = maxf(blen, radius * 2.0 + 0.01)
		var pb := PhysicalBone3D.new()
		pb.name = "pb_" + String(d[0])
		# glTF bones point along +Y: the capsule sits half a bone length down the bone
		var off := Transform3D(Basis.IDENTITY, Vector3(0, blen * 0.5, 0))
		pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE
		pb.collision_layer = RAG_LAYER
		pb.collision_mask = _rag_mask
		pb.mass = d[4]
		pb.friction = 0.9
		pb.bounce = 0.0
		pb.linear_damp = 0.25
		pb.angular_damp = 2.2
		pb.can_sleep = true
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = radius
		cap.height = blen
		cs.shape = cap
		pb.add_child(cs)
		_sim.add_child(pb)
		pb.bone_name = d[0]
		pb.body_offset = off
		if d[5] == "cone":
			pb.joint_offset = Transform3D(Basis.IDENTITY, Vector3(0, -blen * 0.5, 0))
		elif d[5] == "hinge":
			# the hinge turns about the joint's Z: across the limb, so that a positive turn flexes it
			var along := (skeleton.get_bone_global_rest(ei).origin - rest.origin).normalized()
			var ax_g := along.cross(Vector3.BACK * float(d[6])).normalized()     # model forward is +Z (Vector3.BACK)
			var ax := (rest.basis.orthonormalized().inverse() * ax_g).normalized()
			var yy := (Vector3.UP - ax * ax.dot(Vector3.UP)).normalized()
			pb.joint_offset = Transform3D(Basis(yy.cross(ax), yy, ax), Vector3(0, -blen * 0.5, 0))
		# a joint's zero is the pose it is made in, so the bodies stand in the rest pose until all joints exist
		pb.global_transform = (sk * rest * off).orthonormalized()
		_pbs[d[0]] = pb
		_pb_off[d[0]] = off
	for d in RAG_BONES:
		var pb: PhysicalBone3D = _pbs.get(d[0])
		if pb == null:
			continue
		var par := skeleton.get_bone_parent(skeleton.find_bone(d[0]))
		while par >= 0 and not _pbs.has(skeleton.get_bone_name(par)):
			par = skeleton.get_bone_parent(par)
		var pp: PhysicalBone3D = _pbs[skeleton.get_bone_name(par)] if par >= 0 else null
		var q0 := (pp.global_basis.inverse() * pb.global_basis).get_rotation_quaternion() if pp != null else Quaternion.IDENTITY
		if d[5] == "cone":
			# a plain ball joint: the engine's own cone-twist joint blows up; _hold_joints() keeps the limits
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_PIN
			if pp != null:
				_cones.append([pp, pb, q0, deg_to_rad(d[6]), deg_to_rad(d[7])])
		elif d[5] == "hinge":
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_HINGE
			pb.set("joint_constraints/angular_limit_enabled", true)
			pb.set("joint_constraints/angular_limit_lower", -float(d[7]))   # the engine counts the other way round
			pb.set("joint_constraints/angular_limit_upper", 2.0)
			if pp != null:
				_hinges.append([pp, pb, q0, pb.joint_offset.basis.z, deg_to_rad(d[7])])
	for bn in _pbs:
		_pbs[bn].global_transform = (sk * start[skeleton.find_bone(bn)] * (_pb_off[bn] as Transform3D)).orthonormalized()
	_make_ground()
	_drop_props(start)
	_sim.physical_bones_start_simulation()
	# the hit: the whole body is shoved, the struck bone takes most of it
	var dir := impulse_dir.normalized() if impulse_dir.length() > 0.001 else Vector3.ZERO
	var near := "spine_03"
	if hit_point != Vector3.ZERO:
		var best := INF
		for bn in _pbs:
			if String(bn).begins_with("lowerarm") or String(bn).begins_with("calf"):
				continue         # shoving the light end bones only folds the joint
			var dd: float = _pbs[bn].global_position.distance_squared_to(hit_point)
			if dd < best:
				best = dd
				near = bn
	var power := clampf(strength, 0.2, 8.0) * scale_k
	for bn in _pbs:
		var pb2: PhysicalBone3D = _pbs[bn]
		pb2.linear_velocity = dir * (1.1 * power) + Vector3(randf_range(-0.25, 0.25), 0, randf_range(-0.25, 0.25))
		pb2.angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1))
	if _pbs.has(near):
		_pbs[near].apply_central_impulse(dir * (2.6 * power) * _pbs[near].mass)
	_rag_t = 0.0
	set_physics_process(true)


func _physics_process(dt: float) -> void:
	if not ragdolled or settled:
		set_physics_process(false)
		return
	_rag_t += dt
	if Engine.get_physics_frames() % 4 == _rag_slot % 4:
		_follow_ground()
	_hold_joints()
	if _rag_t > 1.2:
		# on the ground: bleed the last motion off so the corpse can be frozen
		var damp := lerpf(0.25, 5.0, clampf((_rag_t - 1.2) / 1.2, 0.0, 1.0))
		for bn in _pbs:
			if is_instance_valid(_pbs[bn]):
				_pbs[bn].linear_damp = damp
				_pbs[bn].angular_damp = 2.2 + damp * 2.0
	if _rag_t < RAG_SETTLE_MIN:
		return
	var moving := false
	for bn in _pbs:
		var pb: PhysicalBone3D = _pbs[bn]
		if is_instance_valid(pb) and (pb.linear_velocity.length() > 0.12 or pb.angular_velocity.length() > 0.6):
			moving = true
			break
	if not moving or _rag_t >= RAG_SETTLE_MAX:
		_freeze_ragdoll()


## Soft joint limits: a limb past its range is turned back, never snapped. They fade as the body comes to rest.
func _hold_joints() -> void:
	var k := clampf(3.0 - _rag_t, 0.15, 1.0)
	for c in _cones:
		if not is_instance_valid(c[0]) or not is_instance_valid(c[1]):
			continue
		var bb: Basis = c[1].global_basis.orthonormalized()
		var rest: Basis = c[0].global_basis.orthonormalized() * Basis(c[2] as Quaternion)
		var fix := Vector3.ZERO
		var swing := rest.y.angle_to(bb.y)
		if swing > c[3]:
			var ax := bb.y.cross(rest.y)
			if ax.length_squared() > 1e-6:
				fix += ax.normalized() * minf((swing - c[3]) * 10.0, 6.0)
		var dq := (rest.inverse() * bb).get_rotation_quaternion()
		var twist := wrapf(2.0 * atan2(dq.y, dq.w), -PI, PI)
		if absf(twist) > c[4]:
			fix -= bb.y * clampf((twist - signf(twist) * c[4]) * 10.0, -6.0, 6.0)
		_turn_back(c[0], c[1], fix * k, 0.6)
	for c in _hinges:
		if not is_instance_valid(c[0]) or not is_instance_valid(c[1]):
			continue
		var bb: Basis = c[1].global_basis.orthonormalized()
		var rest: Basis = c[0].global_basis.orthonormalized() * Basis(c[2] as Quaternion)
		var dq := (rest.inverse() * bb).get_rotation_quaternion()
		var ax: Vector3 = c[3]
		var flex := wrapf(2.0 * atan2(Vector3(dq.x, dq.y, dq.z).dot(ax), dq.w), -PI, PI)
		if flex < -1.9:
			flex += TAU          # folded right through: come back the way it went
		var over := flex - (float(c[4]) - 0.3) if flex > c[4] - 0.3 else minf(flex, 0.0)
		if over != 0.0:
			_turn_back(c[0], c[1], bb * ax * clampf(-over * 25.0, -18.0, 18.0), 1.0)


## Gives body b at least the spin `fix` relative to its parent a; the parent takes a small share back.
func _turn_back(a: PhysicalBone3D, b: PhysicalBone3D, fix: Vector3, gain: float) -> void:
	if fix == Vector3.ZERO:
		return
	var n := fix.normalized()
	var dv := fix.length() - (b.angular_velocity - a.angular_velocity).dot(n)
	if dv > 0.0:
		b.angular_velocity += n * dv * gain
		a.angular_velocity -= n * dv * gain * minf(0.4, b.mass / a.mass)


## Global (skeleton space) pose of every bone right now: physical bones while simulating, otherwise the skeleton.
func _pose_now() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var n := skeleton.get_bone_count()
	out.resize(n)
	var live := ragdolled and not settled and _sim != null
	var inv := skeleton.global_transform.affine_inverse()
	for i in n:
		var bn := skeleton.get_bone_name(i)
		if not live:
			out[i] = skeleton.get_bone_global_pose(i)
			continue
		var pb: PhysicalBone3D = _pbs.get(bn)
		if pb != null and is_instance_valid(pb) and pb.is_inside_tree():
			out[i] = inv * pb.global_transform * (_pb_off[bn] as Transform3D).affine_inverse()
		else:
			# parents always come first in a glTF skeleton
			var par := skeleton.get_bone_parent(i)
			out[i] = (out[par] * skeleton.get_bone_pose(i)) if par >= 0 else skeleton.get_bone_pose(i)
	return out


func _freeze_ragdoll() -> void:
	if settled:
		return
	var pose := _pose_now()
	settled = true
	set_physics_process(false)
	if _sim != null:
		_sim.physical_bones_stop_simulation()
		_sim.queue_free()
		_sim = null
	_pbs.clear()
	_cones.clear()
	_hinges.clear()
	# bake: write the limp pose into the skeleton (parents first) and leave it there
	for i in skeleton.get_bone_count():
		var par := skeleton.get_bone_parent(i)
		var local := pose[i] if par < 0 else pose[par].affine_inverse() * pose[i]
		skeleton.set_bone_pose_position(i, local.origin)
		skeleton.set_bone_pose_rotation(i, local.basis.get_rotation_quaternion())
	for rb in _rag_extra:
		if is_instance_valid(rb):
			rb.freeze = true
			rb.collision_layer = 0
			rb.collision_mask = 0
	if _rag_ground != null and is_instance_valid(_rag_ground):
		_rag_ground.queue_free()
		_rag_ground = null
	_free_slot()


## Ground height under a point: bridge decks count; without a built World the height the unit died at.
func _ground_y(p: Vector3) -> float:
	var world := get_node_or_null("/root/World")
	if world == null or world.get("data") == null:
		return global_position.y
	var h: float = world.height_at(p)
	return global_position.y if is_nan(h) else h


func _make_ground() -> void:
	_rag_ground = StaticBody3D.new()
	_rag_ground.name = "RagGround"
	_rag_ground.top_level = true
	_rag_ground.collision_layer = 1 << (RAG_SLOT0 + _rag_slot)
	_rag_ground.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	_rag_ground.add_child(cs)
	add_child(_rag_ground)
	_follow_ground()


## Lays the private plane on the terrain under the body.
func _follow_ground() -> void:
	if _rag_ground == null or not _pbs.has("pelvis"):
		return
	var p: Vector3 = _pbs["pelvis"].global_position
	const R := 0.6
	var dx := _ground_y(p + Vector3(R, 0, 0)) - _ground_y(p - Vector3(R, 0, 0))
	var dz := _ground_y(p + Vector3(0, 0, R)) - _ground_y(p - Vector3(0, 0, R))
	var n := Vector3(clampf(-dx, -1.2, 1.2), 2.0 * R, clampf(-dz, -1.2, 1.2)).normalized()
	p.y = _ground_y(p)
	var up := Quaternion(Vector3.UP, n)
	var xf := Transform3D(Basis(up), p)
	if not _rag_ground.global_transform.is_equal_approx(xf):
		_rag_ground.global_transform = xf


## Where the body lies now (global): blood pools and sparks follow it.
func pelvis_position() -> Vector3:
	if not is_inside_tree() or skeleton == null:
		return global_position if is_inside_tree() else position
	var pb: PhysicalBone3D = _pbs.get("pelvis")
	if pb != null and is_instance_valid(pb):
		return pb.global_position
	var b := skeleton.find_bone("pelvis")
	return skeleton.global_transform * skeleton.get_bone_global_pose(b).origin if b >= 0 else global_position


func _exit_tree() -> void:
	_free_slot()


func _free_slot() -> void:
	if _rag_slot >= 0:
		_slots &= ~(1 << _rag_slot)
		_rag_slot = -1


## Skin bind that carries (the first vertex of) a rigid prop.
static func _rigid_bind(mesh: Mesh) -> int:
	var arr := mesh.surface_get_arrays(0)
	for k in 4:
		if arr[Mesh.ARRAY_WEIGHTS][k] > 0.5:
			return int(arr[Mesh.ARRAY_BONES][k])
	return 0


## Held weapons and tools fall on their own.
func _drop_props(pose: Array[Transform3D]) -> void:
	var held := {}
	for key in regions:
		if not REGION_BIT.has(key):
			held[key] = regions[key]
	for key in parts:
		if parts[key].visible and key != "body":
			held[key] = [parts[key].mesh, parts[key].skin]
			parts[key].visible = false
	if not held.is_empty():
		_drop_region(PROP_BIT)
	for key in held:
		var mesh: Mesh = held[key][0]
		var skin: Skin = held[key][1]
		# a prop rides rigidly on one bone: its bind-pose mesh is reused as it is, and its box fits it tightly
		if not _prop_bind.has(mesh):
			_prop_bind[mesh] = _rigid_bind(mesh)
		var bind: int = _prop_bind[mesh]
		var bi := skin.get_bind_bone(bind)
		if bi < 0:
			bi = skeleton.find_bone(skin.get_bind_name(bind))
		if bi < 0:
			continue
		var xf := skeleton.global_transform * pose[bi] * skin.get_bind_pose(bind)
		var bb := mesh.get_aabb()
		if bb.size.length() < 0.01 or (xf * bb.get_center()).y < global_position.y - 1.5:
			continue               # parked under the ground
		var rb := RigidBody3D.new()
		rb.name = "drop_" + String(key)
		rb.top_level = true
		rb.collision_layer = RAG_LAYER
		rb.collision_mask = _rag_mask
		rb.mass = 3.5
		rb.angular_damp = 1.5
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = bb.size.max(Vector3(0.04, 0.04, 0.04))
		cs.shape = box
		rb.add_child(cs)
		var m := MeshInstance3D.new()
		m.mesh = mesh
		_copy_look(m)
		m.position = -bb.get_center()
		rb.add_child(m)
		add_child(rb)
		rb.global_transform = (xf * Transform3D(Basis.IDENTITY, bb.get_center())).orthonormalized()
		rb.linear_velocity = Vector3(randf_range(-0.6, 0.6), 0.8, randf_range(-0.6, 0.6))
		rb.angular_velocity = Vector3(randf_range(-3, 3), randf_range(-3, 3), randf_range(-3, 3))
		_rag_extra.append(rb)
