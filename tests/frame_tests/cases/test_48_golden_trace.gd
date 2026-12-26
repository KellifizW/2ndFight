extends "res://tests/frame_tests/golden_trace_recorder.gd"
## Golden trace baseline: replay the DAV vs DEN script and compare every
## physics frame against the committed JSON.
##
## Tolerance is float-error only (`POS_EPS`). A real divergence in position,
## state, HP, or hitbox/hurtbox must fail. This case does not drive boxes
## from JSON and does not change combat behavior.

const TRACE_FILE: String = "res://tests/golden_traces/dav_vs_den_core.json"


func run() -> bool:
	if not FileAccess.file_exists(TRACE_FILE):
		check(false, "missing golden trace %s" % TRACE_FILE)
		return false

	var file: FileAccess = FileAccess.open(TRACE_FILE, FileAccess.READ)
	if file == null:
		check(false, "cannot read golden trace %s" % TRACE_FILE)
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		check(false, "golden trace JSON is not an object")
		return false
	var expected: Dictionary = parsed as Dictionary

	var actual: Dictionary = await capture_trace()
	check(scenario_error == "", "scenario failed: %s" % scenario_error)
	if scenario_error != "":
		return false

	for failure in coverage_failures(actual):
		check(false, failure)

	var mismatches: Array[String] = compare_traces(expected, actual)
	check(mismatches.is_empty(), "golden trace diverged:\n    " + "\n    ".join(mismatches))
	check(int(expected.get("frame_count", -1)) == int(actual.get("frame_count", -2)),
		"frame_count expected %s actual %s" % [
			str(expected.get("frame_count")), str(actual.get("frame_count"))])
	return not has_failures()
