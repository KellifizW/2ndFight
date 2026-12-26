extends "res://tests/frame_tests/frame_test_case.gd"
## Sound playback must come from character JSON, not scene stream bindings.
##
## Character .tscn AudioStreamPlayer nodes no longer carry stream / volume /
## pitch. After spawn, JSON fills those players. If a live stream is cleared,
## the next play() must restore the JSON stream and start playback. That
## restore fails when playback still trusts the scene node alone.

func run() -> bool:
	await await_frames(10)

	var data: CharacterJsonData = CharacterJsonData.load_for_character("DAV")
	check(data != null, "DAV JSON 應可載入")
	if data == null:
		return not has_failures()

	_check_spawned_streams(p1, data, "DAV")
	_check_play_restores_json_stream(p1, data, "LWhooshSoundPlayer", "st_lp")
	_check_special_sound_from_json(p1, data)
	return not has_failures()


func _check_spawned_streams(fighter: Node, data: CharacterJsonData, char_id: String) -> void:
	var sounds: Dictionary = data.get_sounds()
	check(sounds.size() > 0, "%s JSON 應有音效" % char_id)
	for sound_name_var: Variant in sounds.keys():
		var sound_name: String = str(sound_name_var)
		var player: AudioStreamPlayer = fighter.get_node_or_null(sound_name) as AudioStreamPlayer
		check(player != null, "%s 應有 JSON 音效節點 %s" % [char_id, sound_name])
		if player == null:
			continue
		var expected_path: String = data.get_sound_stream_path(sound_name)
		var live_path: String = ""
		if player.stream != null:
			live_path = player.stream.resource_path
		check(live_path == expected_path,
			"%s %s stream 應為 JSON %s，實為 %s" % [char_id, sound_name, expected_path, live_path])
		var cfg: Dictionary = data.get_sound_config(sound_name)
		var expected_volume: float = float(cfg.get("volume_db", 0.0))
		var expected_pitch: float = float(cfg.get("pitch_scale", 1.0))
		check(abs(player.volume_db - expected_volume) < 0.001,
			"%s %s volume_db 應為 JSON %s，實為 %s" % [char_id, sound_name, str(expected_volume), str(player.volume_db)])
		check(abs(player.pitch_scale - expected_pitch) < 0.001,
			"%s %s pitch_scale 應為 JSON %s，實為 %s" % [char_id, sound_name, str(expected_pitch), str(player.pitch_scale)])


func _check_play_restores_json_stream(fighter: Node, data: CharacterJsonData, sound_name: String, attack_type: String) -> void:
	var player: AudioStreamPlayer = fighter.get_node_or_null(sound_name) as AudioStreamPlayer
	check(player != null, "播放前應有 %s" % sound_name)
	if player == null:
		return
	player.stop()
	player.stream = null
	var played: bool = AttackSoundResolver.play_whoosh_sound(fighter, attack_type)
	check(played, "清掉場景 stream 後，JSON 仍應能播放 %s" % sound_name)
	var live_path: String = ""
	if player.stream != null:
		live_path = player.stream.resource_path
	var expected_path: String = data.get_sound_stream_path(sound_name)
	check(live_path == expected_path,
		"play() 後 %s stream 應回到 JSON %s，實為 %s" % [sound_name, expected_path, live_path])
	check(player.playing, "JSON 驅動的 %s 應正在播放" % sound_name)


func _check_special_sound_from_json(fighter: Node, data: CharacterJsonData) -> void:
	var player: AudioStreamPlayer = fighter.get_node_or_null("FireballCallPlayer") as AudioStreamPlayer
	check(player != null, "DAV 應有 FireballCallPlayer")
	if player == null or fighter.move_set == null:
		return
	player.stop()
	player.stream = null
	fighter.move_set.start_fireball_variant("fireballL")
	var live_path: String = ""
	if player.stream != null:
		live_path = player.stream.resource_path
	var expected_path: String = data.get_sound_stream_path("FireballCallPlayer")
	check(live_path == expected_path,
		"特殊招式應從 JSON 恢復 FireballCallPlayer stream %s，實為 %s" % [expected_path, live_path])
	check(player.playing, "特殊招式應播放 JSON FireballCallPlayer")
