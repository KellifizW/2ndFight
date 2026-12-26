extends "res://tests/frame_tests/frame_test_case.gd"
## Issue #94: the pure step core (PureSimCore + PureFighterSnapshot)
## replays the golden-trace scenario with no scene tree and must match
## all 599 frames within 0.0001. The world spawned by the runner is
## not used by the pure run.


func run() -> bool:
	var result: Dictionary = load("res://tests/pure_golden_trace_driver.gd").new().run()
	check(result.scenario_error == "", "pure scenario failed: %s" % result.scenario_error)
	check(int(result.frames) == int(result.expected),
		"pure frame_count expected %s actual %s" % [result.expected, result.frames])
	var mismatches: Array = result.mismatches
	check(mismatches.is_empty(),
		"pure core diverged from golden trace (%d mismatches):\n    %s" % [
			mismatches.size(), "\n    ".join(mismatches.slice(0, 20))])
	return not has_failures()
