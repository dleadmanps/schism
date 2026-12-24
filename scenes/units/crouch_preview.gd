extends Node3D
## The crouched clips beside the standing ones, and a sandbag height block (owner: units).
##   timeout 60 godot --path . --resolution 1920x1080 scenes/units/crouch_preview.tscn -- --shots=shots/units
## With --infantry: throwing a grenade, and getting on a gun, firing and leaving it.
## With --climb: the clip `climb` step by step over a barricade, from the game camera and from the side.

func _ready() -> void:
	var out := "shots/units"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="): out = a.substr(8)
	var svp := SubViewport.new()
	svp.size = Vector2i(1920, 1080)
	svp.own_world_3d = true
	svp.msaa_3d = Viewport.MSAA_4X
	svp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(svp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.3, 0.32, 0.25)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.5, 0.55, 0.6)
	var we := WorldEnvironment.new()
	we.environment = env
	svp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -20, 0)
	sun.shadow_enabled = true
	svp.add_child(sun)
	var fl := MeshInstance3D.new()
	fl.mesh = PlaneMesh.new()
	fl.mesh.size = Vector2(80, 80)
	svp.add_child(fl)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 11.0
	svp.add_child(cam)
	if OS.get_cmdline_user_args().has("--climb"):
		await _climb(svp, cam, out)
		get_tree().quit()
		return
	if OS.get_cmdline_user_args().has("--infantry"):
		await _infantry(svp, cam, out)
		get_tree().quit()
		return
	var clips := [["idle", 0.5], ["idle_low", 0.5], ["fire", 0.05], ["fire_low", 0.05], ["duck", 0.1], ["duck", 0.4], ["duck_low", 0.4]]
	var row := 0
	for id in ["ub_rifleman", "cc_android", "ub_hexer", "ub_shaman", "cc_commander"]:
		for i in clips.size():
			var m: Node3D = get_node("/root/Art").unit(id, 3)
			svp.add_child(m)
			m.position = Vector3(i * 2.9 - 8.7, 0, row * 3.4 - 6.0)
			m.rotation.y = 0.9
			if not m.player.has_animation("duck"):
				load("res://scripts/art/crouch_clips.gd").add_clips(m.player, m.skeleton)
			m.player.play(clips[i][0])
			m.player.seek(clips[i][1], true)
			m.player.pause()
		row += 1
	for v in [["iso", Vector3(-35.264, 0, 0), 17.5], ["side", Vector3(-8, 0, 0), 10.0]]:
		cam.size = v[2]
		cam.rotation_degrees = v[1]
		cam.position = cam.basis.z * 40.0 + Vector3(0, 1.0, 0.0 if v[0] == "iso" else -5.0)
		cam.near = 1.0 if v[0] == "iso" else 38.0
		for i in 20:
			await get_tree().process_frame
		svp.get_texture().get_image().save_png(out + "/crouch_" + v[0] + ".png")
	print("CROUCH DONE")
	get_tree().quit()


func _climb(svp: SubViewport, cam: Camera3D, out: String) -> void:
	var st: Node3D = load("res://scripts/world/structures.gd").new()
	svp.add_child(st)
	const STEPS := [0.0, 0.14, 0.24, 0.33, 0.42, 0.5, 0.58, 0.68, 0.79, 0.92]
	var ids := ["ub_shaman", "ub_hexer", "ub_worker", "cc_worker", "cc_android"]
	var men := []
	for row in ids.size():
		for i in STEPS.size():
			var spot := Node3D.new()
			svp.add_child(spot)
			for yaw in [0.0, PI]:
				var w: Node3D = st.make("barr_ub_a" if row % 2 == 0 else "barr_cc_a")
				spot.add_child(w)
				w.rotation.y = yaw
				w.scale.z = -1.0 if yaw > 0.0 else 1.0
			var m: Node3D = get_node("/root/Art").unit(ids[row], 3)
			spot.add_child(m)
			m.position.z = lerpf(-1.24, 1.24, STEPS[i])
			if not m.player.has_animation("climb"):
				load("res://scripts/art/crouch_clips.gd").add_clips(m.player, m.skeleton)
			m.player.play("climb")
			m.player.seek(STEPS[i], true)
			m.player.pause()
			men.append([spot, i, row])
	for v in [["iso", Vector3(-35.264, 0, 0), 25.0, 0.78], ["side", Vector3(-4, 0, 0), 22.0, PI / 2], ["back", Vector3(-12, 0, 0), 22.0, PI]]:
		cam.size = v[2]
		cam.rotation_degrees = v[1]
		cam.position = cam.basis.z * 60.0 + Vector3(0, 0.0 if v[0] == "iso" else 8.0, 0)
		cam.near = 1.0
		for m in men:
			m[0].rotation.y = v[3]
			m[0].position = Vector3(m[1] * 4.3 - 19.3, 0, m[2] * 7.0 - 14.0) if v[0] == "iso" else Vector3(m[1] * 3.9 - 17.5, 16.0 - m[2] * 4.2, 0)
			for w in m[0].get_children():
				w.visible = true
		for i in 20:
			await get_tree().process_frame
		svp.get_texture().get_image().save_png(out + "/climb_" + v[0] + ".png")
	print("CLIMB DONE")


func _infantry(svp: SubViewport, cam: Camera3D, out: String) -> void:
	var G: GDScript = load("res://scripts/art/crouch_clips.gd")
	var men := []
	var row := 0
	for id in ["ub_rifleman", "cc_android"]:
		for clips in [["throw", [0.0, 0.12, 0.24, 0.34, 0.42, 0.5, 0.58, 0.7, 0.82]], ["gun_on", [0.0, 0.12, 0.24, 0.34, 0.44, 0.6]]]:
			var steps: Array = clips[1].map(func(t: float) -> Array: return [clips[0], t])
			if clips[0] == "gun_on":
				steps += [["gun_idle", 0.6], ["gun_fire", 0.03], ["gun_fire", 0.12]]
			for i in steps.size():
				var m: Node3D = get_node("/root/Art").unit(id, 3)
				svp.add_child(m)
				m.carry_grenades(2 if steps[i][1] < 0.12 else 1)
				if steps[i][0] == "throw" and steps[i][1] >= 0.2 and steps[i][1] < 0.5:
					m.hold_grenade(true)
				if clips[0] == "gun_on":       # stand-in for the grips
					for x in [-1.0, 1.0]:
						var b := MeshInstance3D.new()
						b.mesh = BoxMesh.new()
						b.mesh.size = Vector3(0.05, 0.22, 0.05)
						m.add_child(b)
						b.position = Vector3(G.GRIP.x * x, G.GRIP.y, G.GRIP.z)
				m.player.play(steps[i][0])
				m.player.seek(steps[i][1], true)
				m.player.pause()
				men.append([m, i, row])
			row += 1
	for v in [["iso", Vector3(-35.264, 0, 0), 17.0, 0.78], ["side", Vector3(-4, 0, 0), 16.0, PI / 2], ["back", Vector3(-20, 0, 0), 16.0, PI * 0.85]]:
		cam.size = v[2]
		cam.rotation_degrees = v[1]
		cam.position = cam.basis.z * 60.0 + Vector3(0, 0.0 if v[0] == "iso" else 8.0, 0)
		for m in men:
			m[0].rotation.y = v[3]
			m[0].position = Vector3(m[1] * 3.0 - 12.0, 0, m[2] * 6.0 - 8.0) if v[0] == "iso" else Vector3(m[1] * 3.0 - 12.0, 12.5 - m[2] * 3.7, 0)
		for i in 20:
			await get_tree().process_frame
		svp.get_texture().get_image().save_png(out + "/infantry_" + v[0] + ".png")
	for m in [men[0][0], men[-1][0]]:            # on the gun and off again through man_gun
		m.player.stop()
		m.play("idle")
		var seen := []
		m.man_gun(true)
		m.play("idle")
		seen.append(m.player.current_animation)
		await get_tree().create_timer(0.8).timeout
		seen.append(m.player.current_animation)
		m.play("fire")
		seen.append(m.player.current_animation)
		m.man_gun(false)
		seen.append(m.player.current_animation)
		await get_tree().create_timer(0.8).timeout
		seen.append(m.player.current_animation)
		print("GUNNER ", "PASS " if str(seen) == str([&"gun_on", &"gun_idle", &"gun_fire", &"gun_off", &"idle"]) else "FAIL ", seen)
	print("INFANTRY DONE")
