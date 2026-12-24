extends RefCounted
## Guarded access to the art agent's autoloads (Art, Fx). Every call is a no-op when the autoload or
## the method is missing, so the game runs on placeholders until the art lands.

static var enabled := true
static var _fx: Node = null
static var _argc := {}
static var _art: Node = null
static var _world: Node = null
static var _looked := false

static func _look() -> void:
	_looked = true
	var root: Node = Engine.get_main_loop().root
	_fx = root.get_node_or_null("Fx")
	_art = root.get_node_or_null("Art")
	_world = root.get_node_or_null("World")

static func fx_node() -> Node:
	if not _looked:
		_look()
	return _fx

static func art_node() -> Node:
	if not _looked:
		_look()
	return _art

static func fx(method: String, args: Array = []) -> void:
	if not enabled:
		return
	var n := fx_node()
	if n != null and n.has_method(method):
		# tolerate an Fx method that takes fewer arguments than the contract's latest version
		if not _argc.has(method):
			_argc[method] = 99
			for m in n.get_method_list():
				if m["name"] == method:
					_argc[method] = m["args"].size()
		if args.size() > int(_argc[method]):
			args = args.slice(0, int(_argc[method]))
		n.callv(method, args)

static func art(method: String, args: Array = []) -> Variant:
	var n := art_node()
	if n != null and n.has_method(method):
		return n.callv(method, args)
	return null

static func world(method: String, args: Array = []) -> Variant:
	if not _looked:
		_look()
	if _world != null and _world.has_method(method):
		return _world.callv(method, args)
	return null

static func set_layer(layer: Node) -> void:
	var n := fx_node()
	if n != null and "layer" in n:
		n.set("layer", layer)
