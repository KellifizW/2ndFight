extends "res://tests/frame_tests/frame_test_case.gd"
## DAV spawnfire must follow JSON vfx_tracks after the .tscn value tracks
## were removed. fireballL turns ball emitting on at frame 0 and moves the
## emitter from (-30, 0) to (110, -40).

func run() -> bool:
	await await_frames(10)

	var ball: GPUParticles2D = p1.get_node_or_null("spawnfire/ball") as GPUParticles2D
	check(ball != null, "DAV 應有 spawnfire/ball")
	if ball == null:
		return not has_failures()

	check(ball.emitting == false, "idle 時 spawnfire/ball 不應 emitting，實為 %s" % str(ball.emitting))

	var data: CharacterJsonData = CharacterJsonData.load_for_character("DAV")
	check(data != null, "DAV JSON 應可載入")
	if data == null or p1.move_set == null:
		return not has_failures()

	var start_props: Dictionary = data.get_vfx_props_at_frame("fireballL", "spawnfire/ball", 0)
	check(bool(start_props.get("emitting", false)), "JSON fireballL 第 0 幀 ball 應 emitting")
	var start_pos: Array = start_props.get("position", []) as Array
	check(start_pos.size() >= 2 and int(start_pos[0]) == -30 and int(start_pos[1]) == 0,
		"JSON fireballL 第 0 幀 ball position 應為 [-30, 0]，實為 %s" % str(start_pos))

	p1.move_set.start_fireball_variant("fireballL")
	var emitting_started: bool = await wait_until(func(): return ball.emitting, 20)
	check(emitting_started, "fireballL 開始後 spawnfire/ball 應由 JSON 打開 emitting")
	if emitting_started:
		check(ball.position.distance_to(Vector2(-30, 0)) < 0.1 or ball.position.distance_to(Vector2(110, -40)) < 0.1,
			"fireballL 期間 ball position 應落在 JSON 關鍵幀，實為 %s" % str(ball.position))

	var emitting_stopped: bool = await wait_until(func(): return not ball.emitting, 120)
	check(emitting_stopped, "fireballL JSON 窗口結束後 spawnfire/ball 應停止 emitting")
	return not has_failures()
