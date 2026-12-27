extends "res://tests/frame_tests/frame_test_case.gd"
## B2 slice 3: mirror cleanup contract. LiveShadowCompare
## mirrors only pure state that still has a drive-path reader
## (MoveSet is_spmove/is_special_moving/active_move/timer/
## total_duration/has_jumped/is_spmove_animation_playing and
## cancel is_window_open). Writes with no drive reader were
## removed: cancel allowed/pending targets, the ThrowHandler
## phase mirror, MoveSet state jump_timer/initial_speed.
##
## Locks both halves: kept mirrors track pure during a cancel
## window and a special; removed mirrors keep sentinel values
## untouched through the same segments and a pure throw.

func _settle() -> void:
	await wait_until(
		func() -> bool: return p2.hitstun_frames == 0 \
			and p2.blockstun_frames == 0 and not p1.is_attacking \
			and not p1.move_set.is_spmove, 900)
	await await_frames(10)

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(5)

	# Sentinels in the removed mirrors: nothing under drive may
	# overwrite them now.
	p1.cancel_window_handler.allowed_targets = ["sentinel"]
	p1.cancel_window_handler.pending_targets = ["sentinel"]

	# --- Cancel window: is_window_open mirror tracks pure.
	Input.action_press("st_lp")
	await await_frames(1)
	Input.action_release("st_lp")
	var saw_cancel_open: bool = false
	for i in 300:
		await await_frames(1)
		if p1.cancel_window_handler.is_window_open:
			saw_cancel_open = true
			break
	check(saw_cancel_open,
		"cancel is_window_open mirror should open during st_lp")
	await _settle()
	check(p1.cancel_window_handler.allowed_targets == ["sentinel"],
		"allowed_targets mirror removed, got %s"
		% str(p1.cancel_window_handler.allowed_targets))
	check(p1.cancel_window_handler.pending_targets == ["sentinel"],
		"pending_targets mirror removed, got %s"
		% str(p1.cancel_window_handler.pending_targets))

	# --- Special: MoveSet kept mirrors track pure.
	teleport_x(p1, 550.0)
	teleport_x(p2, 1100.0)
	await await_frames(5)
	p1.move_set.start_fireball()
	var saw_spmove_mirror: bool = false
	for i in 300:
		await await_frames(1)
		if p1.move_set.is_spmove \
				and p1.move_set.current_move_state.active_move != null:
			saw_spmove_mirror = true
			break
	check(saw_spmove_mirror,
		"is_spmove/active_move mirrors should track pure special")
	# Sentinels mid-special: a live mirror would overwrite these
	# on the next write-back frame. (stop_special_move's reset
	# clears them at special end, so judge before it ends.)
	p1.move_set.current_move_state.jump_timer = 777
	p1.move_set.current_move_state.initial_speed = 12345.0
	await await_frames(10)
	check(p1.move_set.current_move_state.jump_timer == 777,
		"jump_timer mirror removed, got %s"
		% p1.move_set.current_move_state.jump_timer)
	check(is_equal_approx(
			p1.move_set.current_move_state.initial_speed, 12345.0),
		"initial_speed mirror removed, got %s"
		% p1.move_set.current_move_state.initial_speed)
	await _settle()
	check(not p1.move_set.is_spmove,
		"is_spmove mirror should clear after special ends")
	check(p1.move_set.current_move_state.active_move == null,
		"active_move mirror should clear after special ends")

	# --- Pure throw: ThrowHandler mirror stays untouched.
	teleport_x(p1, 550.0)
	teleport_x(p2, 620.0)
	await await_frames(5)
	var hp_before: float = p2.current_health
	Input.action_press("st_lp")
	Input.action_press("st_lk")
	await await_frames(1)
	Input.action_release("st_lp")
	Input.action_release("st_lk")
	var saw_throw: bool = false
	var throw_mirror_touched: bool = false
	for i in 600:
		await await_frames(1)
		if str(p1.attack_type).begins_with("throw") \
				or p2.current_health < hp_before:
			saw_throw = true
		if p1.throw_handler.current_phase != 0 \
				or p1.throw_handler.is_grabbing \
				or p1.throw_handler.is_executing_throw:
			throw_mirror_touched = true
		if saw_throw and not p1.is_attacking:
			break
	check(saw_throw,
		"pure throw should happen (attack_type=%s hp %s->%s)"
		% [p1.attack_type, hp_before, p2.current_health])
	check(not throw_mirror_touched,
		"ThrowHandler phase mirror removed; handler must stay idle")

	return not has_failures()
