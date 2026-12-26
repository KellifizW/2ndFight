class_name SpaceControl extends Node

enum Zone { FAR, MID, CLOSE, CORNER }

func get_current_zone(ai_player: AIFighterSnapshot, opponent: AIFighterSnapshot) -> Zone:
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)

	if is_in_corner(ai_player):
		return Zone.CORNER
	elif distance > 250:
		return Zone.FAR
	elif distance > 100:
		return Zone.MID
	else:
		return Zone.CLOSE

func is_in_corner(player: AIFighterSnapshot) -> bool:
	if player == null:
		return false
	var x = player.global_position.x
	return (x - player.arena_left < 150) or (player.arena_right - x < 150)

func get_ideal_distance(ai_id: String, opp_id: String) -> float:
	var ranges = {
		"DAV": 180.0,
		"DEN": 95.0
	}
	return ranges.get(ai_id, 120.0)

func should_escape_corner(player: AIFighterSnapshot) -> bool:
	if not is_in_corner(player):
		return false
	return player.is_on_floor() and not player.is_hit and not player.is_knockfly

func get_escape_action(player: AIFighterSnapshot, opponent: AIFighterSnapshot) -> String:
	if not should_escape_corner(player):
		return ""

	var distance = abs(player.global_position.x - opponent.global_position.x)

	if distance < 100:
		return "jump_forward"
	elif distance < 200:
		return "dash_forward"
	else:
		return "walk_forward"
