extends RefCounted
## AI-compat E2: anomaly detection rules for pure-core
## AI-vs-AI long runs (E1 harness). Fed one observation per
## physics frame (120 FPS): both seats' position, HP and
## FighterState name. Pure bookkeeping, no scene tree, so
## test_77 can drive it with synthetic sequences.
##
## Two severities:
## - hard failures: states no legitimate match can produce
##   (non-finite state, out of arena, HP increasing / out of
##   range / dropping faster than any move in the data).
##   First occurrence per rule+seat is recorded; repeats are
##   counted in stats, not re-reported.
## - anomalies: behaviour that is possible frame-by-frame
##   but pathological over time (stuck state, both seats
##   idle-stalled, long no-damage stretch, combo that never
##   lets the defender act). Fired once per episode.
##
## Thresholds are set from the game data, generously above
## legitimate maxima, and calibrated against the full E1
## 27-match run (stats below record the observed maxima so
## a future threshold change can be checked against them):
## - largest single-hit damage in data/json is 30, so a
##   one-frame HP drop above 40 (allowing a same-frame
##   second contact) and HP below -40 are impossible.
## - longest legitimate single-state stays: super is a
##   SPECIAL_MOVE of ~400 physics frames incl. freeze
##   (D2 trace), throw sequence well under 450 (D3 trace),
##   max hitstun 39 logic frames = 78 physics + hitstop.
##   600 frames (5 s) for action states, 1200 for
##   SPECIAL_MOVE, leaves wide headroom.
## - IDLE/WALK/CROUCH are exempt from stuck_state: standing
##   still is legal. Both seats frozen in place is the
##   idle_stall rule instead.
##
## Known anomaly this must keep catching: WOO vs WOO
## mutual-throw leaves both seats in THROWING with no
## damage (mutual-throw unmodelled in the pure core).
##
## Calibration (full 27-match run, 2026-12-28): identical
## results to E1 (81,796 frames, 25 KO, 0 hard failures);
## only the two mutual-throw matches fire (stuck_state x2
## + no_damage), the other 25 are clean. Observed maxima
## vs thresholds: combo 5 hits / 36 damage / 360 frames
## (limits 10 / 70 / 1800), idle stall 2 (limit 600),
## longest action-state streak HITSTUN 360 (limit 600),
## SPECIAL_MOVE 227 (limit 1200).

const ARENA_MIN_X: float = -50.0
const ARENA_MAX_X: float = 1650.0
const ARENA_MIN_Y: float = -200.0
const ARENA_MAX_Y: float = 650.0
const HP_MAX: float = 100.0
const HP_MIN: float = -40.0
const HP_DROP_MAX_PER_FRAME: float = 40.0
const EPS: float = 0.0001

const NEUTRAL_STATES: Array = ["IDLE", "WALK", "CROUCH"]
const STUCK_STATE_FRAMES: int = 600 # 5 s in one action state
const STUCK_STATE_OVERRIDES: Dictionary = {
	"SPECIAL_MOVE": 1200, # super incl. freeze ~400
	"KNOCKDOWN": 900,
}
const IDLE_STALL_FRAMES: int = 600 # both seats frozen 5 s
const NO_DAMAGE_FRAMES: int = 3600 # 30 s, no HP change
const COMBO_STATES: Array = ["HITSTUN", "KNOCKFLY", "BEING_THROWN"]
const COMBO_MAX_HITS: int = 10
const COMBO_MAX_DAMAGE: float = 70.0
const COMBO_MAX_FRAMES: int = 1800 # 15 s never actionable

var hard_failures: Array = [] # {rule, frame, seat, detail}
var anomalies: Array = [] # {rule, frame, seat, detail}
var stats: Dictionary = {
	"max_state_streak": {}, # state -> longest streak (frames)
	"max_idle_stall_frames": 0,
	"max_no_damage_frames": 0,
	"max_combo_hits": 0,
	"max_combo_damage": 0.0,
	"max_combo_frames": 0,
	"hard_failure_repeats": 0,
}

var _prev: Array = [{}, {}] # per seat last observation
var _state_streak: Array = [0, 0]
var _state_streak_fired: Array = [false, false]
var _combo: Array = [{}, {}] # per seat episode or {}
var _idle_stall_streak: int = 0
var _idle_stall_fired: bool = false
var _no_damage_streak: int = 0
var _no_damage_fired: bool = false
var _hard_seen: Dictionary = {}


## seats: [{x: float, y: float, hp: float, state: String} x2]
func observe(frame: int, seats: Array) -> void:
	var any_damage: bool = false
	for seat_i in 2:
		var obs: Dictionary = seats[seat_i]
		var prev: Dictionary = _prev[seat_i]
		_check_hard(frame, seat_i, obs, prev)
		if not prev.is_empty() \
				and float(obs.hp) < float(prev.hp) - EPS:
			any_damage = true
		_track_state_streak(frame, seat_i, obs)
		_track_combo(frame, seat_i, obs, prev)
		_prev[seat_i] = obs.duplicate()
	_track_idle_stall(frame, seats)
	if any_damage:
		_no_damage_streak = 0
		_no_damage_fired = false
	else:
		_no_damage_streak += 1
		stats.max_no_damage_frames = maxi(
			int(stats.max_no_damage_frames), _no_damage_streak)
		if _no_damage_streak >= NO_DAMAGE_FRAMES \
				and not _no_damage_fired:
			_no_damage_fired = true
			_anomaly("no_damage", frame, -1,
				"no HP change for %d frames" % _no_damage_streak)


func _check_hard(frame: int, seat_i: int, obs: Dictionary,
		prev: Dictionary) -> void:
	var x: float = float(obs.x)
	var y: float = float(obs.y)
	var hp: float = float(obs.hp)
	if is_nan(x) or is_inf(x) or is_nan(y) or is_inf(y) \
			or is_nan(hp) or is_inf(hp):
		_hard("non_finite", frame, seat_i,
			"non-finite state (%.2f, %.2f) hp %.2f" % [x, y, hp])
		return
	if x < ARENA_MIN_X or x > ARENA_MAX_X \
			or y < ARENA_MIN_Y or y > ARENA_MAX_Y:
		_hard("out_of_bounds", frame, seat_i,
			"out of arena (%.1f, %.1f)" % [x, y])
	if hp > HP_MAX + EPS or hp < HP_MIN:
		_hard("hp_out_of_range", frame, seat_i,
			"hp %.2f outside [%.0f, %.0f]" % [hp, HP_MIN, HP_MAX])
	if not prev.is_empty():
		var prev_hp: float = float(prev.hp)
		if hp > prev_hp + EPS:
			_hard("hp_increase", frame, seat_i,
				"hp increased %.2f -> %.2f" % [prev_hp, hp])
		elif prev_hp - hp > HP_DROP_MAX_PER_FRAME:
			_hard("hp_drop_too_large", frame, seat_i,
				"hp dropped %.2f -> %.2f in one frame" % [prev_hp, hp])


func _track_state_streak(frame: int, seat_i: int,
		obs: Dictionary) -> void:
	var state: String = String(obs.state)
	var prev: Dictionary = _prev[seat_i]
	if not prev.is_empty() and String(prev.state) == state:
		_state_streak[seat_i] += 1
	else:
		_state_streak[seat_i] = 1
		_state_streak_fired[seat_i] = false
	var maxima: Dictionary = stats.max_state_streak
	maxima[state] = maxi(int(maxima.get(state, 0)),
		_state_streak[seat_i])
	if state in NEUTRAL_STATES or _state_streak_fired[seat_i]:
		return
	var limit: int = int(STUCK_STATE_OVERRIDES.get(
		state, STUCK_STATE_FRAMES))
	if _state_streak[seat_i] >= limit:
		_state_streak_fired[seat_i] = true
		_anomaly("stuck_state", frame, seat_i,
			"stuck in state %s for %d frames (from frame %d)" % [
				state, _state_streak[seat_i],
				frame - _state_streak[seat_i] + 1])


func _track_combo(frame: int, seat_i: int, obs: Dictionary,
		prev: Dictionary) -> void:
	# A combo episode is continuous time in a state where the
	# defender cannot act. It ends the first frame the
	# defender is actionable again (any other state).
	if not String(obs.state) in COMBO_STATES:
		_combo[seat_i] = {}
		return
	var episode: Dictionary = _combo[seat_i]
	if episode.is_empty():
		episode = {"frames": 0, "hits": 0, "damage": 0.0,
			"fired": false, "start": frame}
		_combo[seat_i] = episode
	episode.frames = int(episode.frames) + 1
	if not prev.is_empty():
		var drop: float = float(prev.hp) - float(obs.hp)
		if drop > EPS:
			episode.hits = int(episode.hits) + 1
			episode.damage = float(episode.damage) + drop
	stats.max_combo_hits = maxi(int(stats.max_combo_hits),
		int(episode.hits))
	stats.max_combo_damage = maxf(float(stats.max_combo_damage),
		float(episode.damage))
	stats.max_combo_frames = maxi(int(stats.max_combo_frames),
		int(episode.frames))
	if bool(episode.fired):
		return
	if int(episode.hits) >= COMBO_MAX_HITS \
			or float(episode.damage) >= COMBO_MAX_DAMAGE \
			or (int(episode.frames) >= COMBO_MAX_FRAMES
				and int(episode.hits) >= 3):
		episode.fired = true
		_anomaly("infinite_combo", frame, seat_i,
			"defender un-actionable %d frames, %d hits, %.1f damage (from frame %d)" % [
				int(episode.frames), int(episode.hits),
				float(episode.damage), int(episode.start)])


func _track_idle_stall(frame: int, seats: Array) -> void:
	var unchanged: bool = _both_positions_unchanged(seats)
	var frozen: bool = unchanged
	for seat_i in 2:
		if not String(seats[seat_i].state) in ["IDLE", "CROUCH"]:
			frozen = false
	if frozen:
		_idle_stall_streak += 1
	else:
		_idle_stall_streak = 0
		_idle_stall_fired = false
	stats.max_idle_stall_frames = maxi(
		int(stats.max_idle_stall_frames), _idle_stall_streak)
	if _idle_stall_streak >= IDLE_STALL_FRAMES \
			and not _idle_stall_fired:
		_idle_stall_fired = true
		_anomaly("idle_stall", frame, -1,
			"both seats idle and unmoving for %d frames" % _idle_stall_streak)


var _last_positions: Array = []

func _both_positions_unchanged(seats: Array) -> bool:
	var positions: Array = []
	for seat_i in 2:
		positions.append(Vector2(float(seats[seat_i].x),
			float(seats[seat_i].y)))
	var unchanged: bool = _last_positions.size() == 2 \
		and positions[0].distance_to(_last_positions[0]) <= 0.01 \
		and positions[1].distance_to(_last_positions[1]) <= 0.01
	_last_positions = positions
	return unchanged


func _hard(rule: String, frame: int, seat_i: int,
		detail: String) -> void:
	var key: String = "%s:%d" % [rule, seat_i]
	if _hard_seen.has(key):
		stats.hard_failure_repeats = int(stats.hard_failure_repeats) + 1
		return
	_hard_seen[key] = true
	hard_failures.append({"rule": rule, "frame": frame,
		"seat": seat_i, "detail": detail})


func _anomaly(rule: String, frame: int, seat_i: int,
		detail: String) -> void:
	anomalies.append({"rule": rule, "frame": frame,
		"seat": seat_i, "detail": detail})


## "rule: detail" strings, the shape E1 reporting used.
func hard_failure_strings() -> Array:
	var out: Array = []
	for failure in hard_failures:
		out.append("%s: frame %d seat %d %s" % [
			failure.rule, failure.frame, failure.seat,
			failure.detail])
	return out


func anomaly_strings() -> Array:
	var out: Array = []
	for anomaly in anomalies:
		out.append("%s: %s" % [anomaly.rule, anomaly.detail])
	return out


func anomaly_rule_ids() -> Array:
	var out: Array = []
	for anomaly in anomalies:
		if not anomaly.rule in out:
			out.append(anomaly.rule)
	return out
