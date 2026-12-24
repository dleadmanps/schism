extends RefCounted
## Lookdev only: drops the buildings near the default view and plays an Fx demo for screenshots.
func dress(stage: Node3D, world: Node, fx: Node, demo: String, c: Vector3) -> void:
	var S = world.structures
	var spots := {
		"ub_post": [c + Vector3(-22, 0, 2), 0.0], "ub_crystal": [c + Vector3(-14, 0, 10), 0.0],
		"ub_tunnel_entrance": [c + Vector3(-8, 0, 16), 0.5], "cc_post": [c + Vector3(26, 0, -10), 0.0],
		"cc_seismic_sensor": [c + Vector3(16, 0, -14), 0.0], "supplies": [c + Vector3(-18, 0, 12), 0.4],
		"hedgehog": [c + Vector3(12, 0, 4), 0.3], "ub_hq": [c + Vector3(-34, 0, 22), 0.0], "cc_hq": [c + Vector3(40, 0, -26), 0.0],
	}
	var hq: Dictionary = world.map.get("hq", {})
	if hq.has("unbound"): spots["ub_hq"] = [world.cell_pos(Vector2(hq.unbound[0], hq.unbound[1])), 0.0]
	if hq.has("concord"): spots["cc_hq"] = [world.cell_pos(Vector2(hq.concord[0], hq.concord[1])), 0.0]
	for id in spots:
		S.place(id, spots[id][0], spots[id][1])
		if world.veg != null:
			world.veg.clear_area(spots[id][0], 7.0 if id.ends_with("hq") else 2.5, false)
	for b in world.map.get("barricades", []):
		S.place("ub_barricade", world.cell_pos(Vector2(b[0], b[1])), 0.0)
	play_demo(stage, fx, demo, c)

func play_demo(stage: Node3D, fx: Node, demo: String, c: Vector3) -> void:
	if demo == "" or fx == null:
		return
	var tree := stage.get_tree()
	await tree.create_timer(0.3).timeout
	match demo:
		"battle":
			fx.explosion(c + Vector3(6, 0, 4), 1.4)
			fx.smoke(c + Vector3(-12, 0, 8), 4.0)
			await tree.create_timer(0.45).timeout
			fx.explosion(c + Vector3(-9, 0, -3), 1.0)
			fx.napalm(c + Vector3(14, 0, -14), c + Vector3(26, 0, -8))
			await tree.create_timer(0.35).timeout
			fx.explosion(c + Vector3(16, 0, 10), 0.8)
			for i in 6:
				var a := c + Vector3(-20, 1.4, 6 + i)
				fx.tracer(a, c + Vector3(10, 1.0, -4 + i * 2), "rifle" if i % 3 else "rocket")
				fx.muzzle(a, Vector3(1, 0, -0.2), "mg")
			fx.laser(c + Vector3(30, 2, 0), c + Vector3(2, 0.6, 3), 1.0)
			fx.gore_death(c + Vector3(1, 0, 3), Vector3(-1, 0, 0), null)
			fx.blood_hit(c + Vector3(3, 1.2, 6), Vector3(-1, 0, 0.3))
		"sorcery":
			fx.hex(c + Vector3(4, 0, 2))
			fx.elixir(c + Vector3(-4, 0, 4))
			fx.crystal_heal(c + Vector3(-14, 1.5, 10), c + Vector3(-6, 1, 0))
			fx.crystal_shatter(c + Vector3(8, 0, -6))
			fx.seismic_ping(c + Vector3(16, 0, -14), c)
			fx.tunnel_emerge(c + Vector3(-2, 0, 8))
			fx.cave_in(c + Vector3(10, 0, 8))
		"orbital":
			fx.orbital_strike(c + Vector3(4, 0, 2))
			fx.kamikaze_blast(c + Vector3(-10, 6, -2), true)
			fx.drone_crash(c + Vector3(-12, 0, 8))
		"links": _links(c)
		"squad":
			var art: Node = Engine.get_main_loop().root.get_node("Art")
			var w: Node = Engine.get_main_loop().root.get_node("World")
			for i in 10:
				var m: Node3D = art.unit("ub_rifleman" if i < 6 else "cc_android", i)
				stage.add_child(m)
				var p := c + Vector3((i % 4) * 2.0 - 3.0 + (i / 4) * 0.7, 0, (i / 4) * 2.2 - 2.0)
				p.y = w.ground_at(p); m.position = p; m.rotation.y = i * 1.3
				if m.has_method("play"): m.play("idle")
		"gore":        # real unit models: three shot, three blown up
			var gart: Node = Engine.get_main_loop().root.get_node("Art")
			var gw: Node = Engine.get_main_loop().root.get_node("World")
			for i in 6:
				var gm: Node3D = gart.unit("ub_rifleman" if i % 2 == 0 else "cc_android", i)
				stage.add_child(gm)
				var gp := c + Vector3((i % 3) * 3.4 - 3.4, 0, (i / 3) * 4.0 - 2.0)
				gp.y = gw.ground_at(gp); gm.position = gp; gm.rotation.y = i * 1.3
				if gm.has_method("play"): gm.play("idle")
			await tree.create_timer(0.5).timeout
			var gi := 0
			for gm in stage.get_children().slice(-6):
				fx.gore_death(gm.global_position, Vector3(1, 0, 0.3), gm, 1.0 if gi < 3 else 3.0)
				gi += 1
		"holds":       # the small stronghold: nobody's, Unbound, Concord, shot down; a man beside each
			var hw: Node = Engine.get_main_loop().root.get_node("World")
			for i in 4:
				var h: Node3D = hw.building("stronghold")
				stage.add_child(h)
				h.position = c + Vector3(1, 0, -1) * (i - 1.5) * 11.0
				h.position.y = hw.ground_at(h.position)
				h.set_owner_look(["", "unbound", "concord", ""][i])
				if i == 3: h.set_state("broken")
				var hm: Node3D = Engine.get_main_loop().root.get_node("Art").unit("cc_android" if i == 2 else "ub_rifleman", i)
				stage.add_child(hm)
				hm.position = h.position + Vector3(6.5, 0, 6.5)
				hm.position.y = hw.ground_at(hm.position)
				hm.play("idle")
		"boom": fx.explosion(c, 1.0)
		"boom2": fx.explosion(c, 2.0)
		"plane":
			fx.plane_crash(c)

## A bent foxhole line with a T, a barricade wall with a corner and a diagonal for each side, one torn end, one barricade on a rim.
func _links(at: Vector3) -> void:
	var w: Node = Engine.get_main_loop().root.get_node("World")
	var o := Vector2i(int(at.x / 4.0), int(at.z / 4.0))
	for c in [Vector2i(-4, 1), Vector2i(-3, 1), Vector2i(-2, 1), Vector2i(-1, 2), Vector2i(0, 3), Vector2i(-3, 2), Vector2i(-3, 3), Vector2i(3, 4)]: w.link_foxhole(o + c)
	for side in ["ub_barricade", "cc_barricade"]:
		var base := o + (Vector2i(-3, -2) if side == "ub_barricade" else Vector2i(3, -1))
		var cells := {}
		for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(2, -1), Vector2i(3, -2), Vector2i(1, 1)]: cells[base + c] = true
		if side == "ub_barricade": cells[o + Vector2i(3, 3)] = true
		var gone := base + Vector2i(-1, 0)
		for c in cells:
			var n: Node3D = w.building(side)
			w.root.add_child(n)
			n.position = w.cell_pos(Vector2(c))
			n.set_links(w.link_mask(c, func(q): return cells.has(q)), w.link_mask(c, func(q): return q == gone), w.link_mask(c, func(q): return w._dug.has(q)))
