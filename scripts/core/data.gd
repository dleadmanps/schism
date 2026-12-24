extends Node
## Autoload "Data": all tunables come from data/*.json.

var units := {}
var buildings := {}
var terrain := {}
var factions := {}
var rules := {}
var abilities := {}
var brain := {}
var difficulty := {}

func _ready() -> void:
	units = _load("units")
	buildings = _load("buildings")
	terrain = _load("terrain")
	factions = _load("factions")
	rules = _load("rules")
	abilities = _load("abilities")
	brain = _load("brain")
	difficulty = _load("difficulty")

func _load(n: String) -> Dictionary:
	var f := FileAccess.open("res://data/%s.json" % n, FileAccess.READ)
	if f == null:
		push_error("missing data file " + n)
		return {}
	var d = JSON.parse_string(f.get_as_text())
	if typeof(d) != TYPE_DICTIONARY:
		push_error("bad json in " + n)
		return {}
	return d

func def(id: String) -> Dictionary:
	if units.has(id):
		return units[id]
	return buildings.get(id, {})

func other(faction: String) -> String:
	return "concord" if faction == "unbound" else "unbound"
