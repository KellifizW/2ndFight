extends RefCounted
## AI-compat E3: CI gate for AI-vs-AI long runs.
##
## Hard failures always fail. Anomalies fail unless they are
## on the expected list below (known unmodelled behaviour);
## an expected anomaly that stops occurring also fails, so
## the list cannot silently go stale when the underlying
## gap is modelled — update the list in the same PR.
##
## Expected: WOO vs WOO seeds 101/2027 mutual-throw into
## both seats stuck THROWING with no damage (mutual-throw
## unmodelled in the pure core, E1/E2). Each such match
## raises stuck_state (both seats) and no_damage.

const EXPECTED_ANOMALIES: Array = [
	{"matchup": ["WOO", "WOO"], "seed": 101, "rule": "stuck_state"},
	{"matchup": ["WOO", "WOO"], "seed": 101, "rule": "no_damage"},
	{"matchup": ["WOO", "WOO"], "seed": 2027, "rule": "stuck_state"},
	{"matchup": ["WOO", "WOO"], "seed": 2027, "rule": "no_damage"},
]


## matches: driver match dictionaries. Returns failure
## strings; empty means the gate passes. Expected entries
## for matches not present in this run are ignored, so a
## reduced CI run need not include every expected match.
static func evaluate(matches: Array) -> Array:
	var failures: Array = []
	for m in matches:
		for failure in m.get("hard_failures", []):
			failures.append("%s vs %s seed %d hard failure: %s" % [
				m.matchup[0], m.matchup[1], m.seed, failure])
		for rule in m.get("anomaly_rules", []):
			if not _is_expected(m.matchup, int(m.seed), String(rule)):
				failures.append(
					"%s vs %s seed %d unexpected anomaly rule %s (%s)" % [
						m.matchup[0], m.matchup[1], m.seed, rule,
						"; ".join(m.get("anomalies", []))])
		for entry in EXPECTED_ANOMALIES:
			if entry.matchup == m.matchup and int(entry.seed) == int(m.seed) \
					and not String(entry.rule) in m.get("anomaly_rules", []):
				failures.append(
					"%s vs %s seed %d expected anomaly %s no longer "
					% [m.matchup[0], m.matchup[1], m.seed, entry.rule]
					+ "occurs; if the gap was modelled, remove it "
					+ "from EXPECTED_ANOMALIES in ai_longrun_ci_gate.gd")
	return failures


static func _is_expected(matchup: Array, seed_value: int, rule: String) -> bool:
	for entry in EXPECTED_ANOMALIES:
		if entry.matchup == matchup and int(entry.seed) == seed_value \
				and String(entry.rule) == rule:
			return true
	return false
