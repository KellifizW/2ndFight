extends "res://ai/ai_behavior.gd"
## AI-compat E1: AIBehavior shell for the pure-core long run.
##
## The real decision layers run unchanged; only the scene-tree
## bindings are replaced: match snapshots are injected from
## PureSimCore state by the driver, and the per-physics-frame
## input cache is bypassed because Engine physics frames do not
## advance inside a --script harness loop.

var injected_snap: AIMatchSnapshot = null


func capture_match_snapshot() -> AIMatchSnapshot:
	_ensure_runtime_dependencies()
	match_snap = injected_snap
	if decision_layers:
		decision_layers.bind_match_snapshot(match_snap)
	return match_snap


func find_opponent() -> void:
	pass


func get_ai_input() -> Dictionary:
	return _compute_ai_input()
