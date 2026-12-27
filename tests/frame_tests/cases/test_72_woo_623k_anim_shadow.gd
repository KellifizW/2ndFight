extends "res://tests/frame_tests/frame_test_case.gd"
## AI-compat C2 (WOO): 623K display pose follows the pure
## snapshot exactly, AnimationTree inactive. 623K is the move
## Wan tunes by hand (chroma sheet, body offset, 42f total),
## so its anim identity/frame agreement is locked separately.
## C1 baseline: 99.4% name match, pairs 623K->Walk x1 and
## Walk->623K x2 (tree travel phase).

func case_characters() -> Array:
	return ["res://characters/WOO.character.tres",
		"res://characters/DEN.character.tres"]


func run() -> bool:
	await await_frames(10)
	var shadow: Node = world.enable_shadow_compare()
	check(shadow != null, "shadow compare should enable")
	teleport_x(p1, 400.0)
	teleport_x(p2, 1200.0)
	await await_frames(4)
	shadow.segment = "woo_623k"
	shadow.resync()
	shadow.clear_divergences()
	p1.move_set.start_623K()
	await await_frames(240)
	var a: Dictionary = shadow.anim_shadow_summary()
	var rate: float = 100.0 * float(a.name_match) / maxf(1.0, float(a.frames))
	print("  ANIM woo_623k frames=%d name_match=%d (%.1f%%) clip_match=%d max_nonloop_diff=%d hist=%s pairs=%s" % [
		a.frames, a.name_match, rate, a.clip_match,
		a.frame_max_diff_nonloop, str(a.frame_diff_hist), str(a.mismatch_pairs)])
	check(int(a.frames) > 0, "623K compared no anim frames")
	check(not p1.has_node("AnimationTree") and not p2.has_node("AnimationTree")
		and not p1.has_node("AnimationPlayer") and not p2.has_node("AnimationPlayer"),
		"C2: AnimationTree must stay inactive")
	check(int(a.name_match) == int(a.frames),
		"623K anim name match %d/%d pairs=%s" % [
			int(a.name_match), int(a.frames), str(a.mismatch_pairs)])
	check(int(a.clip_match) == int(a.frames),
		"623K anim clip match %d/%d" % [int(a.clip_match), int(a.frames)])
	check(int(a.frame_max_diff) == 0,
		"623K anim frame max diff %d hist=%s" % [
			int(a.frame_max_diff), str(a.frame_diff_hist)])
	check(int(a.get("box_pose_mismatches", -1)) == 0,
		"623K box pose mismatches %s first=%s" % [
			str(a.get("box_pose_mismatches", -1)),
			str(a.get("box_pose_first", ""))])
	check(p1.display_anim_name == "Walk" and p1.display_anim_clip == "idle",
		"display pose should settle Walk/idle, got %s/%s" % [
			p1.display_anim_name, p1.display_anim_clip])
	# Snapshot fields themselves: after the move, pure pose is
	# back to Walk/idle and readable without the scene tree.
	var snap: PureFighterSnapshot = shadow.sim.fighters[0].snap
	check(snap.anim_name == "Walk" and snap.anim_clip == "idle",
		"pure pose should settle Walk/idle, got %s/%s" % [snap.anim_name, snap.anim_clip])
	return not has_failures()
