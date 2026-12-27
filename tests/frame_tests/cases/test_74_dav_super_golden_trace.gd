extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat D2: DAV super full-flow pure-core golden trace
## (walk in, super hits DEN through freeze/active/recovery,
## whiffed super at range) must replay frame-identical with
## no scene tree, and the trace itself must pass
## coverage/sanity (HP, bounds, two super runs).


func run() -> bool:
	var result: Dictionary = load(
		"res://tests/pure_dav_super_trace_driver.gd").new().run()
	check(result.scenario_error == "",
		"super scenario failed: %s" % result.scenario_error)
	check(int(result.frames) == int(result.expected),
		"super frame_count expected %s actual %s" % [
			result.expected, result.frames])
	var mismatches: Array = result.mismatches
	check(mismatches.is_empty(),
		"pure core diverged from super trace (%d mismatches):\n    %s" % [
			mismatches.size(), "\n    ".join(mismatches.slice(0, 20))])
	check(result.coverage.is_empty(),
		"super trace coverage/sanity failed: %s" % str(result.coverage))
	return not has_failures()
