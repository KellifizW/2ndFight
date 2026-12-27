extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat D1: WOO vs DAV pure-core golden trace (800 physics
## frames: walk, jump, 623K, 214K, fireball, hit, block) must
## replay frame-identical with no scene tree, and the trace
## itself must pass coverage/sanity (HP, bounds, 623K landing).


func run() -> bool:
	var result: Dictionary = load(
		"res://tests/pure_woo_vs_dav_trace_driver.gd").new().run()
	check(result.scenario_error == "",
		"woo scenario failed: %s" % result.scenario_error)
	check(int(result.frames) == int(result.expected),
		"woo frame_count expected %s actual %s" % [
			result.expected, result.frames])
	var mismatches: Array = result.mismatches
	check(mismatches.is_empty(),
		"pure core diverged from woo trace (%d mismatches):\n    %s" % [
			mismatches.size(), "\n    ".join(mismatches.slice(0, 20))])
	check(result.coverage.is_empty(),
		"woo trace coverage/sanity failed: %s" % str(result.coverage))
	return not has_failures()
