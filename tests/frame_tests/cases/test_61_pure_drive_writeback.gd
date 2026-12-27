extends "res://tests/frame_tests/frame_test_case.gd"
## Live-shell switch step 3, slice 1: pure-drive write-back seam.
## PureSimCore steps alongside live play, divergences are measured
## before correction (same allowances as test_60), then the pure
## snapshot's position/velocity/facing/health is written back onto
## the live players so pure is authoritative for those fields and
## drift cannot accumulate. A deliberate live-position perturbation
## must be recorded as a divergence and then corrected by write-back.
##
## Slice 3: write-back also covers the modelled FighterState.resolve
## flags + attack_type (compared every frame, so any flag
## divergence fails the segment allowances below), and a deliberate
## live flag perturbation must likewise be recorded and corrected.

var shadow: Node = null
var results: Dictionary = {}


func _segment(name: String) -> void:
	shadow.segment = name
	shadow.resync()
	shadow.clear_divergences()


func _finish_segment(name: String) -> void:
	var s: Dictionary = shadow.summary()
	results[name] = s
	print("  DRIVE %-12s frames=%d divergences=%d by_field=%s" % [
		name, s.frames_compared, s.divergence_count, str(s.by_field)])
	if s.first_by_segment.has(name):
		print("    first: %s" % str(s.first_by_segment[name]))
	# After write-back, live position/health equal the pure snapshot.
	for i in 2:
		var live: Node = p1 if i == 0 else p2
		var snap: PureFighterSnapshot = shadow.sim.fighters[i].snap
		check(live.fixed_position == snap.fixed_position,
			"%s seat %d live position != pure after write-back" % [name, i])
		check(is_equal_approx(live.current_health, snap.current_health),
			"%s seat %d live health != pure after write-back" % [name, i])
		# Slice 3: state flags + attack_type are pure-authoritative.
		for field in LiveShadowCompare.STATE_FLAG_FIELDS:
			check(bool(live.get(field)) == bool(snap.get(field)),
				"%s seat %d live %s != pure after write-back" % [name, i, field])
		check(str(live.get("attack_type")) == snap.attack_type,
			"%s seat %d live attack_type != pure after write-back" % [name, i])


func run() -> bool:
	await await_frames(10)
	shadow = world.enable_pure_drive_mode()
	check(shadow != null and shadow.drive_live,
		"pure drive mode should enable write-back")

	_segment("walk")
	await hold("move_right", 24)
	await await_frames(12)
	_finish_segment("walk")

	_segment("jump")
	await tap("jump")
	await await_frames(180)
	_finish_segment("jump")

	# Teleport, then resync in the same frame: awaiting frames
	# first would let write-back restore the pre-teleport pure
	# position and the segment would start from the wrong place.
	teleport_x(p1, 300.0)
	teleport_x(p2, 1200.0)
	_segment("st_lp")
	await await_frames(4)
	await tap("st_lp")
	await await_frames(90)
	_finish_segment("st_lp")

	_segment("dash")
	await tap("move_right")
	await await_frames(1)
	Input.action_press("move_right")
	await await_frames(60)
	Input.action_release("move_right")
	await await_frames(30)
	_finish_segment("dash")

	# Crouch + crouching attack (cr_lp), driven.
	_segment("crouch")
	Input.action_press("crouch")
	await await_frames(30)
	await tap("st_lp")
	await await_frames(60)
	Input.action_release("crouch")
	await await_frames(30)
	_finish_segment("crouch")

	# Air attack (jump_mp), driven.
	_segment("air_attack")
	await tap("jump")
	await await_frames(20)
	await tap("st_mp")
	await await_frames(180)
	_finish_segment("air_attack")

	# Super (freeze, travel, caster jump), driven. Earlier local
	# runs showed a p1.x travel divergence (live 612.101 vs pure
	# 610.819) in the shadow-only segment; under write-back any
	# such drift is measured before correction and cannot
	# accumulate, and state/position/hp must still match.
	_segment("super")
	await tap("super")
	await await_frames(360)
	_finish_segment("super")

	# Round reset under drive: reset_players teleports live
	# fighters and must resync the pure sim, or write-back would
	# undo the reset on the next frame.
	_segment("reset")
	await hold("move_right", 24)
	# Isolate the reset itself from the walk-in transition.
	shadow.clear_divergences()
	world.reset_players()
	await await_frames(30)
	_finish_segment("reset")
	check(px(p1) == 550.0 and px(p2) == 1050.0,
		"reset positions not held under drive: p1=%s p2=%s" % [px(p1), px(p2)])

	check(shadow.frames_written_back > 0, "write-back never ran")
	for name in ["walk", "jump", "dash", "reset"]:
		check(int(results[name].divergence_count) == 0,
			"driven system %s diverged: %s" % [name, str(results[name].by_field)])
	for name in ["st_lp", "crouch", "air_attack", "super"]:
		for field in results[name].by_field:
			check(field in ["p1.hitbox_x", "p1.hitbox_y", "p1.hitbox_active",
				"p1.hurtbox_x", "p1.hurtbox_y", "p1.hurtbox_active"],
				"%s unexpected divergence field %s" % [name, field])

	# Perturbation: shove live p1 50px; the next comparison must
	# record the drift, and write-back must restore pure position.
	_segment("perturb")
	await await_frames(10)
	var before: int = shadow.divergence_count
	p1.fixed_position.x += 50000
	await await_frames(3)
	check(shadow.divergence_count > before,
		"perturbation was not recorded as a divergence")
	check(p1.fixed_position == shadow.sim.fighters[0].snap.fixed_position,
		"write-back did not correct perturbed live position")

	# Flag perturbation (slice 3): flip a live state flag pure does
	# not have; the next comparison must record it, and write-back
	# must restore the pure flag. has_air_attacked is only cleared
	# live on landing/reset, so grounded idle will not mask it.
	_segment("perturb_flag")
	await await_frames(10)
	before = shadow.divergence_count
	p1.has_air_attacked = true
	await await_frames(3)
	check(shadow.divergence_count > before,
		"flag perturbation was not recorded as a divergence")
	check(p1.has_air_attacked == shadow.sim.fighters[0].snap.has_air_attacked,
		"write-back did not correct perturbed live flag")
	return not has_failures()
