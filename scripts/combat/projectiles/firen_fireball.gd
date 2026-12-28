extends "res://scripts/combat/projectiles/fireball.gd"
## Firen fireball — pure particle VFX, no sprite sheet.
##
## Visual structure (all GPUParticles2D, additive, procedural radial
## gradient particle texture defined in the scene — no image assets):
##   Glow      large soft halo particles
##   Core      main flame body, white-yellow -> orange -> red
##   InnerCore bright small centre
##   run       ember trail left behind (local_coords = false)
##   hit       fast spark burst on impact
##   hitexp    slow expanding flame burst on impact
##
## Wan tuning: select FIREN_fireball root in the editor and adjust the
## exports below, or edit the ParticleProcessMaterial sub-resources in
## scenes/projectiles/FIREN_fireball.tscn directly.

@export_group("Firen particle tuning")
@export var core_amount: int = 110
@export var core_lifetime: float = 0.38
@export var core_radius: float = 20.0
@export var trail_amount: int = 140
@export var trail_lifetime: float = 0.55
@export var glow_amount: int = 36
@export var burst_amount: int = 70


func _ready() -> void:
	_apply_particle_tuning()
	super._ready()


func _apply_particle_tuning() -> void:
	var core := get_node_or_null("Core") as GPUParticles2D
	if core:
		core.amount = core_amount
		core.lifetime = core_lifetime
		var mat := core.process_material as ParticleProcessMaterial
		if mat:
			mat.emission_sphere_radius = core_radius
	var trail := get_node_or_null("run") as GPUParticles2D
	if trail:
		trail.amount = trail_amount
		trail.lifetime = trail_lifetime
	var glow := get_node_or_null("Glow") as GPUParticles2D
	if glow:
		glow.amount = glow_amount
	var burst := get_node_or_null("hit") as GPUParticles2D
	if burst:
		burst.amount = burst_amount
