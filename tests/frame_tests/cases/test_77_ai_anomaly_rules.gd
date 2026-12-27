extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat E2: anomaly rules unit test. Synthetic
## observation sequences, one per rule, plus a legitimate
## exchange that must fire nothing. Thresholds come from
## the rules module itself so the test tracks calibration.


func _rules() -> RefCounted:
	return load("res://tests/ai_anomaly_rules.gd").new()


func _seat(x: float, hp: float, state: String) -> Dictionary:
	return {"x": x, "y": 550.0, "hp": hp, "state": state}


func _feed(rules: RefCounted, frames: int, seat_a: Dictionary,
		seat_b: Dictionary, start_frame: int = 0) -> void:
	for i in frames:
		rules.observe(start_frame + i,
			[seat_a.duplicate(), seat_b.duplicate()])


func _hard_ids(rules: RefCounted) -> Array:
	var ids: Array = []
	for failure in rules.hard_failures:
		ids.append(failure.rule)
	return ids


func run() -> bool:
	# Legitimate exchange: walk, attack, hitstun, knockdown,
	# wakeup, idle. Nothing may fire.
	var ok: RefCounted = _rules()
	_feed(ok, 240, _seat(400, 100, "WALK"), _seat(900, 100, "WALK"))
	_feed(ok, 60, _seat(700, 100, "ATTACK"), _seat(900, 100, "IDLE"), 240)
	_feed(ok, 80, _seat(700, 100, "IDLE"), _seat(920, 88, "HITSTUN"), 300)
	_feed(ok, 200, _seat(700, 100, "IDLE"), _seat(950, 88, "KNOCKDOWN"), 380)
	_feed(ok, 120, _seat(700, 100, "IDLE"), _seat(950, 88, "WAKEUP"), 580)
	check(ok.hard_failures.is_empty(),
		"legit exchange hard failures: %s" % str(ok.hard_failure_strings()))
	check(ok.anomalies.is_empty(),
		"legit exchange anomalies: %s" % str(ok.anomaly_strings()))

	# Hard rules, one sequence each.
	var nan_rules: RefCounted = _rules()
	nan_rules.observe(0, [_seat(NAN, 100, "IDLE"), _seat(900, 100, "IDLE")])
	check("non_finite" in _hard_ids(nan_rules),
		"NaN position not flagged: %s" % str(_hard_ids(nan_rules)))

	var oob: RefCounted = _rules()
	oob.observe(0, [_seat(2000, 100, "KNOCKFLY"), _seat(900, 100, "IDLE")])
	check("out_of_bounds" in _hard_ids(oob),
		"out of arena not flagged: %s" % str(_hard_ids(oob)))

	var heal: RefCounted = _rules()
	heal.observe(0, [_seat(400, 90, "IDLE"), _seat(900, 100, "IDLE")])
	heal.observe(1, [_seat(400, 95, "IDLE"), _seat(900, 100, "IDLE")])
	check("hp_increase" in _hard_ids(heal),
		"hp increase not flagged: %s" % str(_hard_ids(heal)))

	var range_rules: RefCounted = _rules()
	range_rules.observe(0, [_seat(400, 101, "IDLE"), _seat(900, 100, "IDLE")])
	check("hp_out_of_range" in _hard_ids(range_rules),
		"hp above max not flagged: %s" % str(_hard_ids(range_rules)))

	var drop: RefCounted = _rules()
	drop.observe(0, [_seat(400, 100, "IDLE"), _seat(900, 100, "IDLE")])
	drop.observe(1, [_seat(400, 50, "HITSTUN"), _seat(900, 100, "IDLE")])
	check("hp_drop_too_large" in _hard_ids(drop),
		"50hp one-frame drop not flagged: %s" % str(_hard_ids(drop)))

	# Hard repeats are counted, not re-reported.
	var repeat_rules: RefCounted = _rules()
	_feed(repeat_rules, 10, _seat(2000, 100, "IDLE"), _seat(900, 100, "IDLE"))
	check(repeat_rules.hard_failures.size() == 1,
		"hard failure re-reported: %s" % str(repeat_rules.hard_failure_strings()))
	check(int(repeat_rules.stats.hard_failure_repeats) == 9,
		"hard repeats not counted: %s" % str(repeat_rules.stats))

	# stuck_state: mutual-throw shape, both seats THROWING.
	var stuck: RefCounted = _rules()
	_feed(stuck, stuck.STUCK_STATE_FRAMES + 60,
		_seat(700, 100, "THROWING"), _seat(760, 100, "THROWING"))
	check(stuck.anomaly_rule_ids() == ["stuck_state"],
		"mutual throw should fire only stuck_state: %s"
			% str(stuck.anomaly_strings()))
	check(stuck.anomalies.size() == 2,
		"stuck_state should fire once per seat: %s"
			% str(stuck.anomaly_strings()))

	# Neutral states never count as stuck, but both seats
	# frozen idle is an idle stall.
	var stall: RefCounted = _rules()
	_feed(stall, stall.IDLE_STALL_FRAMES + 60,
		_seat(400, 100, "IDLE"), _seat(900, 100, "CROUCH"))
	check(stall.anomaly_rule_ids() == ["idle_stall"],
		"frozen idle pair should fire only idle_stall: %s"
			% str(stall.anomaly_strings()))

	# Moving but never landing a hit: no_damage only.
	var dry: RefCounted = _rules()
	for i in dry.NO_DAMAGE_FRAMES + 60:
		var x: float = 400.0 + float(i % 200)
		dry.observe(i, [_seat(x, 100, "WALK"), _seat(1200 - (i % 200), 100, "WALK")])
	check(dry.anomaly_rule_ids() == ["no_damage"],
		"moving no-damage stretch should fire only no_damage: %s"
			% str(dry.anomaly_strings()))

	# infinite_combo by hit count: defender never leaves
	# hitstun while taking repeated small hits.
	var combo: RefCounted = _rules()
	var hp: float = 100.0
	for i in 400:
		if i % 30 == 29:
			hp -= 3.0
		combo.observe(i, [_seat(700, 100, "ATTACK"),
			_seat(760, hp, "HITSTUN")])
	check("infinite_combo" in combo.anomaly_rule_ids(),
		"repeated-hit combo not flagged: %s" % str(combo.anomaly_strings()))
	check(combo.hard_failures.is_empty(),
		"combo sequence hard failures: %s" % str(combo.hard_failure_strings()))

	# A short real combo (3 hits, then actionable) is fine.
	var short_combo: RefCounted = _rules()
	hp = 100.0
	for i in 240:
		var state: String = "HITSTUN" if i < 150 else "IDLE"
		if i in [10, 60, 110]:
			hp -= 6.0
		short_combo.observe(i, [_seat(700, 100, "ATTACK"),
			_seat(760, hp, state)])
	check(short_combo.anomalies.is_empty(),
		"short combo flagged: %s" % str(short_combo.anomaly_strings()))

	return not has_failures()
