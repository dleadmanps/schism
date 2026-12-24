extends Node3D
## Headless self-check: builds the skirmish map with World, places every building, fires every Fx call.
## Run: tools/godot.sh scenes/world/check.tscn   (prints CHECK OK at the end; any error line is a failure)
func _ready() -> void:
	var world: Node = get_node_or_null("/root/World")
	if world == null:
		world = load("res://scripts/world/world.gd").new(); world.name = "World"; get_tree().root.add_child.call_deferred(world)
	var fx: Node = get_node_or_null("/root/Fx")
	if fx == null:
		fx = load("res://scripts/fx/fx.gd").new(); fx.name = "Fx"; get_tree().root.add_child.call_deferred(fx)
	await get_tree().process_frame
	var md: Dictionary = world.test_map()
	var gm: Node3D = load("res://scripts/map/game_map.gd").new()
	gm.generate(20261222)
	md = gm.describe()
	world.build(md, self)
	var cam := Camera3D.new(); add_child(cam); cam.current = true
	world.setup_camera(cam, Vector3(120, 0, 130), 38.0)
	fx.set_layer(self)
	var p := Vector3(120, world.ground_at(Vector3(120, 0, 130)), 130)
	for id in ["ub_hq", "ub_post", "cc_hq", "cc_post", "ub_tunnel_entrance", "cc_seismic_sensor", "ub_crystal", "ub_barricade", "cc_barricade"]:
		var b: Node3D = world.building(id)
		add_child(b)
		for s in ["build", "idle", "inactive", "open", "ping", "heal", "destroyed"]:
			b.set_state(s)
	print("height ", world.height_at(p), " outside ", world.height_at(Vector3(-50, 0, -50)))
	world.carve(p + Vector3(5, 0, 5), 1.3, 0.9)
	var d := Vector3(1, 0, 0)
	fx.muzzle(p, d, "rifle"); fx.muzzle(p, d, "mg"); fx.muzzle(p, d, "mortar"); fx.muzzle(p, d, "laser")
	fx.tracer(p, p + d * 20); fx.laser(p + Vector3.UP, p + d * 20, 1.0)
	fx.impact(p, "dirt"); fx.impact(p, "metal")
	fx.explosion(p, 0.5); fx.explosion(p + d * 8, 3.0); fx.smoke(p, 2.0)
	fx.blood_hit(p + Vector3.UP, d); fx.gore_death(p, d, null)
	var dummy := Node3D.new(); add_child(dummy); fx.gore_death(p, d, dummy)
	var d2 := Node3D.new(); add_child(d2); fx.gore_death(p, d, d2, 3.0)
	fx.drone_crash(p); fx.plane_crash(p + d * 15); fx.hex(p); fx.orbital_strike(p - d * 10)
	fx.napalm(p, p + Vector3(20, 0, 10)); fx.elixir(p); fx.dig(p); fx.tunnel_emerge(p); fx.cave_in(p - d * 6)
	fx.seismic_ping(p, p + d * 10); fx.crystal_heal(p, p + d * 5); fx.crystal_shatter(p)
	fx.kamikaze_blast(p + Vector3.UP * 4, true); fx.kamikaze_blast(p, false)
	for f in ["concord", "unbound", "concord"]:
		var cells: Array = []
		for y in range(26, 40): for x in range(20, 44): cells.append(Vector2i(x, y))
		var ch: Dictionary = gm.convert_cells(cells, f)
		world.set_biome(cells, f, ch.added, ch.removed, ch.get("craters", []))
		print("converted to ", f, ": +", ch.added.size(), " -", ch.removed.size())
		for i in 40: await get_tree().process_frame
	gm.free()
	for i in 200:
		await get_tree().process_frame
	print("CHECK OK")
	get_tree().quit()
