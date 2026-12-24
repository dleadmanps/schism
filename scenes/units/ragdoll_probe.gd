extends Node3D
## Ragdoll probe: five humanoids die from five directions, limbs come off, corpses settle and are baked.
##   tools/godot.sh scenes/units/ragdoll_probe.tscn            (prints RAGDOLL_PROBE OK / FAILED)
##   tools/godot.sh scenes/units/--fixed-fps 60 scenes/units/ragdoll_probe.tscn -- --mass   (24 at once through Fx.gore_death: cost, all at rest)
##   timeout 90 godot --path . scenes/units/ragdoll_probe.tscn -- --shot=shots/ragdoll.png
const ArtScript := preload("res://scripts/art/art.gd")
const CAST := [["ub_rifleman", 0, "fire"], ["ub_rifleman", 3, "move"], ["ub_shaman", 0, "idle"], ["cc_android", 0, "fire"], ["ub_hexer", 0, "move"], ["cc_commander", 0, "idle"], ["ub_worker", 1, "ability"], ["cc_worker", 0, "ability"]]
const DIRS := [Vector3(0, 0.2, -1), Vector3(1, 0.3, 0), Vector3(-1, 0.1, 0.4), Vector3(0.3, 0.2, 1), Vector3(-0.7, 0.8, -0.7), Vector3(0.6, 0.1, -0.6)]
var art: Node
var units: Array[Node3D] = []
var t := 0.0
var stage := 0
var shot := ""
var cam: Camera3D
var loose := []
var ranges := {}       # flexion of every knee and elbow: smallest, largest
var last := {}         # and where it ended
var flat := false
var vmax := {}
var snaps := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			shot = a.substr(7)
		elif a == "--mass":
			_mass.call_deferred()
		elif a == "--flat":      # bare ground and a closer camera
			flat = true
	art = get_node_or_null("/root/Art")
	if art == null:
		art = ArtScript.new()
		add_child(art)
	var world := get_node_or_null("/root/World")
	var on_terrain := false
	if not flat and world != null and world.has_method("build") and world.has_method("test_map"):
		world.build(world.test_map(), self)
		world.make_environment(self)
		on_terrain = true
	else:
		_flat_stage()
	var c := Vector3(32, 0, 32) if on_terrain else Vector3.ZERO
	if on_terrain:
		var ws: Vector2 = world.world_size()
		c = Vector3(ws.x * 0.5, 0, ws.y * 0.5)
	for i in CAST.size():
		var m: Node3D = art.unit(CAST[i][0], CAST[i][1])
		add_child(m)
		var p := c + Vector3((i - 2.5) * 1.5, 0, (i - 2.5) * -1.5)
		if on_terrain:
			p.y = world.ground_at(p)
		m.position = p
		m.rotation.y = 0.7 * i
		m.play(CAST[i][2])
		units.append(m)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.rotation_degrees = Vector3(-35.264, 45, 0)
	cam.size = 5.0 if flat else 9.0
	cam.far = 400.0
	add_child(cam)
	var f := units[2].position.lerp(units[3].position, 0.5)
	cam.position = f + Vector3(0, 0.6, 0) + cam.basis.z * 80.0
	cam.make_current()
	if shot != "":
		get_window().size = Vector2i(1920, 1080)


func _flat_stage() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -115, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.4, 0.45, 0.5)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.65, 0.75)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(80, 80)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.36, 0.35, 0.26)
	g.material_override = gm
	add_child(g)


func _throw(n: Node3D, v: Vector3) -> void:
	if n == null:
		return
	loose.append([n, v, n.global_position.y - 0.9])


## signed flexion of a knee or elbow (degrees), measured on the bones themselves
func _flex(m: Node3D, pose: Array, up: String, lo: String, end: String, fwd: float) -> float:
	var sk: Skeleton3D = m.skeleton
	var iu := sk.find_bone(up); var il := sk.find_bone(lo); var ie := sk.find_bone(end)
	var ru := sk.get_bone_global_rest(iu); var rl := sk.get_bone_global_rest(il)
	var axis := (rl.origin - ru.origin).cross(Vector3.BACK * fwd).normalized()
	axis = pose[iu].basis.orthonormalized() * (ru.basis.orthonormalized().inverse() * axis)
	var a: Vector3 = pose[il].origin - pose[iu].origin
	var b: Vector3 = pose[ie].origin - pose[il].origin
	return rad_to_deg(a.signed_angle_to(b, axis))


func _physics_process(_dt: float) -> void:
	for i in units.size():
		var m := units[i]
		if not m.ragdolled or m.settled:
			continue
		for bn in m._pbs:
			if is_instance_valid(m._pbs[bn]):
				vmax[i] = maxf(vmax.get(i, 0.0), m._pbs[bn].linear_velocity.length())
		if m._rag_t < 0.1:
			continue
		var pose: Array = m._pose_now()
		var names: Array = m.limb_names()
		if not ranges.has(i):
			ranges[i] = {}
		for s in ["l", "r"]:
			for j in [["knee_", "leg_", "thigh_", "calf_", "foot_", -1.0], ["elbow_", "arm_", "upperarm_", "lowerarm_", "hand_", 1.0]]:
				if not names.has(j[1] + s):
					continue
				var f := _flex(m, pose, j[2] + s, j[3] + s, j[4] + s, j[5])
				if not last.has(i):
					last[i] = {}
				last[i][j[0] + s] = f
				var r: Vector2 = ranges[i].get(j[0] + s, Vector2(f, f))
				ranges[i][j[0] + s] = Vector2(minf(r.x, f), maxf(r.y, f))


func _process(dt: float) -> void:
	t += dt
	for l in loose:     # stand-in for Fx: thrown limbs fly and land
		var n: Node3D = l[0]
		if n.global_position.y > l[2] + 0.12 or l[1].y > 0:
			l[1].y -= 9.8 * dt
			n.global_position += l[1] * dt
			n.rotate_x(4.0 * dt)
	if shot != "" and snaps < 3 and stage >= 1 and t > [1.15, 1.6, 2.4][snaps]:
		snaps += 1
		_save(shot.replace(".png", "_%d.png" % snaps))
	if stage == 0 and t > 0.8:
		stage = 1
		_throw(units[1].limb("arm_l"), Vector3(1.5, 3.0, 0.5))      # lost before the ragdoll starts
		for i in units.size():
			var m := units[i]
			var us := Time.get_ticks_usec()
			m.ragdoll(DIRS[i % DIRS.size()], 1.0 + (i % 6) * 0.6, m.global_position + Vector3(0, 1.2 if i % 2 == 0 else 0.5, 0))
			print(m._pbs.keys().size(), " bodies, ragdoll() %s %.1f ms" % [m.unit_id, (Time.get_ticks_usec() - us) / 1000.0])
	elif stage == 1 and t > 1.3:
		stage = 2
		var us := Time.get_ticks_usec()
		_throw(units[0].limb("head"), Vector3(-0.5, 3.5, -1.5))     # lost while limp
		print("limb(head) %.1f ms" % ((Time.get_ticks_usec() - us) / 1000.0))
		_throw(units[3].limb("leg_r"), Vector3(1.0, 2.5, 1.5))
		_throw(units[4].limb("arm_r"), Vector3(-1.5, 3.0, 0.5))
	elif stage == 2 and t > 8.0:
		stage = 3
		var bad := 0
		for i in units.size():
			var m := units[i]
			var hy: float = m.pelvis_position().y - m.global_position.y
			var rg: Dictionary = ranges.get(i, {})
			var info := []
			for k in rg:
				info.append("%s=%.0f..%.0f>%.0f" % [k, rg[k].x, rg[k].y, last[i][k]])
				if last[i][k] < -15.0 or last[i][k] > 160.0 or rg[k].x < -60.0:
					bad += 1
			var ok: bool = m.ragdolled and m.settled and absf(hy) < 1.0 and vmax.get(i, 0.0) < 25.0
			if not ok:
				bad += 1
			print(m.unit_id, " ragdolled=", m.ragdolled, " settled=", m.settled, " after %.1fs" % m._rag_t, " pelvis_h=%.2f vmax=%.1f " % [hy, vmax.get(i, 0.0)], " ".join(info), " limbs=", m.limb_names(), " bleeds=", m.bleeds())
		print("RAGDOLL_PROBE ", "OK" if bad == 0 else "FAILED %d" % bad)
		if shot != "":
			await _save(shot)
		get_tree().quit(1 if bad else 0)


func _save(path: String) -> void:
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://" + path.get_base_dir()))
	get_viewport().get_texture().get_image().save_png("res://" + path)
	print("SHOT ", path)


func _mass() -> void:
	set_process(false)
	for u in units:
		u.queue_free()
	units.clear()
	var c: Vector3 = cam.position - cam.basis.z * 80.0
	for i in 24:
		var m: Node3D = art.unit("cc_android" if i % 4 == 3 else "ub_rifleman", i)
		add_child(m)
		m.position = c + Vector3(i % 6 * 1.2, 0, i / 6 * 1.2)
		var w := get_node_or_null("/root/World")
		if w != null and w.get("data") != null:
			m.position.y = w.ground_at(m.position)
		m.play("fire")
		units.append(m)
	for k in 20:
		await get_tree().physics_frame
	var us := Time.get_ticks_usec()
	var fx := get_node_or_null("/root/Fx")
	for i in units.size():
		var d := Vector3(cos(i), 0, sin(i))
		if fx != null:
			fx.gore_death(units[i].global_position, d, units[i], [0.4, 1.0, 2.5][i % 3])
		else:
			units[i].ragdoll(d, 1.0)
	print("24 deaths in one frame: %.1f ms" % ((Time.get_ticks_usec() - us) / 1000.0))
	var real := Time.get_ticks_usec()       # with --fixed-fps 60 the loop runs flat out: wall time = cost
	for k in 120:
		await get_tree().physics_frame
	print("120 steps with everybody falling: %.2f ms a step" % ((Time.get_ticks_usec() - real) / 120000.0))
	for k in 240:
		await get_tree().physics_frame
	real = Time.get_ticks_usec()
	for k in 60:
		await get_tree().physics_frame
	print("60 steps after they froze: %.2f ms a step" % ((Time.get_ticks_usec() - real) / 60000.0))
	var rag := 0
	var bad := 0
	for m in units:
		if not is_instance_valid(m):
			continue
		if m.ragdolled:
			rag += 1
		if (m.ragdolled and not m.settled) or m.pelvis_position().distance_to(m.global_position) > 12.0:
			bad += 1
	print("ragdolls=%d of %d (the rest played the clip)" % [rag, units.size()])
	print("RAGDOLL_MASS ", "OK" if bad == 0 else "FAILED %d" % bad)
	get_tree().quit(1 if bad else 0)
