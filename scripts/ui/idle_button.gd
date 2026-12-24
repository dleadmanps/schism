extends "res://scripts/ui/icon_bar.gd"
## Bottom left, right of the build icons: how many own squads neither move, fight nor work. A click goes to the next one.
## Nothing is shown when everybody is busy.

const SIDE := 36.0
const WAIT := 1.5              # seconds (match time) without anything to do before a squad counts

var idle: Array = []           # the squads counted now
var _last: Variant = null      # the squad the last click went to
var _since := {}               # squad -> match time since when it has had nothing to do
var _t := 0.0

func setup(g: Node, p: Node) -> void:
	game = g
	portraits = p
	items = [{"kind": "unit", "id": "idle", "tex": ""}]

func _rect(_i: int) -> Rect2:
	return Rect2(0, 0, SIDE - PAD, SIDE - PAD)

func tip(_it: Dictionary) -> String:
	return "Go to the next squad with nothing to do   [,]"

func activate(_it: Dictionary) -> void:
	game.controller.command("next_idle")

## Men who only look for a better place within their circle do not count as busy.
static func busy(sq: RefCounted, now: float) -> bool:
	if sq.joining != null or sq.focus != null:
		return true
	return sq.alive().any(func(u: Node) -> bool:
		return u.state_name != "idle" or u.plant_t > 0.0 or u.dig_job != null or not u.climbing.is_empty() or now - u.shot_t < 3.0 or (u.ok(u._auto_target) and u.can_target(u._auto_target)))

func count() -> void:
	idle = []
	var all: Array = game.fac(game.player_faction).squads
	for sq in all:
		if sq.size() == 0 or busy(sq, game.time):
			_since.erase(sq)
		elif not _since.has(sq):
			_since[sq] = game.time
		elif game.time - float(_since[sq]) >= WAIT:
			idle.append(sq)
	for sq in _since.keys():
		if not all.has(sq):
			_since.erase(sq)
	shown = items if not idle.is_empty() else []

## The squad after the last one visited, in the order they came into being; null when there is none.
func next() -> Variant:
	count()
	var all: Array = game.fac(game.player_faction).squads
	var from: int = all.find(_last)
	for k in range(1, all.size() + 1):
		var sq: RefCounted = all[(from + k) % all.size()]
		if idle.has(sq):
			_last = sq
			return sq
	return null

func _process(dt: float) -> void:
	if game == null or not game.started:
		return
	_t -= dt
	if _t <= 0.0:
		_t = 0.2
		count()
		items[0]["tex"] = str(idle[0].uid) if not idle.is_empty() else ""
		queue_redraw()

func _draw() -> void:
	if shown.is_empty():
		return
	var r := _rect(0)
	_icon(r, items[0], Color(0.2, 0.27, 0.36, 0.94), true)
	draw_rect(r, Color(1, 1, 1) if _hover == 0 else Color(1, 0.9, 0.3, 0.8), false, 1.0)
	var font := get_theme_default_font()
	var t := str(idle.size())
	var at := Vector2(r.end.x - font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x - 3.0, r.end.y - 4.0)
	draw_string_outline(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 5, Color.BLACK)
	draw_string(font, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.9, 0.3))
