extends SceneTree
## Headless smoke test of Art: tools/godot.sh -s res://scenes/units/art_test.gd
func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	await process_frame
	var art: Node = load("res://scripts/art/art.gd").new()
	root.add_child(art)
	var bad := 0
	for id in art.ids() + ["no_such_unit"]:
		for v in art.variant_count(id):
			var m: Node3D = art.unit(id, v)
			if m == null:
				print("NULL ", id); bad += 1; continue
			root.add_child(m)
			var acts := []
			for a in ["idle", "move", "fire", "death", "ability", "plant", "dig", "enter", "emerge", "dive", "bogus"]:
				m.play(a)
				if m.has_action(a) and m.player.current_animation != "":
					acts.append("%s=%s(%.1f)" % [a, m.player.current_animation, m.duration(a)])
			await process_frame
			var mz: Vector3 = m.muzzle()
			var limbs: Array = m.limb_names()
			var got := 0
			for l in ["arm_l", "arm_r", "head", "leg_l", "leg_r", "tail"]:
				var n: Node3D = m.limb(l)
				if n != null:
					got += 1
			print(id, " v", v, " model=", m.player != null, " parts=", m.parts.size(), " muzzle=", mz.snapped(Vector3.ONE * 0.01), " limbs=", limbs.size(), "/", got, " ", " ".join(acts))
			if id == "ub_rifleman" and (m.player == null or got != 5):
				bad += 1
			m.queue_free()
	print("ART_TEST ", "OK" if bad == 0 else "FAILED %d" % bad)
	quit(1 if bad else 0)
