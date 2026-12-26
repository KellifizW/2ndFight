extends SceneTree
## Generate the DAV vs DEN golden trace twice and write it only if both runs match.
##
##   godot --headless --fixed-fps 120 --path . -s res://tests/frame_tests/generate_golden_trace.gd

const WORLD_SCENE := "res://scenes/gameplay/world.tscn"
const RECORDER_PATH := "res://tests/frame_tests/golden_trace_recorder.gd"
const OUT_PATH := "res://tests/golden_traces/dav_vs_den_core.json"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_ensure_autoloads()
	var first: Dictionary = await _capture_once()
	if first.is_empty():
		quit(1)
		return
	var second: Dictionary = await _capture_once()
	if second.is_empty():
		quit(1)
		return

	var recorder_script: Script = load(RECORDER_PATH)
	var probe = recorder_script.new()
	var mismatches: Array = probe.compare_traces(first, second)
	var coverage: Array = probe.coverage_failures(first)
	probe = null

	if not mismatches.is_empty():
		print("GOLDEN TRACE NONDETERMINISTIC")
		for item in mismatches:
			print("  ", item)
		quit(1)
		return
	if not coverage.is_empty():
		print("GOLDEN TRACE MISSING REQUIRED BEATS")
		for item in coverage:
			print("  ", item)
		quit(1)
		return

	var abs_dir: String = ProjectSettings.globalize_path("res://tests/golden_traces")
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var file: FileAccess = FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if file == null:
		print("ERROR: cannot write %s" % OUT_PATH)
		quit(1)
		return
	file.store_string(JSON.stringify(first, "\t") + "\n")
	file.close()
	print("GOLDEN TRACE OK frames=%d wrote %s" % [int(first.get("frame_count", 0)), OUT_PATH])
	quit(0)


func _capture_once() -> Dictionary:
	Engine.time_scale = 1.0
	var world = await _spawn_world()
	if world == null:
		return {}
	var script: Script = load(RECORDER_PATH)
	var recorder = script.new()
	recorder.world = world
	recorder.p1 = world.player_a
	recorder.p2 = world.player_b
	var trace: Dictionary = await recorder.capture_trace()
	if recorder.scenario_error != "":
		print("SCENARIO ERROR: %s" % recorder.scenario_error)
		await _free_world(world)
		_release_all_inputs()
		return {}
	await _free_world(world)
	_release_all_inputs()
	return trace


func _spawn_world() -> Node:
	var ps: PackedScene = load(WORLD_SCENE)
	if ps == null:
		print("ERROR: cannot load %s" % WORLD_SCENE)
		return null
	var world = ps.instantiate()
	if root.has_node("SelectedCharacters"):
		var sc = root.get_node("SelectedCharacters")
		sc.p1_character = load("res://characters/DAV.character.tres")
		sc.p2_character = load("res://characters/DEN.character.tres")
	root.add_child(world)
	current_scene = world
	await physics_frame
	if world.get("player_a") == null or world.get("player_b") == null:
		print("ERROR: players not spawned")
		await _free_world(world)
		return null
	return world


func _free_world(world: Node) -> void:
	if is_instance_valid(world):
		current_scene = null
		world.queue_free()
		await physics_frame
		await physics_frame


func _ensure_autoloads() -> void:
	if not root.has_node("SelectedCharacters"):
		var sc = load("res://characters/CharacterSelectData.gd").new()
		sc.name = "SelectedCharacters"
		root.add_child(sc)
	if not root.has_node("Debug"):
		var dbg = load("res://scripts/core/DebugLogger.gd").new()
		dbg.name = "Debug"
		root.add_child(dbg)


func _release_all_inputs() -> void:
	for action in InputMap.get_actions():
		Input.action_release(action)
