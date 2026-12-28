extends "res://tests/frame_tests/frame_test_case.gd"
## Firen 角色模版（TODO 佔位，見 docs/FIREN_TEMPLATE.md）：
## - CharacterSelect 有第 4 格 Firen（頭像 + 立繪 + 名字）
## - Firen 可入對戰：spawn、行走、普通技命中、fireball 生成唔 crash
## - 純核心 AI-vs-AI 短跑（Firen 鏡像）無 hard failure
## 招式幀數據/sprite 暫時複製 WOO，呢個測試只驗模版接駁，唔驗平衡。

func case_characters() -> Array:
	return ["res://characters/FIREN.character.tres",
		"res://characters/DAV.character.tres"]


func run() -> bool:
	await await_frames(10)

	check(p1.character_id == "FIREN", "P1 應為 FIREN，實為 %s" % p1.character_id)
	check(p1.character_data.display_name == "Firen",
		"Firen display_name 應為 Firen，實為 %s" % p1.character_data.display_name)

	# ── 1. CharacterSelect：第 4 格 + 立繪 + 名字 ─────────────────────
	var select_scene: PackedScene = load("res://scenes/ui/CharacterSelect.tscn")
	check(select_scene != null, "CharacterSelect.tscn 應可載入")
	if select_scene != null:
		var select = select_scene.instantiate()
		world.add_child(select)
		await await_frames(2)
		check(select.characters.size() == 4,
			"選角應有 4 個角色，實為 %d" % select.characters.size())
		if select.characters.size() == 4:
			var firen = select.characters[3]
			check(firen.short_id == "FIREN",
				"第 4 格應為 FIREN，實為 %s" % firen.short_id)
			check(firen.portrait != null, "Firen 格仔頭像不應為 null")
			check(firen.large_portrait != null, "Firen 立繪不應為 null")
			check(select.grid_buttons.size() == 4,
				"選角格仔應有 4 個，實為 %d" % select.grid_buttons.size())
			if select.grid_buttons.size() == 4:
				check(select.grid_buttons[3].texture_normal == firen.portrait,
					"Btn3 應顯示 Firen 頭像")
			select.p1_selected = 3
			select._update_ui()
			check(select.p1_name.text == "Firen",
				"P1 預覽名字應為 Firen，實為 %s" % select.p1_name.text)
			check(select.p1_large.texture == firen.large_portrait,
				"P1 預覽應顯示 Firen 立繪")
		select.set_process(false)
		select.queue_free()
		await await_frames(2)

	# ── 2. JSON / MoveSet 註冊（佔位招式複製 WOO）─────────────────────
	var json = p1.get_character_json()
	check(json != null, "Firen character JSON 應可載入 (data/json/firen.json)")
	if json != null:
		check(json.character_id == "FIREN",
			"firen.json character_id 應為 FIREN，實為 %s" % json.character_id)
		check(json.get_animation_names().size() >= 40,
			"Firen 動畫數應 >= 40，實為 %d" % json.get_animation_names().size())
	var ms = p1.move_set
	check(ms != null, "P1 MoveSet 節點不存在")
	if ms == null:
		return false
	for move_name in ["214K", "623K", "fireball"]:
		check(ms.get_move_data_for_character(move_name, "FIREN") != null,
			"Firen %s 應該存在於 move_library" % move_name)

	# ── 3. 行走 + 普通技命中 ─────────────────────────────────────────
	var x0: float = px(p1)
	await hold("move_right", 24)
	check(px(p1) - x0 >= 60.0, "Firen 向右行位移應 >= 60px，實為 %.1f" % (px(p1) - x0))
	teleport_x(p1, 550.0)
	teleport_x(p2, 680.0)
	await await_frames(5)
	Input.action_press("st_mp")
	await await_frames(1)
	Input.action_release("st_mp")
	var check_damaged := func() -> bool:
		return p2.healthbar != null and p2.healthbar.current_health < 100.0
	var damaged: bool = await wait_until(check_damaged, 300)
	check(damaged, "Firen st_mp 應打中 P2 造成傷害")
	var check_recovered := func() -> bool:
		return p2.hitstun_frames == 0
	await wait_until(check_recovered, 900)

	# ── 4. Fireball 生成（投射物場景暫用 WOO 佔位）────────────────────
	teleport_x(p1, 400.0)
	teleport_x(p2, 1100.0)
	await await_frames(5)
	var preloader = world.get_node_or_null("ResourcePreloader")
	check(preloader != null and preloader.has_fireball("FIREN"),
		"ResourcePreloader.has_fireball('FIREN') 應為 true")
	ms.start_fireball()
	var check_spawned := func() -> bool:
		return p1.active_fireball != null and is_instance_valid(p1.active_fireball)
	var spawned: bool = await wait_until(check_spawned, 180)
	check(spawned, "Firen fireball 應該生成投射物")
	if spawned:
		check(p1.active_fireball.owner_character_id == "FIREN",
			"投射物 owner_character_id 應為 FIREN，實為 %s"
			% p1.active_fireball.owner_character_id)

	# ── 5. 純核心 AI-vs-AI 短跑：無 hard failure ─────────────────────
	var driver: RefCounted = load("res://tests/ai_longrun_driver.gd").new()
	driver.characters = ["FIREN"]
	driver.seeds = [11]
	driver.max_frames = 3600
	var result: Dictionary = driver.run_all()
	check(result.hard_failures.is_empty(),
		"Firen AI long run hard failures: %s" % str(result.hard_failures))
	if result.matches.size() == 1:
		var m: Dictionary = result.matches[0]
		check(float(m.hp[0]) < 100.0 or float(m.hp[1]) < 100.0,
			"Firen 鏡像 AI 對打應造成傷害 (hp %.1f/%.1f)" % [m.hp[0], m.hp[1]])

	return not has_failures()
