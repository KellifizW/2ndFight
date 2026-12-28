// Firen fireball particle erosion (additive fire layers).
//
// 2D adaptation of scenario-godot-vfx fx_erode: the soft gradient
// particle texture is only a mask; procedural FBM noise erodes it so
// each puff has a turbulent, forked edge instead of a smooth ellipse.
// Noise is sampled with a world-position offset, so neighbouring
// particles erode differently without per-particle IDs. COLOR carries
// the ParticleProcessMaterial colour ramp (2D equivalent of
// vertex_color_use_as_albedo); the ramp must end at alpha 0.
shader_type canvas_item;
render_mode blend_add;

uniform float noise_scale : hint_range(0.5, 8.0) = 3.0;
uniform float erode : hint_range(0.0, 1.0) = 0.52;
uniform float scroll_speed : hint_range(0.0, 4.0) = 0.7;

varying vec2 world_pos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x),
		f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.11 + vec2(13.7, 7.9);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float mask = texture(TEXTURE, UV).a;
	vec2 np = UV * noise_scale + world_pos * 0.014
			+ vec2(TIME * scroll_speed, TIME * scroll_speed * 0.37);
	float n = fbm(np);
	float shape = mask * (0.3 + n * 1.25);
	float a = smoothstep(erode - 0.28, erode + 0.32, shape);
	COLOR = vec4(COLOR.rgb, COLOR.a * a);
}
