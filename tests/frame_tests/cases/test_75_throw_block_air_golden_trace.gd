extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat D3: throw/block/air-attack pure-core golden trace
## (throw hits, block takes no damage, air attack hits and
## lands) must replay frame-identical with no scene tree, and the trace itself must pass
## coverage/sanity (HP, bounds, throw/block/air coverage).


func run() -> bool:
	var result: Dictionary = load(
		"res://tests/pure_throw_block_air_trace_driver.gd").new().run()
	check(result.scenario_error == "",
		"throw/block/air scenario failed: %s" % result.scenario_error)
	check(int(result.frames) == int(result.expected),
		"throw/block/air frame_count expected %s actual %s" % [
			result.expected, result.frames])
	var mismatches: Array = result.mismatches
	check(mismatches.is_empty(),
		"pure core diverged from throw/block/air trace (%d mismatches):\n    %s" % [
			mismatches.size(), "\n    ".join(mismatches.slice(0, 20))])
	check(result.coverage.is_empty(),
		"throw/block/air trace coverage/sanity failed: %s" % str(result.coverage))
	return not has_failures()
