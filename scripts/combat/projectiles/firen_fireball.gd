extends "res://scripts/combat/projectiles/fireball.gd"
## Firen fireball — pure particle + shader VFX, no sprite sheet.
##
## Round head + black smoke tail (Wan 2026-12-28 uploaded
## reference: white-yellow spherical head, orange textured rim,
## solid near-black tapered tail with erosion holes + embers,
## orange glow halo; reference faces left, root scale.x flips
## the whole effect for facing),
## retuned with the godot_particles + scenario_godot_vfx skills:
## an effect is layers of small systems and the head is NOT
## particles — Head is a Polygon2D shader mesh
## (assets/shaders/firen_fire_head.gdshader: scrolling FBM noise
## erosion, heat ramp white-yellow core -> orange -> deep red,
## forked tail), so the head stays round and tall with turbulent
## texture instead of a flat smooth jet. Particle layers use
## firen_erode_add/mix shaders (fx_erode 2D adaptation) so puffs
## erode instead of reading as smooth ellipses. Grey smoke wraps
## the head (HeadSmokeBack/Front, alpha blend) while fire layers
## are additive; Smoke/run/Sparks use local_coords = false so the
## trail stays in world space. No turbulence (expensive on
## Web/GL Compatibility): churn comes from angular velocity,
## radial accel, damping and shader scroll. No sub-emitters or
## particle trails (unsupported in Compatibility).
##
## Z-order (Wan 2026-12-28: black tail invisible in game): the
## stage background TextureRect in world.tscn is z_index = -1, so
## every flight layer here is z_index >= 1 (Smoke 1 .. hit 9);
## negative z put Smoke/BlackTail/Glow behind the stage art.
##
## Layers:
##   BlackTail        shader-mesh charcoal tail, orange rim (alpha)
##   Smoke            world-space black smoke trail (alpha)
##   HeadSmokeBack    big grey puffs wrapping the head, behind
##   Glow             soft elongated halo (additive)
##   TongueTop/Bottom forked flame tongues (additive, eroded)
##   Core             main backward jet (additive, eroded)
##   Head             shader-mesh flame head (additive)
##   InnerCore        white-yellow bright centre (additive, eroded)
##   HeadLick         forward-flickering front edge (additive, eroded)
##   Sparks           falling embers left in world space (additive)
##   HeadSmokeFront   faint smoke wisps in front of the head
##   run              flame trail left behind (local_coords = false)
##   hit/hitexp       impact burst (sparks + expanding tongues)
##   hitsmoke         impact smoke puff (alpha, eroded)
##
## Silent-failure audit (2D equivalents): every colour ramp ends
## at alpha 0; emission shapes are sphere/box, never point; scale
## curves grow then shrink (Curve max_value widened past 1);
## visibility_rect is set generously on every emitter so the long
## jet is not culled at the screen edge; one-shots start
## emitting = false and fire via restart(); amount is tuned
## directly, never amount_ratio. vertex_color_use_as_albedo and
## billboard_keep_scale are 3D-only — in 2D the process-material
## colour ramp and scale curve drive the draw directly.
##
## Wan tuning: select FIREN_fireball root in the editor and adjust
## the exports below, the Head shader parameters, or each node's
## ParticleProcessMaterial in scenes/projectiles/FIREN_fireball.tscn.
## Gameplay data (damage 12 / speed 700 / startup 16 / total 48)
## lives in data/json/firen.json, untouched here.

@export_group("Firen particle tuning")
## Shader-mesh head brightness / noise scroll (churn speed).
@export var head_intensity: float = 1.55
@export var head_scroll_speed: float = 2.4
## Main jet particle count / lifetime / head source radius.
@export var core_amount: int = 42
@export var core_lifetime: float = 0.32
@export var core_radius: float = 24.0
## Backward jet speed range (px/s); higher = longer flame.
@export var jet_speed_min: float = 170.0
@export var jet_speed_max: float = 300.0
## Forked tongue angle away from the jet axis, degrees.
@export var tongue_angle_deg: float = 26.0
@export var tongue_amount: int = 22
## Grey smoke: world trail count / lifetime, head-wrap count.
@export var smoke_amount: int = 30
@export var smoke_lifetime: float = 0.85
@export var headsmoke_amount: int = 34
## Trail and embers left behind in world space.
@export var trail_amount: int = 34
@export var trail_lifetime: float = 0.42
@export var sparks_amount: int = 64
@export var glow_amount: int = 22
@export var burst_amount: int = 80
## Black tail opacity / erosion-hole strength.
@export var black_tail_opacity: float = 0.72
@export var black_tail_holes: float = 1.1


var _burn_t: float = 0.0


func _ready() -> void:
	_apply_particle_tuning()
	super._ready()


func _process(delta: float) -> void:
	# Burning flicker (Wan 2026-12-28): glow pulses, head breathes
	# uniformly (stays round), core brightness surges. Layered
	# sines at incommensurate rates read as flame, not a metronome.
	_burn_t += delta
	var f := 0.82 + 0.18 * sin(_burn_t * 23.0) * sin(_burn_t * 11.3) \
			+ 0.10 * sin(_burn_t * 41.0)
	var glow := get_node_or_null("Glow") as GPUParticles2D
	if glow:
		glow.modulate = Color(f, f, f, 1.0)
		var gs := 1.0 + 0.10 * sin(_burn_t * 17.0) * sin(_burn_t * 7.1)
		glow.scale = Vector2(gs, gs)
	var head := get_node_or_null("Head") as Polygon2D
	if head and head.visible:
		var hs := 1.0 + 0.035 * sin(_burn_t * 19.0) + 0.02 * sin(_burn_t * 31.0)
		head.scale = Vector2(hs, hs)
	var inner := get_node_or_null("InnerCore") as GPUParticles2D
	if inner:
		inner.modulate = Color(f, f, f, 1.0)


func _apply_particle_tuning() -> void:
	var head := get_node_or_null("Head") as Polygon2D
	if head and head.material is ShaderMaterial:
		var hmat := head.material as ShaderMaterial
		hmat.set_shader_parameter("intensity", head_intensity)
		hmat.set_shader_parameter("scroll_speed", head_scroll_speed)
	var tail := get_node_or_null("BlackTail") as Polygon2D
	if tail and tail.material is ShaderMaterial:
		var tmat := tail.material as ShaderMaterial
		tmat.set_shader_parameter("opacity", black_tail_opacity)
		tmat.set_shader_parameter("hole_amount", black_tail_holes)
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
	var headsmoke_back := get_node_or_null("HeadSmokeBack") as GPUParticles2D
	if headsmoke_back:
		headsmoke_back.amount = headsmoke_amount
	var headsmoke_front := get_node_or_null("HeadSmokeFront") as GPUParticles2D
	if headsmoke_front:
		headsmoke_front.amount = maxi(6, headsmoke_amount / 2)
	var trail := get_node_or_null("run") as GPUParticles2D
	if trail:
		trail.amount = trail_amount
		trail.lifetime = trail_lifetime
	var sparks := get_node_or_null("Sparks") as GPUParticles2D
	if sparks:
		sparks.amount = sparks_amount
	var glow := get_node_or_null("Glow") as GPUParticles2D
	if glow:
		glow.amount = glow_amount
	var burst := get_node_or_null("hit") as GPUParticles2D
	if burst:
		burst.amount = burst_amount


func _play_explosion_particles() -> void:
	super._play_explosion_particles()
	var hitsmoke := get_node_or_null("hitsmoke") as GPUParticles2D
	if hitsmoke:
		hitsmoke.restart()


func _play_impact() -> void:
	# Hide the shader head and stop every flight layer; the base
	# class only knows Core/InnerCore/Glow. Burst layers keep
	# playing, then super frees the node after the burst lifetime.
	var head := get_node_or_null("Head") as Polygon2D
	if head:
		head.visible = false
	var tail := get_node_or_null("BlackTail") as Polygon2D
	if tail:
		tail.visible = false
	for node_name in ["TongueTop", "TongueBottom", "HeadLick", "Sparks",
			"HeadSmokeBack", "HeadSmokeFront", "Smoke"]:
		var p := get_node_or_null(node_name) as GPUParticles2D
		if p:
			p.emitting = false
	super._play_impact()
