extends "res://tests/frame_tests/frame_test_case.gd"
## DEN fireball values come from the character JSON specials.
##
## History: scene-embedded smd_fireball once shadowed the .tres;
## slice 1 proved JSON carried every effective field, slice 2
## deleted the .tres files and MoveSet subclasses. The JSON entry
## is now the single source Wan (plugin) and AI both edit.

func run() -> bool:
	await await_frames(10)

	var ms = p2.move_set
	check(ms != null, "P2 MoveSet 節點不存在")
	if ms == null:
		return false

	var move = ms.get_move_data_for_character("fireball", "DEN")
	check(move != null, "DEN fireball 應該存在於 move_library")
	if move == null:
		return false

	check(move.name == "fireball", "DEN fireball move id 應為 fireball")
	check(abs(move.damage - 8.0) < 0.001, "DEN fireball 傷害應保持 8.0，實為 %s" % move.damage)
	check(abs(move.knockback - 30.0) < 0.001, "DEN fireball knockback 應保持 30.0，實為 %s" % move.knockback)
	check(move.hitstun == 18, "DEN fireball hitstun 應保持 18 邏輯幀，實為 %d" % move.hitstun)
	check(move.blockstun == 10, "DEN fireball blockstun 應保持 10 邏輯幀，實為 %d" % move.blockstun)
	check(move.duration == 0.0, "DEN fireball duration=0 應保留動畫長度 fallback")
	check(move.is_projectile, "DEN fireball 應維持 projectile 行為")
	check(move.sound_type == "FireballCallPlayer", "DEN fireball 音效節點名稱不可改變")

	var json = p2.get_character_json()
	check(json != null, "DEN character JSON 應可載入")
	if json != null:
		var entry: Dictionary = json.data.get("moves", {}).get("specials", {}).get("smd_fireball", {})
		check(entry.get("source_kind") == "json",
			"DEN fireball source_kind 應為 json，實為 %s" % entry.get("source_kind"))
		check(abs(float(entry.get("data", {}).get("damage", -1.0)) - 8.0) < 0.001,
			"DEN fireball JSON damage 應為 8.0")

	return not has_failures()
