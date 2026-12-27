extends RefCounted
## AI-compat E3: CI gate for AI-vs-AI long runs.
##
## Hard failures always fail. Anomalies fail unless they are
## on the expected list below (known unmodelled behaviour);
## an expected anomaly that stops occurring also fails, so
## the list cannot silently go stale when the underlying
## gap is modelled — update the list in the same PR.
##
## Currently empty: the E1/E2 known anomaly (WOO mirror
## mutual-throw stuck THROWING, seeds 101/2027) was
## modelled in PR #140, so no anomaly is expected. The
## mechanism stays for future known gaps: add an entry
## {"matchup": [...], "seed": n, "rule": "..."} here.

const EXPECTED_ANOMALIES: Array = []


## matches: driver match dictionaries. Returns failure
## strings; empty means the gate passes. Expected entries
## for matches not present in this run are ignored, so a
## reduced CI run need not include every expected match.
static func evaluate(matches: Array,
		expected: Array = EXPECTED_ANOMALIES) -> Array:
	var failures: Array = []
	for m in matches:
		for failure in m.get("hard_failures", []):
			failures.append("%s vs %s seed %d hard failure: %s" % [
				m.matchup[0], m.matchup[1], m.seed, failure])
		for rule in m.get("anomaly_rules", []):
			if not _is_expected(expected, m.matchup, int(m.seed), String(rule)):
				failures.append(
					"%s vs %s seed %d unexpected anomaly rule %s (%s)" % [
						m.matchup[0], m.matchup[1], m.seed, rule,
						"; ".join(m.get("anomalies", []))])
		for entry in expected:
			if entry.matchup == m.matchup and int(entry.seed) == int(m.seed) \
					and not String(entry.rule) in m.get("anomaly_rules", []):
				failures.append(
					"%s vs %s seed %d expected anomaly %s no longer "
					% [m.matchup[0], m.matchup[1], m.seed, entry.rule]
					+ "occurs; if the gap was modelled, remove it "
					+ "from EXPECTED_ANOMALIES in ai_longrun_ci_gate.gd")
	return failures


static func _is_expected(expected: Array, matchup: Array,
		seed_value: int, rule: String) -> bool:
	for entry in expected:
		if entry.matchup == matchup and int(entry.seed) == seed_value \
				and String(entry.rule) == rule:
			return true
	return false
