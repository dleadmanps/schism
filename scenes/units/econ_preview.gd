extends "res://scenes/units/readability.gd"
## Pictures of the economy buildings beside HQ and post, at game zoom, with a few men for size (owner: units).
##   timeout 120 godot --path . --resolution 1920x1080 scenes/units/econ_preview.tscn -- --shots=shots/units

func _cast(at: Vector3, _after: bool, _count := 0) -> void:
	pass


func _secs(_s: float) -> void:
	if world.structures == null or cam == null or not _models.is_empty():
		await super(0.3)
		return
	_models.append(self)
	for land in 2:
		var at := _spot(land == 1)
		world.veg.clear_area(at, 26.0, true)
		var id := "cc_datacenter" if land == 1 else "ub_farm"
		var right := cam.global_basis.x
		var n: Node3D = world.structures.place(id, at, 0.0)
		world.structures.place("cc_hq" if land == 1 else "ub_hq", at + right * 17.0, PI * 0.25)
		world.structures.place("cc_post" if land == 1 else "ub_post", at - right * 13.0, 0.0)
		for i in 4:
			var m: Node3D = art.unit(["cc_worker", "cc_android"][i % 2] if land == 1 else ["ub_worker", "ub_rifleman"][i % 2], i)
			stage.add_child(m)
			m.position = at + Vector3(-3 + i * 2.2, 0, 7.6 + (i % 2) * 0.8)
			m.position.y = world.ground_at(m.position)
			m.play("idle")
			m.set_mark(1)
		for shot in [["", 26.0, "idle"], ["_34", 46.0, "idle"], ["_dead", 26.0, "destroyed"]]:
			world.setup_camera(cam, at, shot[1])
			n.set_state(shot[2])
			await super(2.0)
			svp.get_texture().get_image().save_png(shots + "/" + id + shot[0] + ".png")
	print("ECON PREVIEW DONE")
	get_tree().quit()
