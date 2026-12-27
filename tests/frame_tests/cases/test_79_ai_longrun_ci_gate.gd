extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat E3: reduced AI-vs-AI long run + anomaly gate,
## wired into CI via this frame-test case (the frame-tests
## job runs every CASES entry; no workflow change needed).
## Scale: all 9 matchups seed 11 plus WOO mirror seed 101
## (the former mutual-throw anomaly match, modelled in
## PR #140) — 10 matches, ~35 s locally. The
## full 27-match run stays tests/ai_longrun_harness.gd.
## Gate: hard failures and any anomaly outside the
## expected list (tests/ai_longrun_ci_gate.gd) fail CI.


func run() -> bool:
	var gate: GDScript = load("res://tests/ai_longrun_ci_gate.gd")
	# Gate logic negative/positive controls (synthetic):
	# an unexpected anomaly must fail, the expected WOO
	# mutual-throw anomaly must pass, and its absence must
	# fail as a stale expected-list entry.
	var unexpected: Array = gate.evaluate([{
		"matchup": ["DAV", "DEN"], "seed": 11,
		"hard_failures": [], "anomaly_rules": ["idle_stall"],
		"anomalies": ["idle_stall synthetic"],
	}])
	check(not unexpected.is_empty(),
		"gate passed an unexpected anomaly")
	var expected_list: Array = [
		{"matchup": ["WOO", "WOO"], "seed": 101, "rule": "stuck_state"},
		{"matchup": ["WOO", "WOO"], "seed": 101, "rule": "no_damage"},
	]
	var expected: Array = gate.evaluate([{
		"matchup": ["WOO", "WOO"], "seed": 101,
		"hard_failures": [],
		"anomaly_rules": ["stuck_state", "no_damage"],
		"anomalies": ["stuck_state synthetic", "no_damage synthetic"],
	}], expected_list)
	check(expected.is_empty(),
		"gate failed the expected anomaly: %s" % str(expected))
	var stale: Array = gate.evaluate([{
		"matchup": ["WOO", "WOO"], "seed": 101,
		"hard_failures": [], "anomaly_rules": [], "anomalies": [],
	}], expected_list)
	check(not stale.is_empty(),
		"gate passed a stale expected-anomaly entry")

	var driver: RefCounted = load(
		"res://tests/ai_longrun_driver.gd").new()
	driver.seeds = [11]
	var result: Dictionary = driver.run_all()
	var matches: Array = result.matches.duplicate()
	var woo_driver: RefCounted = load(
		"res://tests/ai_longrun_driver.gd").new()
	woo_driver.characters = ["WOO"]
	woo_driver.seeds = [101]
	matches.append_array(woo_driver.run_all().matches)
	check(matches.size() == 10,
		"expected 10 CI matches, got %d" % matches.size())
	var failures: Array = gate.evaluate(matches)
	for failure in failures:
		check(false, "AI long-run CI gate: %s" % failure)
	return not has_failures()
