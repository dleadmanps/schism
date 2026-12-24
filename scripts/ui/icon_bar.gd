extends Control
## Rows of square icon buttons without text: common parts of the build grid (build_grid.gd) and the unit action row
## (action_bar.gd). Name, cost, key and reasons are in the tooltip.

const PAD := 2.0

var game: Node
var portraits: Node
var items: Array = []          # every button this bar can show
var shown: Array = []          # the ones visible right now, in order
var _hover := -1
var _press := -1

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func() -> void: _hover = -1)

func _rect(_i: int) -> Rect2:
	return Rect2()

func tip(_it: Dictionary) -> String:
	return ""

func activate(_it: Dictionary) -> void:
	pass

func _at(p: Vector2) -> int:
	for i in shown.size():
		if _rect(i).has_point(p):
			return i
	return -1

func _has_point(p: Vector2) -> bool:
	return _at(p) >= 0

func _get_tooltip(p: Vector2) -> String:
	var i := _at(p)
	return tip(shown[i]) if i >= 0 else ""

func _gui_input(ev: InputEvent) -> void:
	if ev is InputEventMouseMotion:
		_hover = _at(ev.position)
	elif ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
		if ev.pressed:
			_press = _at(ev.position)
		else:
			var i := _at(ev.position)
			if i >= 0 and i == _press:
				activate(shown[i])
			_press = -1
		accept_event()

## Icon of one button: background, portrait or silhouette, drawn symbol.
func _icon(r: Rect2, it: Dictionary, base: Color, ok: bool) -> void:
	draw_rect(r, base if ok else base.darkened(0.45))
	var t: Variant = portraits.get_tex(str(it["tex"])) if (portraits != null and it["tex"] != "") else null
	var mod := Color(1, 1, 1, 1) if ok else Color(0.38, 0.38, 0.38, 0.75)
	if t != null:
		draw_texture_rect(t, r.grow(-1.0), false, mod)
	elif not it.has("glyph"):
		_silhouette(r, str(it["kind"]), Color(str(Data.factions[game.player_faction]["color"])) * mod)
	if it.has("glyph"):
		_glyph(r, str(it["glyph"]), t != null, mod)

func _fill_up(r: Rect2, part: float) -> void:
	var h: float = r.size.y * part
	draw_rect(Rect2(r.position.x, r.end.y - h, r.size.x, h), Color(0.4, 1.0, 0.5, 0.28))
	draw_rect(Rect2(r.position.x, r.end.y - 3.0, r.size.x * part, 3.0), Color(0.4, 1.0, 0.5))

func _cool(r: Rect2, part: float) -> void:
	draw_rect(Rect2(r.position, Vector2(r.size.x, r.size.y * part)), Color(0, 0, 0, 0.6))

func _padlock(c: Vector2) -> void:
	var col := Color(0.92, 0.9, 0.82)
	draw_arc(c + Vector2(0, -2.5), 4.0, PI, TAU, 12, col, 2.0)
	draw_rect(Rect2(c.x - 6.0, c.y - 2.0, 12.0, 9.0), col)
	draw_circle(c + Vector2(0, 2.0), 1.6, Color(0.1, 0.1, 0.1))

func _silhouette(r: Rect2, kind: String, col: Color) -> void:
	var c := r.get_center()
	var s := r.size.x
	if kind == "unit":
		draw_circle(c + Vector2(0, -s * 0.2), s * 0.12, col)
		draw_rect(Rect2(c.x - s * 0.13, c.y - s * 0.06, s * 0.26, s * 0.36), col)
	else:
		draw_rect(Rect2(c.x - s * 0.28, c.y - s * 0.05, s * 0.56, s * 0.32), col)
		draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.34, -s * 0.05), c + Vector2(0, -s * 0.3), c + Vector2(s * 0.34, -s * 0.05)]), col.darkened(0.25))

## Small drawn symbols for abilities that have no model of their own (or share one).
func _glyph(r: Rect2, g: String, corner: bool, mod: Color) -> void:
	var s := r.size.x * (0.4 if corner else 0.8)
	var c := (r.end - Vector2(s * 0.6, s * 0.6)) if corner else r.get_center()
	match g:
		"orbital":
			draw_line(c + Vector2(s * 0.12, -s * 0.5), c + Vector2(0, s * 0.2), Color(0.5, 0.95, 1.0) * mod, maxf(2.0, s * 0.12))
			draw_arc(c + Vector2(0, s * 0.22), s * 0.3, 0, TAU, 20, Color(0.5, 0.95, 1.0) * mod, 1.5)
			draw_arc(c + Vector2(0, s * 0.22), s * 0.14, 0, TAU, 14, Color(1, 1, 1) * mod, 1.5)
		"flame":
			draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.3, s * 0.4), c + Vector2(-s * 0.1, -s * 0.1), c + Vector2(0, s * 0.1), c + Vector2(s * 0.12, -s * 0.45), c + Vector2(s * 0.32, s * 0.4)]), Color(1.0, 0.5, 0.1) * mod)
		"curse":
			draw_circle(c, s * 0.3, Color(0.7, 0.3, 0.95) * mod)
			draw_circle(c + Vector2(-s * 0.1, -s * 0.04), s * 0.07, Color(0.08, 0.02, 0.1))
			draw_circle(c + Vector2(s * 0.1, -s * 0.04), s * 0.07, Color(0.08, 0.02, 0.1))
		"grenade":
			var body := Color(0.5, 0.58, 0.36) * mod if game.player_faction == "unbound" else Color(0.45, 0.85, 0.95) * mod
			draw_circle(c + Vector2(0, s * 0.1), s * 0.27, body)
			draw_rect(Rect2(c.x - s * 0.08, c.y - s * 0.32, s * 0.16, s * 0.18), Color(0.85, 0.85, 0.8) * mod)
			draw_line(c + Vector2(s * 0.08, -s * 0.3), c + Vector2(s * 0.32, -s * 0.04), Color(0.85, 0.85, 0.8) * mod, maxf(1.5, s * 0.07))
			draw_line(c + Vector2(-s * 0.26, s * 0.1), c + Vector2(s * 0.26, s * 0.1), Color(0.12, 0.13, 0.1), maxf(1.0, s * 0.05))
		"elixir":
			draw_circle(c + Vector2(0, s * 0.12), s * 0.26, Color(0.35, 0.95, 0.45) * mod)
			draw_rect(Rect2(c.x - s * 0.08, c.y - s * 0.4, s * 0.16, s * 0.32), Color(0.35, 0.95, 0.45) * mod)
		"plus":
			draw_rect(Rect2(c.x - s * 0.08, c.y - s * 0.3, s * 0.16, s * 0.6), Color(0.4, 1.0, 0.45) * mod)
			draw_rect(Rect2(c.x - s * 0.3, c.y - s * 0.08, s * 0.6, s * 0.16), Color(0.4, 1.0, 0.45) * mod)
		"attack_move":
			var red := Color(1.0, 0.36, 0.26) * mod
			draw_arc(c, s * 0.27, 0, TAU, 28, red, maxf(1.5, s * 0.06))
			for i in 4:
				var d := Vector2.RIGHT.rotated(i * PI * 0.5)
				draw_line(c + d * s * 0.16, c + d * s * 0.42, red, maxf(1.5, s * 0.06))
		"stop":
			var oct := PackedVector2Array()
			for i in 8:
				oct.append(c + Vector2.RIGHT.rotated(PI / 8.0 + i * PI / 4.0) * s * 0.4)
			draw_colored_polygon(oct, Color(0.85, 0.2, 0.17) * mod)
			draw_rect(Rect2(c - Vector2(s, s) * 0.14, Vector2(s, s) * 0.28), Color(1, 1, 1) * mod)
		"fuel":
			var y := Color(1.0, 0.78, 0.2) * mod
			draw_rect(Rect2(c.x - s * 0.24, c.y - s * 0.22, s * 0.48, s * 0.58), y)
			draw_rect(Rect2(c.x - s * 0.2, c.y - s * 0.38, s * 0.2, s * 0.16), y)
			draw_line(c + Vector2(-s * 0.15, -s * 0.1), c + Vector2(s * 0.15, s * 0.26), Color(0.15, 0.12, 0.05), maxf(1.5, s * 0.06))
			draw_line(c + Vector2(s * 0.15, -s * 0.1), c + Vector2(-s * 0.15, s * 0.26), Color(0.15, 0.12, 0.05), maxf(1.5, s * 0.06))
		"pick":
			var hb := Vector2(s * 0.3, s * 0.36)
			draw_line(c + hb, c - hb * 0.75, Color(0.85, 0.62, 0.35) * mod, maxf(2.0, s * 0.12))
			draw_arc(c + Vector2(s * 0.12, s * 0.18), s * 0.6, PI * 1.03, PI * 1.58, 14, Color(0.95, 0.95, 0.98) * mod, maxf(2.0, s * 0.13))
		"in", "out":
			var up := -1.0 if g == "out" else 1.0
			var gr := Color(0.45, 1.0, 0.5) * mod
			draw_line(c - Vector2(0, s * 0.4 * up), c + Vector2(0, s * 0.1 * up), gr, maxf(2.5, s * 0.2))
			draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.34, s * 0.02 * up), c + Vector2(s * 0.34, s * 0.02 * up), c + Vector2(0, s * 0.44 * up)]), gr)
		"leaf":
			var lf := Color(0.45, 0.9, 0.3) * mod
			var pts := PackedVector2Array()
			for i in 13:
				var a := PI * i / 12.0
				pts.append(c + Vector2(-cos(a) * 0.42, -sin(a) * 0.26).rotated(-0.8) * s)
			for i in range(1, 12):
				var a2 := PI * i / 12.0
				pts.append(c + Vector2(cos(a2) * 0.42, sin(a2) * 0.26).rotated(-0.8) * s)
			draw_colored_polygon(pts, lf)
			draw_line(c + Vector2(-0.42, 0).rotated(-0.8) * s, c + Vector2(0.3, 0).rotated(-0.8) * s, Color(0.12, 0.3, 0.1), maxf(1.0, s * 0.05))
		"crater":
			draw_circle(c, s * 0.36, Color(0.45, 0.5, 0.58) * mod)
			draw_circle(c, s * 0.24, Color(0.13, 0.15, 0.2))
			draw_arc(c, s * 0.36, 0, TAU, 24, Color(0.35, 0.8, 1.0) * mod, maxf(1.5, s * 0.06))
		"join":
			var jc := Color(0.4, 1.0, 0.45) * mod
			for k in [-1.0, 1.0]:
				draw_colored_polygon(PackedVector2Array([c + Vector2(k * s * 0.42, -s * 0.26), c + Vector2(k * s * 0.42, s * 0.26), c + Vector2(k * s * 0.06, 0)]), jc)
		"flag":
			draw_line(c + Vector2(-s * 0.2, -s * 0.4), c + Vector2(-s * 0.2, s * 0.42), Color(0.9, 0.9, 0.85) * mod, maxf(1.5, s * 0.07))
			draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 0.18, -s * 0.4), c + Vector2(s * 0.34, -s * 0.2), c + Vector2(-s * 0.18, 0)]), Color(0.4, 1.0, 0.45) * mod)
		"seal":
			var rd := Color(1.0, 0.32, 0.22) * mod
			draw_line(c + Vector2(-0.36, -0.36) * s, c + Vector2(0.36, 0.36) * s, rd, maxf(2.5, s * 0.2))
			draw_line(c + Vector2(0.36, -0.36) * s, c + Vector2(-0.36, 0.36) * s, rd, maxf(2.5, s * 0.2))
		"hold":
			draw_hold(self, c, s, mod)
		"dive":
			draw_dive(self, c, s, mod)

## Hold fire: a sight that is crossed out.
static func draw_hold(on: CanvasItem, c: Vector2, s: float, mod: Color = Color.WHITE) -> void:
	var w := maxf(1.2, s * 0.07)
	var pale := Color(0.85, 0.88, 0.92) * mod
	on.draw_arc(c, s * 0.26, 0, TAU, 24, pale, w, true)
	for i in 4:
		var d := Vector2.RIGHT.rotated(i * PI * 0.5)
		on.draw_line(c + d * s * 0.16, c + d * s * 0.4, pale, w)
	var a := Vector2(-0.36, 0.36) * s
	on.draw_line(c + a, c - a, Color(0.1, 0.05, 0.05) * mod, w * 3.4)
	on.draw_line(c + a, c - a, Color(1.0, 0.3, 0.22) * mod, w * 2.0)

## In cover: a man's head behind a wall.
static func draw_cover(on: CanvasItem, c: Vector2, s: float, mod: Color = Color.WHITE) -> void:
	on.draw_circle(c + Vector2(0, -0.14) * s, s * 0.2, Color(0.85, 0.88, 0.92) * mod)
	on.draw_rect(Rect2(c + Vector2(-0.44, 0.06) * s, Vector2(0.88, 0.34) * s), Color(0.45, 1.0, 0.55) * mod)

## Mans a gun: a barrel on its tripod.
static func draw_gun(on: CanvasItem, c: Vector2, s: float, mod: Color = Color.WHITE) -> void:
	var col := Color(1.0, 0.85, 0.3) * mod
	var w := maxf(1.2, s * 0.09)
	on.draw_line(c + Vector2(-0.3, -0.1) * s, c + Vector2(0.46, -0.24) * s, col, w)
	on.draw_line(c + Vector2(-0.34, -0.09) * s, c + Vector2(0.1, -0.17) * s, col, w * 2.4)
	for x in [-0.3, 0.0, 0.3]:
		on.draw_line(c + Vector2(-0.05, -0.1) * s, c + Vector2(x - 0.05, 0.4) * s, col, w)

## Swarms that dive by themselves: an arrow falling onto a line.
static func draw_dive(on: CanvasItem, c: Vector2, s: float, mod: Color = Color.WHITE) -> void:
	var col := Color(1.0, 0.62, 0.2) * mod
	on.draw_line(c + Vector2(-0.32, -0.38) * s, c + Vector2(0.06, 0.1) * s, col, maxf(1.5, s * 0.13))
	on.draw_colored_polygon(PackedVector2Array([c + Vector2(0.22, 0.3) * s, c + Vector2(0.2, -0.1) * s, c + Vector2(-0.14, 0.17) * s]), col)
	on.draw_line(c + Vector2(-0.36, 0.4) * s, c + Vector2(0.38, 0.4) * s, Color(0.85, 0.88, 0.92) * mod, maxf(1.2, s * 0.07))
