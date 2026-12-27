class_name RoundSim extends RefCounted
## Pure round, HP, and timer.
##
## HP math, KO checks, and the round countdown live here. The
## countdown is frame-based (live-shell switch, step 5): it advances
## one physics frame per tick_frame() call at FRAMES_PER_SECOND,
## matching PureSimCore's step rate, instead of wall-clock seconds.
## Display semantics are unchanged from the old CountdownTimer:
## total_seconds shows for the first second, then counts down once
## per second to 0, and one extra second at 0 reports finished.
## Healthbar and CountdownTimer are display shells that read these
## values; remaining_seconds is the derived display value.

const DEFAULT_MAX_HEALTH: float = 100.0
const DEFAULT_ROUND_SECONDS: int = 99
## Physics frames per displayed second (project runs 120 ticks/s,
## the same rate PureSimCore steps at).
const FRAMES_PER_SECOND: int = 120

var max_health: float = DEFAULT_MAX_HEALTH
var remaining_seconds: int = DEFAULT_ROUND_SECONDS
var total_seconds: int = DEFAULT_ROUND_SECONDS
var timer_finished: bool = false
## Physics frames elapsed since reset; the countdown's only clock.
var elapsed_frames: int = 0


func reset(round_seconds: int = DEFAULT_ROUND_SECONDS, health_cap: float = DEFAULT_MAX_HEALTH) -> void:
	max_health = health_cap
	total_seconds = round_seconds
	remaining_seconds = round_seconds
	timer_finished = false
	elapsed_frames = 0


static func clamp_health(value: float, health_cap: float = DEFAULT_MAX_HEALTH) -> float:
	return clampf(value, 0.0, health_cap)


static func apply_damage(current: float, damage: float, health_cap: float = DEFAULT_MAX_HEALTH) -> float:
	return clamp_health(current - damage, health_cap)


static func is_defeated(hp: float) -> bool:
	return hp <= 0.0


## Frames until the countdown reports finished: total_seconds of
## counting plus the extra second displayed at 0.
func total_frames() -> int:
	return (total_seconds + 1) * FRAMES_PER_SECOND


func remaining_frames() -> int:
	return maxi(total_frames() - elapsed_frames, 0)


## Advance the round clock by one physics frame. Returns true
## exactly once, on the frame the countdown finishes (the frame
## after a full second displayed at 0); later ticks return false.
func tick_frame() -> bool:
	if timer_finished:
		return false
	elapsed_frames += 1
	remaining_seconds = maxi(
		total_seconds - elapsed_frames / FRAMES_PER_SECOND, 0)
	if elapsed_frames >= total_frames():
		remaining_seconds = 0
		timer_finished = true
		return true
	return false
