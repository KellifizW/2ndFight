extends SceneTree
## AI-compat E1: pure-core AI-vs-AI long-run harness.
## Run: godot --headless --path . --script res://tests/ai_longrun_harness.gd
## Exit code 0 = no hard failures (anomaly candidates are
## reported, not fatal; E2 turns them into rules).


func _initialize() -> void:
	call_deferred("_main")


func _main() -> void:
	if not root.has_node("Debug"):
		var dbg: Node = load("res://scripts/core/DebugLogger.gd").new()
		dbg.name = "Debug"
		root.add_child(dbg)
	var driver: RefCounted = load("res://tests/ai_longrun_driver.gd").new()
	# Optional scaling for local timing checks, e.g.
	# -- --frames=600 --chars=DAV,DEN --seeds=11
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			driver.max_frames = int(arg.trim_prefix("--frames="))
		elif arg.begins_with("--chars="):
			driver.characters = arg.trim_prefix("--chars=").split(",")
		elif arg.begins_with("--seeds="):
			driver.seeds = []
			for part in arg.trim_prefix("--seeds=").split(","):
				driver.seeds.append(int(part))
	var result: Dictionary = driver.run_all()
	var total_frames: int = 0
	var kos: int = 0
	for m in result.matches:
		total_frames += int(m.frames)
		if int(m.ko_frame) >= 0:
			kos += 1
		print("AI_LONGRUN %s vs %s seed=%d frames=%d winner=%s hp=%.1f/%.1f hits=%d/%d anomalies=%d" % [
			m.matchup[0], m.matchup[1], m.seed, m.frames, m.winner,
			m.hp[0], m.hp[1], m.hits_landed[0], m.hits_landed[1],
			m.anomalies.size()])
		for anomaly in m.anomalies:
			print("  ANOMALY ", anomaly)
	print("AI_LONGRUN_SUMMARY matches=%d total_frames=%d kos=%d hard_failures=%d" % [
		result.matches.size(), total_frames, kos, result.hard_failures.size()])
	for failure in result.hard_failures:
		print("  HARD_FAILURE ", failure)
	quit(0 if result.hard_failures.is_empty() else 1)
