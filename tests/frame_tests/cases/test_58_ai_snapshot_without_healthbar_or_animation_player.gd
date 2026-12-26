extends "res://tests/frame_tests/frame_test_case.gd"
## Slice 7: AI decisions must read a pure snapshot.
## If AI still needs the healthbar or AnimationPlayer, detaching those
## nodes makes HP, clip timing, durations, or decisions collapse.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 550.0)
	teleport_x(p2, 700.0)
	await await_frames(5)

	var ai = p1.get_node_or_null("AIBehavior")
	check(ai != null, "P1 should have AIBehavior")
	if ai == null:
		return not has_failures()

	# Lie on the display nodes, then detach them. Combat truth stays on
	# fighter HP and CombatClock.
	if p1.healthbar:
		p1.healthbar.current_health = 12.0
	if p2.healthbar:
		p2.healthbar.current_health = 34.0
	p1.healthbar = null
	p2.healthbar = null

	_disable_animation_player(p1)
	_disable_animation_player(p2)

	ai.animation_durations.clear()
	ai._load_animation_durations_from_player()
	check(ai.animation_durations.has("st_mp"),
		"AI should load st_mp duration from character JSON after AnimationPlayer is disabled")

	var cache = world.get_node_or_null("HitboxCache")
	check(cache != null, "world should own HitboxCache")
	if cache != null:
		cache.enable_lazy_loading = false
		cache.force_refresh()
		check(cache.is_initialized, "HitboxCache should initialize from JSON without AnimationPlayer")
		var st_mp_box = cache.get_hitbox_data("DAV", "st_mp")
		check(st_mp_box.size.x > 50.0,
			"DAV st_mp hitbox should come from JSON, got size %s" % st_mp_box.size)

	var cpu = world.get_node_or_null("CPUController")
	check(cpu != null, "CPUController should exist")
	if cpu == null:
		return not has_failures()
	cpu.toggle_ai_a()
	await await_frames(2)

	check(ai.ai_enabled, "AIBehavior should be enabled")
	var snap = ai.capture_match_snapshot()
	check(snap != null and snap.self_fighter != null and snap.opponent != null,
		"AI should capture a match snapshot")
	if snap != null and snap.self_fighter != null:
		check(abs(float(snap.self_fighter.current_health) - float(p1.current_health)) < 0.001,
			"snapshot HP should match fighter HP, snapshot=%s fighter=%s" % [
				snap.self_fighter.current_health, p1.current_health])
		check(abs(float(snap.self_fighter.current_health) - 100.0) < 0.001,
			"snapshot HP should stay 100 after the healthbar is detached, got %s" % snap.self_fighter.current_health)
		check(str(snap.self_fighter.clip) != "",
			"snapshot should carry CombatClock clip identity")

	var saw_active_input: bool = false
	for _i in 120:
		if _has_active_ai_input(ai.get_ai_input()):
			saw_active_input = true
			break
		await await_frames(1)
	check(saw_active_input,
		"AI should still decide after the healthbar and AnimationPlayer are removed")

	# Keep the whiff far enough that st_mp can reach recovery without a hit
	# interrupting the clip. Clock and recovery still have to come from CombatClock.
	teleport_x(p2, 1100.0)
	await await_frames(2)

	Input.action_press("st_mp_p2")
	await await_frames(1)
	Input.action_release("st_mp_p2")

	var opponent_attacked: bool = await wait_until(
		func(): return p2.is_attacking and p2.attack_type == "st_mp", 20)
	check(opponent_attacked, "P2 st_mp should start so AI threat timing can be checked")

	var saw_recovery: bool = false
	var clock_advanced: bool = false
	var ai_reacted: bool = false
	var start_frame: float = -1.0
	var last_clip: String = ""
	var last_frame: float = -1.0
	var last_len: float = -1.0
	var last_attack: String = ""
	for _j in 60:
		await await_frames(1)
		var live = ai.capture_match_snapshot()
		if live != null and live.opponent != null and ai.frame_data != null:
			last_clip = live.opponent.clip
			last_frame = live.opponent.logic_frame
			last_len = live.opponent.length_logic_frames
			last_attack = live.opponent.attack_type
			if start_frame < 0.0:
				start_frame = last_frame
			elif last_frame > start_frame:
				clock_advanced = true
			var still_in_st_mp: bool = last_attack == "st_mp" or last_clip == "st_mp"
			if still_in_st_mp and ai.frame_data.get_recovery_frames_remaining(live.opponent) > 0:
				saw_recovery = true
		var decided: Dictionary = ai.get_ai_input()
		if decided.get("block_pressed", false) or _has_active_ai_input(decided):
			ai_reacted = true
		if saw_recovery and clock_advanced and ai_reacted:
			break

	check(clock_advanced,
		"CombatClock should keep advancing after AnimationPlayer is stopped (clip=%s frame=%.2f)" % [
			last_clip, last_frame])
	check(saw_recovery,
		"AI recovery timing should still read CombatClock after AnimationPlayer is disabled (clip=%s attack=%s frame=%.2f len=%.2f)" % [
			last_clip, last_attack, last_frame, last_len])
	check(ai_reacted,
		"AI should still produce a decision while the opponent attacks without AnimationPlayer")

	p1.current_health = 0.0
	if p1.has_method("sync_healthbar_display"):
		p1.sync_healthbar_display()
	ai._invalidate_cached_input()
	var ko_input: Dictionary = ai.get_ai_input()
	check(not _has_active_ai_input(ko_input),
		"AI should stop from fighter HP after the healthbar is detached")

	return not has_failures()


func _disable_animation_player(fighter: Node) -> void:
	var player: AnimationPlayer = fighter.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if player != null:
		player.stop()
		player.process_mode = Node.PROCESS_MODE_DISABLED


func _has_active_ai_input(input_data: Dictionary) -> bool:
	return input_data.get("input_dir", 0) != 0 \
		or input_data.get("jump_pressed", false) \
		or input_data.get("dash_pressed", false) \
		or input_data.get("backdash_pressed", false) \
		or input_data.get("st_lp_pressed", false) \
		or input_data.get("st_mp_pressed", false) \
		or input_data.get("st_hp_pressed", false) \
		or input_data.get("st_lk_pressed", false) \
		or input_data.get("st_mk_pressed", false) \
		or input_data.get("st_hk_pressed", false) \
		or input_data.get("throw_pressed", false) \
		or input_data.get("spm1_pressed", false) \
		or input_data.get("spm2_pressed", false) \
		or input_data.get("spm3_pressed", false) \
		or input_data.get("dp_pressed", false) \
		or input_data.get("super_pressed", false) \
		or input_data.get("block_pressed", false)
