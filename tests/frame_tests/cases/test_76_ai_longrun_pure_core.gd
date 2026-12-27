extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat E1: pure-core AI-vs-AI long run (real AIBehavior
## decision layers, seeded, no scene tree). A short slice runs
## here; the full 27-match run is tests/ai_longrun_harness.gd.
## Known anomaly locked as detected, not hidden: WOO vs WOO
## seeds 101/2027 mutual-throw into both seats stuck THROWING
## with no damage (mutual-throw is unmodelled in the pure
## core); E2 rules (tests/ai_anomaly_rules.gd, test_77)
## must keep flagging it as stuck_state.


func run() -> bool:
	var driver: RefCounted = load("res://tests/ai_longrun_driver.gd").new()
	driver.characters = ["DAV", "DEN"]
	driver.seeds = [11]
	var result: Dictionary = driver.run_all()
	check(result.hard_failures.is_empty(),
		"AI long run hard failures: %s" % str(result.hard_failures))
	check(result.matches.size() == 4,
		"expected 4 matches, got %d" % result.matches.size())
	for m in result.matches:
		check(int(m.ko_frame) >= 0,
			"%s vs %s seed %d did not reach KO in %d frames (hp %.1f/%.1f)" % [
				m.matchup[0], m.matchup[1], m.seed, m.frames, m.hp[0], m.hp[1]])
	var woo_driver: RefCounted = load("res://tests/ai_longrun_driver.gd").new()
	woo_driver.characters = ["WOO"]
	woo_driver.seeds = [101]
	woo_driver.max_frames = 2400
	var woo_result: Dictionary = woo_driver.run_all()
	check(woo_result.hard_failures.is_empty(),
		"WOO mirror hard failures: %s" % str(woo_result.hard_failures))
	var woo_match: Dictionary = woo_result.matches[0]
	check("stuck_state" in woo_match.anomaly_rules,
		"WOO mirror mutual-throw not flagged stuck_state (%s); "
		% str(woo_match.anomalies)
		+ "if mutual-throw was modelled, update this test and E2 rules")
	return not has_failures()
