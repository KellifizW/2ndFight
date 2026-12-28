extends "res://scripts/combat/projectiles/fireball.gd"
## Firen fireball — pure particle VFX, no sprite sheet.
##
## Yoga-Flame-style horizontal jet (Wan 2026-12-28 reference): the flame
## is an elongated, turbulent tongue, NOT a round ball. Narrow source at
## the head (+x, facing), particles stream backwards at high initial
## velocity with strong damping, shrinking and cooling white-yellow ->
## orange -> red -> transparent, so the tail tapers. Forked tongues
## (TongueTop/TongueBottom) angle out from offset emitters, HeadLick
## flickers forward off the front edge, and a grey Smoke layer
## (normal blend, local_coords = false) leaves a smoky halo behind.
## Particle texture is a procedural elongated ellipse
## (GradientTexture2D 160x48) defined in the scene — zero image assets.
##
## Layers (all GPUParticles2D):
##   Smoke        grey smoke halo, behind, left in world space
##   Glow         large soft elongated halo (additive)
##   TongueTop/Bottom  forked flame tongues (additive)
##   Core         main backward jet from the head (additive)
##   InnerCore    white-yellow bright centre (additive)
##   HeadLick     forward-flickering front edge (additive)
##   run          ember/flame trail left behind (local_coords = false)
##   hit/hitexp   impact burst (sparks + expanding tongues)
##
## Wan tuning: select FIREN_fireball root in the editor and adjust the
## exports below, or edit the ParticleProcessMaterial sub-resources in
## scenes/projectiles/FIREN_fireball.tscn directly. Gameplay data
## (damage 12 / speed 700) lives in data/json/firen.json, untouched here.

@export_group("Firen particle tuning")
## Main jet particle count / lifetime / head source radius.
@export var core_amount: int = 175
@export var core_lifetime: float = 0.3
@export var core_radius: float = 17.0
## Backward jet speed range (px/s); higher = longer flame.
@export var jet_speed_min: float = 150.0
@export var jet_speed_max: float = 260.0
## Forked tongue angle away from the jet axis, degrees.
@export var tongue_angle_deg: float = 23.0
@export var tongue_amount: int = 64
## Grey smoke halo particle count / lifetime.
@export var smoke_amount: int = 26
@export var smoke_lifetime: float = 0.75
## Trail left behind in world space.
@export var trail_amount: int = 70
@export var trail_lifetime: float = 0.4
@export var glow_amount: int = 30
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
			mat.initial_velocity_min = jet_speed_min
			mat.initial_velocity_max = jet_speed_max
	var slope := tan(deg_to_rad(tongue_angle_deg))
	for pair in [["TongueTop", -1.0], ["TongueBottom", 1.0]]:
		var tongue := get_node_or_null(pair[0]) as GPUParticles2D
		if tongue:
			tongue.amount = tongue_amount
			var tmat := tongue.process_material as ParticleProcessMaterial
			if tmat:
				tmat.direction = Vector3(-1.0, slope * pair[1], 0.0)
	var smoke := get_node_or_null("Smoke") as GPUParticles2D
	if smoke:
		smoke.amount = smoke_amount
		smoke.lifetime = smoke_lifetime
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
