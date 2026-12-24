extends RefCounted
## Land conversion by one worker (Settler, Developer). Owned by unit.gd, which calls tick() while the unit is in its
## "convert" state and clear() whenever another order comes in. Which cells turn is decided in core/territory.gd.

var unit: Node
var goal := Vector2i(-1, -1)      # the ordered cell
var cell := Vector2i(-1, -1)      # the cell being turned now
var state := ""                   # "", walk, work, contested, blocked
var working := false              # drives the work animation
var spent := 0.0                  # work done on `cell`, 0..1
var done := 0                     # cells turned under this order
var total := 0
var stalled := 0.0                # seconds since anything last moved forward (read by the AI)
var auto := false                 # goes on to the next area by himself (a player's worker, from a convert order to the next other order)
var _shun := {}                   # goal of an area left out for now -> match time until which
var _chosen := false              # he picked this area himself
var _idle_t := 0.0                # until he looks again
var _held_t := 0.0                # how long an area has kept him waiting
var _stand := Vector2.ZERO
var _tries := 0
var _check_t := 0.0

func _init(u: Node) -> void:
	unit = u

## Called by Territory.order_convert once the order is known to be valid. `stand` is a walkable cell near the goal.
func begin(c: Vector2i, stand: Vector2, cells: int) -> void:
	unit._clear()
	auto = unit.game.fac(unit.faction).ai == null
	_held_t = 0.0
	_chosen = false
	goal = c
	total = cells
	done = 0
	stalled = 0.0
	state = "walk"
	_tries = 0
	_stand = stand
	unit.set_path(stand)
	unit._go("convert")

func clear() -> void:
	auto = false
	goal = Vector2i(-1, -1)
	cell = Vector2i(-1, -1)
	state = ""
	working = false
	spent = 0.0

func active() -> bool:
	return state != "" and is_instance_valid(unit) and unit.alive

func tick(dt: float) -> void:
	if state == "":
		_finish()
		return
	if state == "walk":
		unit.step(dt)
		if unit.gpos.distance_to(_stand) < 1.0:
			unit.path.clear()
			state = "work"
			_check_t = 0.0
		elif unit.path.is_empty():
			_tries += 1
			if _tries > 3:
				_leave_out()
				_finish()
			else:
				unit.set_path(_stand)
		return
	stalled += dt
	_check_t -= dt
	if _check_t <= 0.0:
		_check_t = 0.25
		_look()
		if state == "":
			return
	if state != "work":
		return
	working = true
	var to: Vector2 = Vector2(cell) - unit.gpos
	if to.length() > 0.3:
		unit.facing = to.normalized()
	spent += dt / float(_land().rules["cell_time"]) * _land().crew_speed(self)
	if spent >= 1.0:
		_land().turn(cell, unit.faction)
		done += 1
		stalled = 0.0
		cell = Vector2i(-1, -1)
		spent = 0.0
		_check_t = 0.0

func _land() -> RefCounted:
	return unit.game.territory

## Keeps the present cell while it can still be turned, else takes the next one.
func _look() -> void:
	var land := _land()
	if cell.x >= 0 and land.blocked_reason(unit.faction, cell) == "":
		if land.contested(unit.faction, cell):
			state = "contested"
			working = false
		else:
			state = "work"
		return
	spent = 0.0
	var next: Dictionary = land.next_cell(self)
	cell = next["cell"]
	state = next["state"]
	if state == "done":
		_finish()
	elif state != "work":
		working = false
		_check_t = 1.0
		if auto:
			# somebody holds what is left of it: elsewhere there is work
			_held_t += 1.0
			if _held_t > 3.0 and (state == "blocked" or _chosen):
				_leave_out()
				_finish()
	else:
		_held_t = 0.0

func _finish() -> void:
	var on := auto
	clear()
	unit.path.clear()
	unit.anchor = unit.gpos
	unit._go("idle")
	auto = on
	_idle_t = 0.0

func _leave_out() -> void:
	_shun[goal] = unit.game.time + float(_land().rules["auto"]["leave_out"])

## Called by Territory while he has no area: takes the closest one, or looks again after a while.
func seek(dt: float) -> void:
	_idle_t -= dt
	if _idle_t > 0.0 or unit.state_name != "idle":
		return
	_idle_t = float(_land().rules["auto"]["retry"])
	var now: float = unit.game.time
	for g in _shun.keys():
		if _shun[g] < now:
			_shun.erase(g)
	var c: Vector2i = _land().closest_work(self, _shun.keys())
	if c.x < 0:
		return
	if _land().order_convert(unit, c) == "":
		_chosen = true
	else:
		_shun[c] = now + float(_land().rules["auto"]["leave_out"])
