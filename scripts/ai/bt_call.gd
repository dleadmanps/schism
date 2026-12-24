extends BTAction
## Behaviour-tree leaf: calls a method on the agent (the Opponent node). true -> SUCCESS, false -> FAILURE.

@export var method: StringName

func _generate_name() -> String:
	return "Call %s" % method

func _tick(_delta: float) -> Status:
	return SUCCESS if agent.call(method) else FAILURE
