// Firen fireball particle erosion (alpha-blended smoke layers).
//
// Same erosion as firen_erode_add.gdshader, normal blend: smoke must
// darken/veil what is behind it, fire adds light (scenario-godot-vfx:
// unshaded additive fire, alpha-blended smoke). Softer threshold so
// the grey puffs wrapping the head read as smoke, not solid blobs.
shader_type canvas_item;

uniform float noise_scale : hint_range(0.5, 8.0) = 1.5;
uniform float erode : hint_range(0.0, 1.0) = 0.26;
uniform float scroll_speed : hint_range(0.0, 4.0) = 0.25;

varying vec2 world_pos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0); // quintic: C2-smooth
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
		p = p * 1.92 + vec2(13.7, 7.9);
		a *= 0.45;
	}
	return v / 0.85;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float mask = texture(TEXTURE, UV).a;
	vec2 np = UV * noise_scale + world_pos * 0.01
			+ vec2(TIME * scroll_speed, -TIME * scroll_speed * 0.4);
	float n = fbm(np);
	float shape = mask * (0.55 + n * 0.75);
	float a = smoothstep(erode - 0.42, erode + 0.48, shape);
	COLOR = vec4(COLOR.rgb, COLOR.a * a);
}
