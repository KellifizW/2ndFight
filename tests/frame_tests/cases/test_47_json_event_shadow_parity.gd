extends "res://tests/frame_tests/frame_test_case.gd"
## Stage 3 priority 3a: JSON event shadow schedule must match the live
## AnimationPlayer method tracks. The shadow dispatcher only records;
## method tracks still drive gameplay in this slice.

func run() -> bool:
	await await_frames(10)
	teleport_x(p1, 400.0)
	teleport_x(p2, 1000.0)
	await await_frames(5)
	p1.shadow_json_events.clear()
	p1.actual_method_events.clear()

	# DAV st_lp: cancel window opens at logic frame 3, closes at 6.
	await tap("st_lp")
	await wait_until(func(): return p1.is_attacking, 60)
	await wait_until(func(): return not p1.is_attacking, 180)
	await await_frames(10)

	var shadow_methods: Array = []
	for ev: Dictionary in p1.shadow_json_events:
		if ev.get("anim", "") == "st_lp":
			shadow_methods.append(ev.get("method", ""))
	var actual_methods: Array = []
	for ev: Dictionary in p1.actual_method_events:
		if ev.get("anim", "") == "st_lp":
			actual_methods.append(ev.get("method", ""))
	print("      shadow debug: polls=%d last_anim=%s last_frame=%.2f shadow_all=%s actual_all=%s" % [p1.shadow_debug_polls, p1.shadow_debug_last_anim, p1.shadow_debug_last_frame, str(p1.shadow_json_events), str(p1.actual_method_events)])
	check(shadow_methods == ["_open_cancel_window", "_close_cancel_window"],
		"影子調度 st_lp 事件應為 open/close，實為 %s debug polls=%d last=%s/%.2f shadow=%s actual=%s" % [str(shadow_methods), p1.shadow_debug_polls, p1.shadow_debug_last_anim, p1.shadow_debug_last_frame, str(p1.shadow_json_events), str(p1.actual_method_events)])
	check(actual_methods == shadow_methods,
		"實際 method track 事件應與影子一致，實際 %s 影子 %s" % [str(actual_methods), str(shadow_methods)])

	# Shadow timing: open/close physics frames within 4 of actual.
	var shadow_frames: Array = []
	for ev: Dictionary in p1.shadow_json_events:
		if ev.get("anim", "") == "st_lp":
			shadow_frames.append(int(ev.get("physics_frame", -999)))
	var actual_frames: Array = []
	for ev: Dictionary in p1.actual_method_events:
		if ev.get("anim", "") == "st_lp":
			actual_frames.append(int(ev.get("physics_frame", -999)))
	if shadow_frames.size() == actual_frames.size():
		for i in shadow_frames.size():
			check(abs(shadow_frames[i] - actual_frames[i]) <= 4,
				"影子事件 %d 時機應貼近實際（影子 %d 實際 %d）" % [i, shadow_frames[i], actual_frames[i]])

	return not has_failures()
