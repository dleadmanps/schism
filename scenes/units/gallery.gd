extends Node3D
## Unit gallery: every unit playing every animation, seen through the game's fixed isometric camera.
##   timeout 60 godot --path . scenes/units/gallery.tscn -- --shots=shots/units
## Optional: --only=ub_rifleman,cc_android  --gore (detach limbs on the last column)

const ArtScript := preload("res://scripts/art/art.gd")
const ACTIONS := ["idle", "move", "fire", "death", "ability", "plant", "dig", "enter", "emerge", "dive"]

var art: Node
var cam: Camera3D
var rows := []
var shots_dir := ""
var t := 0.0
var page := 0
var pages := []
var gore := false
var cam_size := 13.0
var per_page := 5


func _ready() -> void:
	art = get_node_or_null("/root/Art")
	if art == null:
		art = ArtScript.new()
		add_child(art)
	var only := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots_dir = a.substr(8)
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(","))
		elif a.begins_with("--per="):
			per_page = int(a.substr(6))
		elif a == "--gore":
			gore = true
	_stage()
	var z := 0.0
	for id in art.ids():
		if not only.is_empty() and not (id in only):
			continue
		if not art.has_unit(id):
			continue
		var probe: Node3D = art.unit(id, 0)
		var acts := []
		for a in ACTIONS:
			if probe.has_action(a) and (a == "idle" or probe._resolve(a) != "idle") and not (probe._resolve(a) in acts.map(func(x): return probe._resolve(x))):
				acts.append(a)
		probe.free()
		var big: bool = id in ["ub_technical", "ub_patrol_boat", "ub_warplane", "cc_sentinel"]
		var step := 5.0 if big else 2.2
		var nvar: int = art.variant_count(id)
		var x := 0.0
		var lab := Label3D.new()
		lab.text = id
		lab.font_size = 96
		lab.pixel_size = 0.004
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.position = Vector3(-2.5, 0.2, z)
		add_child(lab)
		var i := 0
		for a in acts:
			var m: Node3D = art.unit(id, i)
			add_child(m)
			m.position = Vector3(x, 0.0 if not id in ["cc_kamikaze", "cc_recon_drone", "cc_strike_drone", "ub_warplane"] else 1.6, z)
			m.rotation.y = deg_to_rad(20.0)
			m.play(a)
			var l2 := Label3D.new()
			l2.text = a
			l2.font_size = 48
			l2.pixel_size = 0.004
			l2.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			l2.position = Vector3(x, 0.05, z + 1.1)
			l2.modulate = Color(1, 1, 0.7)
			add_child(l2)
			rows.append({"m": m, "a": a})
			x += step
			i += 1
		# the remaining variants, idle, facing different ways
		for v in range(i, nvar):
			var m2: Node3D = art.unit(id, v)
			add_child(m2)
			m2.position = Vector3(x, 0, z)
			m2.rotation.y = deg_to_rad(40.0 * v)
			m2.play("idle")
			x += step * 0.8
		pages.append(Vector3(maxf(x - step, 0.0) * 0.5, 0.8, z))
		z += 4.0 if not big else 7.0
	if shots_dir != "":
		# screenshots: a few wide pages with several rows each instead of one page per unit
		get_window().size = Vector2i(1920, 1080)
		var grouped := []
		var k := 0
		while k < pages.size():
			var grp: Array = pages.slice(k, k + per_page)
			var c := Vector3.ZERO
			for g in grp:
				c += g
			c /= grp.size()
			c.x = 9.0
			grouped.append(c)
			k += per_page
		pages = grouped
		cam_size = 27.0
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://" + shots_dir))
	_frame(0)


func _stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.5, 0.55)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.68, 0.8)
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	env.glow_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, -115, 0)
	sun.light_energy = 1.6
	sun.light_color = Color(1.0, 0.95, 0.86)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 80.0
	sun.shadow_blur = 0.6
	add_child(sun)
	var g := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	g.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.36, 0.35, 0.26)
	gm.roughness = 0.95
	g.material_override = gm
	add_child(g)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.rotation_degrees = Vector3(-35.264, 45, 0)
	cam.near = 0.1
	cam.far = 300.0
	add_child(cam)
	cam.make_current()


func _frame(i: int) -> void:
	if pages.is_empty():
		return
	var c: Vector3 = pages[i % pages.size()]
	cam.size = cam_size
	cam.position = c + cam.basis.z * 60.0


func _process(dt: float) -> void:
	t += dt
	# replay one-shot actions so the gallery keeps moving
	for r in rows:
		var m: Node3D = r["m"]
		if m.player and not m.player.is_playing() and fmod(t, 4.0) < dt:
			m.play(r["a"])
	if shots_dir == "":
		if Input.is_action_just_pressed("ui_right"):
			page += 1
			_frame(page)
		if Input.is_action_just_pressed("ui_left"):
			page = maxi(0, page - 1)
			_frame(page)
		return
	# screenshot mode: one shot per page, taken 0.9 s after framing it
	if t > 1.3:
		if gore and page == 0:
			pass
		var img := get_viewport().get_texture().get_image()
		img.save_png("res://%s/gallery_%02d.png" % [shots_dir, page])
		print("SHOT ", page)
		page += 1
		t = 0.0
		if page >= pages.size():
			get_tree().quit()
			return
		_frame(page)
		for r in rows:
			r["m"].play(r["a"])
