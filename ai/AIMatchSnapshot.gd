class_name AIMatchSnapshot extends RefCounted
## One-frame match view for AI decisions: both fighters, projectiles, arena.

var self_fighter: AIFighterSnapshot = null
var opponent: AIFighterSnapshot = null
var projectiles: Array = []
var arena_left: float = 0.0
var arena_right: float = 1600.0
