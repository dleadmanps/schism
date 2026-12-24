extends Node3D
## A thrown grenade as one sees it: the arc, a hop, and a short while on the ground until it bursts. The burst itself comes from
## units/grenade.gd; this only follows the match clock. In fog it cannot be seen.

const Grenades := preload("res://scripts/art/grenades.gd")
const SCALE := 1.28 * 1.35         # a little larger than on the belt: it has to be followed from high up

var game: Node
var _t0 := 0.0
var _t := 0.0
var _a := Vector3.ZERO
var _b := Vector3.ZERO
var _fly := 1.0
var _fuse := 0.5
var _top := 2.0
var _body: Node3D
var _side := Vector3.RIGHT

func start(g: Node, f: String, from: Vector3, to: Vector2, fly: float, fuse: float, top: float) -> void:
	game = g
	_t0 = g.time
	_a = from
	_b = g.map.g2s(to) + Vector3(0, 0.12, 0)
	_fly = fly
	_fuse = fuse
	_top = top
	_side = (_b - _a).cross(Vector3.UP).normalized() if Vector2(_b.x - _a.x, _b.z - _a.z).length() > 0.1 else Vector3.RIGHT
	_body = Grenades.make(f == "unbound")
	_body.scale = Vector3.ONE * SCALE
	add_child(_body)
	_place()

func _process(dt: float) -> void:
	if not is_instance_valid(game):
		queue_free()
		return
	var now: float = game.time - _t0           # the clock goes in steps: run smoothly between them
	_t = clampf(_t + dt * float(game.speed) if not game.paused else _t, now - 0.05, now + 0.1)
	if _t >= _fly + _fuse:
		queue_free()
		return
	_place()

func _place() -> void:
	var k := minf(_t / _fly, 1.0)
	var p := _a.lerp(_b, k)
	p.y += _top * 4.0 * k * (1.0 - k)
	var roll := maxf(_t - _fly, 0.0) / maxf(_fuse, 0.01)
	if roll > 0.0:
		p.y += 0.35 * maxf(0.0, sin(minf(roll * 2.0, 1.0) * PI))
	global_position = p
	_body.transform.basis = Basis(_side, -(_t if roll <= 0.0 else _fly + _fuse * minf(roll * 0.6, 0.35)) * 13.0).scaled(Vector3.ONE * SCALE)
	var v: String = game.view_faction
	visible = v == "" or game.fac(v).sees_cell(game.map.cell_of(Vector2(p.x, p.z) / 4.0 - Vector2(0.5, 0.5)))
