extends SceneTree
## AI-compat D3: generate the throw/block/air-attack golden trace twice
## (pure core, no scene tree) and write it only if both runs
## match exactly and coverage/sanity passes.
##
##   godot --headless --path . -s res://tests/generate_throw_block_air_trace.gd

const DRIVER_PATH := "res://tests/pure_throw_block_air_trace_driver.gd"
const OUT_PATH := "res://tests/golden_traces/throw_block_air_core.json"


func _initialize() -> void:
	_ensure_autoloads()
	var first = load(DRIVER_PATH).new()
	var r1: Dictionary = first.run()
	if r1.scenario_error != "":
		print("SCENARIO ERROR: ", r1.scenario_error)
		quit(1)
		return
	var second = load(DRIVER_PATH).new()
	var r2: Dictionary = second.run()
	if r2.scenario_error != "":
		print("SCENARIO ERROR (2nd): ", r2.scenario_error)
		quit(1)
		return
	if JSON.stringify(r1.rows) != JSON.stringify(r2.rows):
		print("THROW/BLOCK/AIR TRACE NONDETERMINISTIC frames=%d/%d" % [r1.frames, r2.frames])
		quit(1)
		return
	if not r1.coverage.is_empty():
		print("THROW/BLOCK/AIR TRACE COVERAGE/SANITY FAILED")
		for item in r1.coverage:
			print("  ", item)
		quit(1)
		return
	var trace: Dictionary = first.trace_dict()
	var file: FileAccess = FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if file == null:
		print("ERROR: cannot write ", OUT_PATH)
		quit(1)
		return
	file.store_string(JSON.stringify(trace, "\t") + "\n")
	file.close()
	var last: Dictionary = r1.rows[r1.rows.size() - 1]
	print("THROW/BLOCK/AIR TRACE OK frames=%d wrote %s final_hp p1=%s p2=%s" % [
		int(r1.frames), OUT_PATH, str(last["p1"]["hp"]), str(last["p2"]["hp"])])
	quit(0)


func _ensure_autoloads() -> void:
	if not root.has_node("Debug"):
		var dbg = load("res://scripts/core/DebugLogger.gd").new()
		dbg.name = "Debug"
		root.add_child(dbg)
