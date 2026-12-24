extends Node
## Art autoload: every unit model, rigged and animated (see docs/UNITS.md).
##   var m := Art.unit("ub_rifleman", variant)   # Node3D, model forward = +Z, origin on the ground
##   m.play("move"); m.muzzle(); m.limb("arm_l")

const UnitModel := preload("res://scripts/art/unit_model.gd")
const DIR := "res://assets/units/"

## file stem, number of variants (0 = single file), action aliases
const UNITS := {
	"ub_rifleman": {"variants": 14},
	"ub_shaman": {"alias": {"ability": "plant"}},
	"ub_hexer": {"alias": {"ability": "curse"}},
	"ub_mortar": {"alias": {}},
	"ub_worker": {"variants": 3, "alias": {"dig": "ability", "plant": "ability"}},
	"ub_technical": {"alias": {}},
	"ub_patrol_boat": {"alias": {}},
	"ub_warplane": {"alias": {"ability": "fire"}},
	"cc_android": {"alias": {}},
	"cc_kamikaze": {"alias": {"ability": "dive", "fire": "dive"}},
	"cc_recon_drone": {"alias": {"fire": "idle"}},
	"cc_strike_drone": {"alias": {}},
	"cc_sentinel": {"alias": {}},
	"cc_commander": {"alias": {}},
	"cc_worker": {"alias": {}},
}

var _scenes := {}


func ids() -> Array:
	return UNITS.keys()


func variant_count(unit_id: String) -> int:
	return maxi(1, int(UNITS.get(unit_id, {}).get("variants", 0)))


func has_unit(unit_id: String) -> bool:
	return _scene_for(unit_id, 0) != null


func unit(unit_id: String, variant := 0) -> Node3D:
	var m: Node3D = UnitModel.new()
	m.name = unit_id
	m.setup(unit_id, _scene_for(unit_id, variant), UNITS.get(unit_id, {}).get("alias", {}))
	return m


func _scene_for(unit_id: String, variant: int) -> PackedScene:
	var n := int(UNITS.get(unit_id, {}).get("variants", 0))
	var stem := unit_id if n <= 0 else "%s_v%d" % [unit_id, posmod(variant, n)]
	if _scenes.has(stem):
		return _scenes[stem]
	var path := DIR + stem + ".glb"
	var ps: PackedScene = null
	if ResourceLoader.exists(path):
		ps = load(path) as PackedScene
	elif n > 0 and ResourceLoader.exists(DIR + unit_id + "_v0.glb"):
		ps = load(DIR + unit_id + "_v0.glb") as PackedScene
	_scenes[stem] = ps
	return ps
