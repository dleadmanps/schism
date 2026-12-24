extends "res://scripts/units/entity.gd"
## Unbound napalm run: a manned plane crossing the map. Unguided: the bombs scatter along a line.
## It is an ordinary air target while it is overhead; shot down before the release point, no bombs fall.

var waypoints: Array = []
var speed := 10.0
var released := false
var run_a := Vector2.ZERO
var run_b := Vector2.ZERO
var underground := false
var curse_t := 0.0
var curse_dps := 0.0

func setup(g: Node, uid: String, f: String, at: Vector2) -> void:
	super.setup(g, uid, f, at)
	is_air = true
	speed = float(d.get("speed", 10))
	if game.visuals:
		var m: Variant = FxP.art("unit", [uid, 0]) if FxP.art("has_unit", [uid]) != false else null
		if m is Node3D:
			model = m
			add_child(model)
		else:
			var c := fcolor()
			box(Vector3(1.4, 1.2, 9.0), Vector3.ZERO, c)
			box(Vector3(11.0, 0.25, 2.0), Vector3(0, 0.1, 0.5), c.darkened(0.3))
			box(Vector3(3.5, 0.2, 1.2), Vector3(0, 0.2, -4.0), c.darkened(0.3))
		play_anim("move")
	bar_h = 2.5

func fly(a: Vector2, b: Vector2) -> void:
	run_a = a
	run_b = b
	var dir := (b - a).normalized()
	waypoints = [a, b, b + dir * 30.0]
	facing = dir

func tick(dt: float) -> void:
	if curse_t > 0.0:
		curse_t -= dt
		hp -= curse_dps * dt
		if hp <= 0.0:
			die("curse")
			return
	if waypoints.is_empty():
		alive = false
		game.remove_silent(self)
		return
	var to: Vector2 = waypoints[0]
	var dv := to - gpos
	var st := speed * dt
	if dv.length() <= st:
		gpos = to
		waypoints.pop_front()
		if not released:
			released = true
			game.release_napalm(self, run_a, run_b)
			play_anim("ability")
	else:
		gpos += dv.normalized() * st
		facing = dv.normalized()
	gpos = Vector2(clampf(gpos.x, -20, 84), clampf(gpos.y, -20, 84))
	cell = map.cell_of(gpos)
	position = map.gxz(gpos) + Vector3(0.0, map.height(Vector2(cell)) + altitude, 0.0)
	face_model()
