extends "res://tests/frame_tests/frame_test_case.gd"
## Firen fireball（專屬投射物場景 + 建議數據，等 Wan 調）：
## - firen.json smd_fireball：damage 12 / speed 700 / hitstun 26 /
##   blockstun 16 / knockback 100（比 WOO 10/800/24/14/80 重但慢；
##   DAV 6、DEN 8）。出招動畫暫佔位立繪（48 邏輯幀、第 16 幀生成）。
## - ResourcePreloader 提供 FIREN_fireball.tscn（唔再借 WOO 場景）。
## - 發射 → 飛行 → 命中扣 12 血；同 DAV 火球相殺，雙方唔扣血。

func case_characters() -> Array:
	return ["res://characters/FIREN.character.tres",
		"res://characters/DAV.character.tres"]


func run() -> bool:
	await await_frames(10)
	check(p1.character_id == "FIREN", "P1 應為 FIREN，實為 %s" % p1.character_id)

	# ── 1. 數據（JSON 唯一真相）──────────────────────────────────────
	var ms = p1.move_set
	check(ms != null, "P1 MoveSet 節點不存在")
	if ms == null:
		return false
	var move = ms.get_move_data_for_character("fireball", "FIREN")
	check(move != null, "Firen fireball 應該存在於 move_library")
	if move == null:
		return false
	check(abs(move.damage - 12.0) < 0.001, "Firen fireball 傷害應為 12.0，實為 %s" % move.damage)
	check(abs(move.projectile_speed - 700.0) < 0.001,
		"Firen fireball 速度應為 700.0，實為 %s" % move.projectile_speed)
	check(move.hitstun == 26, "Firen fireball hitstun 應為 26，實為 %d" % move.hitstun)
	check(move.blockstun == 16, "Firen fireball blockstun 應為 16，實為 %d" % move.blockstun)
	check(abs(move.knockback - 100.0) < 0.001,
		"Firen fireball knockback 應為 100.0，實為 %s" % move.knockback)
	check(move.is_projectile, "Firen fireball 應維持 projectile 行為")

	var preloader = world.get_node_or_null("ResourcePreloader")
	check(preloader != null, "World 應建立 ResourcePreloader")
	if preloader != null:
		var scene = preloader.get_fireball_scene("FIREN")
		check(scene != null and str(scene.resource_path).ends_with(
			"scenes/projectiles/FIREN_fireball.tscn"),
			"Firen 投射物場景應為 FIREN_fireball.tscn，實為 %s"
			% (scene.resource_path if scene != null else "null"))

	# ── 2. 發射 + 飛行 + 命中扣血 ────────────────────────────────────
	teleport_x(p1, 400.0)
	teleport_x(p2, 1000.0)
	await await_frames(5)
	ms.start_fireball()
	var spawned: bool = await wait_until(
		func() -> bool:
			return p1.active_fireball != null and is_instance_valid(p1.active_fireball),
		180)
	check(spawned, "Firen fireball 應該生成投射物")
	if not spawned:
		return false
	var fb = p1.active_fireball
	check(fb.scene_file_path.ends_with("FIREN_fireball.tscn"),
		"生成的投射物應為 FIREN_fireball.tscn，實為 %s" % fb.scene_file_path)
	check(fb.owner_character_id == "FIREN",
		"投射物 owner_character_id 應為 FIREN，實為 %s" % fb.owner_character_id)
	check(abs(fb.speed - 700.0) < 0.001, "投射物速度應為 700，實為 %s" % fb.speed)
	# Pure-particle VFX: no sprite sheet, no AnimationPlayer.
	check(fb.sprite == null, "Firen 火球應無 Sprite2D（純粒子）")
	check(fb.animation_player == null, "Firen 火球應無 AnimationPlayer（純粒子）")
	for node_name in ["Smoke", "HeadSmokeBack", "Glow",
			"Core", "InnerCore", "Sparks",
			"HeadSmokeFront", "run", "hit", "hitexp", "hitsmoke"]:
		var pn = fb.get_node_or_null(node_name)
		check(pn is GPUParticles2D, "應有 GPUParticles2D 節點 %s" % node_name)
	var core = fb.get_node_or_null("Core")
	if core:
		check(core.emitting, "Core 粒子飛行中應 emitting")
		check(core.texture is GradientTexture2D,
			"粒子貼圖應為程序化 GradientTexture2D，唔係圖片資產")
		# Wan 2026-12-28: round head — round dot texture, no
		# elongated tongue streaks flattening the silhouette.
		check(core.texture.width == core.texture.height,
			"Core 粒子貼圖應為圓形（%dx%d）" % [core.texture.width, core.texture.height])
		var cmat = core.process_material as ParticleProcessMaterial
		check(cmat != null and cmat.direction.x < -0.9 and cmat.spread <= 20.0,
			"Core 應係窄錐向後噴射（dir=%s spread=%.0f）" % [cmat.direction, cmat.spread])
	var smoke = fb.get_node_or_null("Smoke")
	if smoke:
		check(not smoke.local_coords, "Smoke 應留喺世界座標（local_coords=false）")
	# Skill-retuned layers: shader-mesh head (not particles), smoke
	# wrapping the head, world-space sparks, impact smoke one-shot.
	var head = fb.get_node_or_null("Head")
	check(head is Polygon2D and head.material is ShaderMaterial,
		"Head 應為 shader mesh（Polygon2D + ShaderMaterial）")
	var black_tail = fb.get_node_or_null("BlackTail")
	check(black_tail is Polygon2D and black_tail.material is ShaderMaterial,
		"BlackTail 應為 shader mesh（黑煙尾 + erosion 孔洞）")
	# Wan 2026-12-28: black tail invisible in game — stage bg
	# TextureRect is z_index=-1, so no VFX layer may sit at/below it.
	for child in fb.get_children():
		if child is CanvasItem:
			check(child.z_index > -1,
				"%s z_index 應高過舞台背景 (-1)，實為 %d" % [child.name, child.z_index])
	if head and black_tail:
		check(black_tail.z_index < head.z_index, "BlackTail 應喺 Head 後面")
		# True circle: square quad, uniform scale (no Y stretch),
		# solid head alpha near 1 (Wan: head not too transparent).
		check(head.scale.x == head.scale.y,
			"Head 應等比 scale 保持圓形，實為 %s" % head.scale)
		var hmat = head.material as ShaderMaterial
		check(hmat.get_shader_parameter("max_alpha") >= 0.95,
			"Head max_alpha 應近 1 實淨，實為 %s" % hmat.get_shader_parameter("max_alpha"))
		check(hmat.get_shader_parameter("quad_size").x == hmat.get_shader_parameter("quad_size").y,
			"Head quad 應正方形，實為 %s" % hmat.get_shader_parameter("quad_size"))
	var sparks = fb.get_node_or_null("Sparks")
	if sparks:
		check(not sparks.local_coords, "Sparks 應留喺世界座標（local_coords=false）")
	var run_trail = fb.get_node_or_null("run")
	if run_trail:
		check(not run_trail.local_coords, "run 拖尾應 local_coords=false")
	var hitsmoke = fb.get_node_or_null("hitsmoke")
	if hitsmoke:
		check(hitsmoke.one_shot and not hitsmoke.emitting,
			"hitsmoke 應 one_shot 且初始 emitting=false")
	# Silent-failure audit: generous visibility_rect on every
	# emitter, no amount_ratio tiering, no turbulence (Web cost),
	# colour ramps end at alpha 0, emission shape never point.
	for child in fb.get_children():
		if child is GPUParticles2D:
			check(child.visibility_rect.size.x >= 600.0
				and child.visibility_rect.size.y >= 360.0,
				"%s visibility_rect 應夠大防 culling，實為 %s"
				% [child.name, child.visibility_rect])
			check(abs(child.amount_ratio - 1.0) < 0.001,
				"%s 唔應用 amount_ratio 調效能" % child.name)
			var pm = child.process_material as ParticleProcessMaterial
			if pm:
				check(pm.emission_shape != ParticleProcessMaterial.EMISSION_SHAPE_POINT,
					"%s emission shape 唔應係 point" % child.name)
				check(not pm.turbulence_enabled,
					"%s 唔應開 turbulence（Web/Compatibility 成本）" % child.name)
				var ramp = pm.color_ramp
				if ramp and ramp.gradient:
					var cols = ramp.gradient.colors
					check(cols.size() > 0 and cols[cols.size() - 1].a < 0.001,
						"%s 顏色 ramp 結尾 alpha 應為 0" % child.name)
	var x0: float = fb.global_position.x
	await await_frames(20)
	if is_instance_valid(fb):
		check(fb.global_position.x > x0 + 40.0,
			"火球應向右飛行（%.1f -> %.1f）" % [x0, fb.global_position.x])

	var landed: bool = await wait_until(
		func() -> bool: return p2.current_health < 100.0, 600)
	check(landed, "Firen 火球應打中 P2，hp=%.1f" % p2.current_health)
	check(abs(p2.current_health - 88.0) < 0.001,
		"命中應扣 12 血（100 -> 88），實為 %.1f" % p2.current_health)

	# ── 3. 相殺：Firen vs DAV 火球 ───────────────────────────────────
	await wait_until(
		func() -> bool:
			return not p1.move_set.is_spmove and not p2.move_set.is_spmove \
				and p1.active_fireball == null and p2.active_fireball == null \
				and p1.hitstun_frames == 0 and p2.hitstun_frames == 0,
		600)
	teleport_x(p1, 500.0)
	teleport_x(p2, 1100.0)
	await await_frames(5)
	var hp1: float = p1.current_health
	var hp2: float = p2.current_health
	print("[test_81] pre-clash p1 spmove=%s fb=%s hp=%.1f | p2 spmove=%s fb=%s hp=%.1f hitstun=%s" % [
		p1.move_set.is_spmove, p1.active_fireball, hp1,
		p2.move_set.is_spmove, p2.active_fireball, hp2, p2.hitstun_frames])
	p1.move_set.start_fireball()
	p2.move_set.start_fireball()
	print("[test_81] post-start p1 spmove=%s p2 spmove=%s" % [
		p1.move_set.is_spmove, p2.move_set.is_spmove])
	var both: bool = await wait_until(
		func() -> bool:
			return p1.active_fireball != null and is_instance_valid(p1.active_fireball) \
				and p2.active_fireball != null and is_instance_valid(p2.active_fireball),
		180)
	check(both, "相殺測試：兩邊火球都應生成")
	if not both:
		return false
	var fb1 = p1.active_fireball
	var fb2 = p2.active_fireball
	var clashed: bool = false
	for i in 600:
		await await_frames(1)
		if not is_instance_valid(fb1) or not is_instance_valid(fb2):
			clashed = true
			break
		if not fb1.is_active and not fb2.is_active:
			clashed = true
			break
		if p1.current_health < hp1 or p2.current_health < hp2:
			break
		if fb1.global_position.x > fb2.global_position.x + 40.0:
			break
	check(clashed, "Firen 同 DAV 火球應相殺（雙方 inactive）")
	await await_frames(120)
	check(p1.current_health == hp1 and p2.current_health == hp2,
		"相殺唔應扣血，hp %.1f/%.1f（之前 %.1f/%.1f）"
		% [p1.current_health, p2.current_health, hp1, hp2])

	return not has_failures()
