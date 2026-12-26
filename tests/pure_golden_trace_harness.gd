extends SceneTree
## No-scene-tree golden trace harness (Issue #94).
## Run: godot --headless --path . --script res://tests/pure_golden_trace_harness.gd
## Exit code 0 = frame-identical within 0.0001.


func _initialize() -> void:
	call_deferred("_main")


func _main() -> void:
	# Debug autoload is not present under --script; stub it like the
	# frame-test runner does, before loading the pure core.
	if not root.has_node("Debug"):
		var dbg: Node = load("res://scripts/core/DebugLogger.gd").new()
		dbg.name = "Debug"
		root.add_child(dbg)
	var result: Dictionary = load("res://tests/pure_golden_trace_driver.gd").new().run()
	print("PURE_GOLDEN frames=%d expected=%d mismatches=%d scenario_error=%s" % [
		result.frames, result.expected, result.mismatches.size(), result.scenario_error])
	for m in result.mismatches.slice(0, 30):
		print("  MISMATCH ", m)
	quit(0 if result.mismatches.is_empty() and result.scenario_error == "" else 1)
