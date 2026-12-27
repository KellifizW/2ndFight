extends RefCounted
## AI-compat E1: pure-core AI-vs-AI long run.
##
## Both seats are driven by the real AIBehavior decision layers
## (tests/ai_longrun_ai.gd shell) fed with AIFighterSnapshots
## built from PureSimCore state each physics frame. No scene
## tree, no live shell. Matches are seeded (global RNG, which
## the decision layers draw from) so a run is reproducible:
## same seed + same code = same result.
##
## Run via tests/ai_longrun_harness.gd. Anomaly candidates are
## recorded, not asserted: E2 turns them into rules. Hard
## failures here are only non-finite state / HP increasing /
## leaving the arena, which no match should ever produce.

const MAX_FRAMES: int = 7200 # 60 s at 120 physics FPS
const CHARACTERS: Array = ["DAV", "DEN", "WOO"]
const SEEDS: Array = [11, 101, 2027]
const STUCK_STATE_FRAMES: int = 1200 # 10 s in one state
const NO_DAMAGE_FRAMES: int = 3600 # 30 s with no HP change

var FS: GDScript
var max_frames: int = MAX_FRAMES
var characters: Array = CHARACTERS
var seeds: Array = SEEDS


func run_all() -> Dictionary:
	FS = load("res://scripts/core/FighterState.gd")
	var matches: Array = []
	var hard_failures: Array = []
	for char_a in characters:
		for char_b in characters:
			for seed_value in seeds:
				var result: Dictionary = _run_match(char_a, char_b, seed_value)
				matches.append(result)
				for failure in result["hard_failures"]:
					hard_failures.append("%s vs %s seed %d: %s" % [
						char_a, char_b, seed_value, failure])
	return {"matches": matches, "hard_failures": hard_failures}


func _run_match(char_a: String, char_b: String, seed_value: int) -> Dictionary:
	seed(seed_value)
	var sim: RefCounted = load("res://scripts/core/PureSimCore.gd").new(char_a, char_b)
	var ais: Array = [_make_ai(sim, 0), _make_ai(sim, 1)]
	var hard_failures: Array = []
	var anomalies: Array = []
	var prev_hp: Array = [100.0, 100.0]
	var last_damage_frame: int = 0
	var state_streak: Array = [0, 0]
	var last_state: Array = ["", ""]
	var hits: Array = [0, 0]
	var frames: int = 0
	var ko_frame: int = -1
	for frame in max_frames:
		frames = frame + 1
		# Live AI subsystems tick timers in _process(delta);
		# off-tree they never run, so tick them at the physics
		# rate to keep decision cache/cooldowns deterministic.
		for ai in ais:
			ai._ensure_runtime_dependencies()
			ai.decision_layers._process(1.0 / 120.0)
			ai.combo_system._process(1.0 / 120.0)
			ai.threat_system._process(1.0 / 120.0)
		var inputs: Array = []
		for seat_i in 2:
			ais[seat_i].injected_snap = _match_snapshot(sim, seat_i)
			var input: Dictionary = ais[seat_i].get_ai_input()
			input["is_ai_controlled"] = true
			inputs.append(_input(input))
		sim.step(inputs)
		for seat_i in 2:
			var snap: RefCounted = sim.fighters[seat_i].snap
			var x: float = float(snap.fixed_position.x) / 1000.0
			var y: float = float(snap.fixed_position.y) / 1000.0
			if is_nan(x) or is_inf(x) or is_nan(y) or is_inf(y) \
					or is_nan(snap.current_health):
				hard_failures.append("frame %d seat %d non-finite state" % [frame, seat_i])
			if x < -50.0 or x > 1650.0 or y < -200.0 or y > 650.0:
				hard_failures.append("frame %d seat %d out of arena (%.1f, %.1f)" % [
					frame, seat_i, x, y])
			if snap.current_health > prev_hp[seat_i] + 0.0001:
				hard_failures.append("frame %d seat %d hp increased %.2f -> %.2f" % [
					frame, seat_i, prev_hp[seat_i], snap.current_health])
			if snap.current_health < prev_hp[seat_i] - 0.0001:
				hits[1 - seat_i] += 1
				last_damage_frame = frame
			prev_hp[seat_i] = snap.current_health
			var state: String = FS.state_name(FS.resolve(snap))
			if state == last_state[seat_i]:
				state_streak[seat_i] += 1
				if state_streak[seat_i] == STUCK_STATE_FRAMES:
					anomalies.append("seat %d stuck in state %s for %d frames (from frame %d)" % [
						seat_i, state, STUCK_STATE_FRAMES, frame - STUCK_STATE_FRAMES])
			else:
				last_state[seat_i] = state
				state_streak[seat_i] = 0
		if prev_hp[0] <= 0.0 or prev_hp[1] <= 0.0:
			ko_frame = frame
			break
	if ko_frame < 0 and frames - last_damage_frame >= NO_DAMAGE_FRAMES:
		anomalies.append("no damage for final %d frames" % (frames - last_damage_frame))
	var winner: String = "draw/timeout"
	if prev_hp[0] <= 0.0 and prev_hp[1] > 0.0:
		winner = char_b
	elif prev_hp[1] <= 0.0 and prev_hp[0] > 0.0:
		winner = char_a
	elif prev_hp[0] != prev_hp[1]:
		winner = (char_a if prev_hp[0] > prev_hp[1] else char_b) + " (hp lead)"
	return {
		"matchup": [char_a, char_b],
		"seed": seed_value,
		"frames": frames,
		"ko_frame": ko_frame,
		"winner": winner,
		"hp": [prev_hp[0], prev_hp[1]],
		"hits_landed": hits,
		"anomalies": anomalies,
		"hard_failures": hard_failures,
	}


func _make_ai(sim: RefCounted, seat_i: int) -> Node:
	var ai: Node = load("res://tests/ai_longrun_ai.gd").new()
	ai.ai_enabled = true
	# Dummy Player nodes satisfy AIBehavior's typed parent/opponent
	# without entering the scene tree; decisions read only the
	# injected snapshots.
	var player_script: GDScript = load("res://scripts/core/player.gd")
	var parent: Node = player_script.new()
	parent.seat = "player_a" if seat_i == 0 else "player_b"
	parent.character_id = sim.fighters[seat_i].snap.character_id
	var opponent: Node = player_script.new()
	opponent.seat = "player_b" if seat_i == 0 else "player_a"
	opponent.character_id = sim.fighters[1 - seat_i].snap.character_id
	ai.parent = parent
	ai.opponent = opponent
	return ai


func _match_snapshot(sim: RefCounted, seat_i: int) -> AIMatchSnapshot:
	var match_snap := AIMatchSnapshot.new()
	match_snap.arena_left = 0.0
	match_snap.arena_right = 1600.0
	match_snap.self_fighter = _fighter_snapshot(sim, seat_i)
	match_snap.opponent = _fighter_snapshot(sim, 1 - seat_i)
	match_snap.projectiles = []
	return match_snap


func _fighter_snapshot(sim: RefCounted, seat_i: int) -> AIFighterSnapshot:
	var rt: RefCounted = sim.fighters[seat_i]
	var snap: RefCounted = rt.snap
	var view := AIFighterSnapshot.new()
	view.name = snap.name
	view.seat = snap.seat
	view.character_id = snap.character_id
	view.global_position = Vector2(
		float(snap.fixed_position.x) / 1000.0,
		float(snap.fixed_position.y) / 1000.0)
	view.facing_direction = snap.facing_direction
	view.current_health = snap.current_health
	view.health_depleted = snap.current_health <= 0.0
	view.attack_type = snap.attack_type
	view.blockstun_frames = snap.blockstun_frames
	view.hitstun_frames = snap.hitstun_frames
	view.clip = rt.anim
	view.logic_frame = float(rt.clock.logic_frame)
	view.length_logic_frames = float(rt.clock.length_logic_frames)
	view.is_attacking = FS.is_attacking_active(snap)
	view.is_blocking = FS.is_blocking_active(snap)
	view.is_hit = FS.is_hit_active(snap)
	view.is_knockfly = FS.is_knockfly_active(snap)
	view.is_dashing = FS.is_dashing_active(snap)
	view.is_backdashing = FS.is_backdashing_active(snap)
	view.is_air_attacking = FS.is_air_attacking_active(snap)
	view.can_dash = FS.can_dash(snap, false)
	view.can_start_ground_attack = FS.can_start_ground_attack(snap)
	view.can_jump = FS.can_jump(snap, false, false)
	view.can_start_air_attack = FS.can_start_air_attack(snap)
	view.on_floor = snap.is_on_floor()
	view.has_move_set = true
	view.is_spmove = snap.move_set != null and bool(snap.move_set.is_spmove)
	view.arena_left = 0.0
	view.arena_right = 1600.0
	return view


func _input(overrides: Dictionary) -> Dictionary:
	var d: Dictionary = load("res://scripts/input/InputFrame.gd").empty().to_dict()
	d.merge(overrides, true)
	return d
