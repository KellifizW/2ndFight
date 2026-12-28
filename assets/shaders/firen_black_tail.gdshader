// Firen black smoke tail — shader mesh, alpha blend (not additive).
// Reference (Wan 2026-12-28 upload): a solid near-black tapered
// tail streaming behind the round fire head, eroded with oval
// holes that grow towards the tip, faint orange embers inside.
// UV.x runs tip (0) -> head (1). Procedural FBM, zero image
// assets, GL Compatibility / Web safe.
shader_type canvas_item;
render_mode blend_mix;

uniform float opacity : hint_range(0.0, 1.0) = 0.96;
uniform float scroll_speed : hint_range(0.0, 6.0) = 2.2;
uniform float hole_amount : hint_range(0.0, 1.5) = 0.85;
uniform vec2 quad_min = vec2(-340.0, -58.0);
uniform vec2 quad_size = vec2(355.0, 116.0);

varying vec2 tail_uv;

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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.3, 9.1);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	tail_uv = (VERTEX - quad_min) / quad_size;
	// Tip whips more than the root behind the head.
	VERTEX.y += sin(TIME * 13.0 + tail_uv.x * 7.0) * 5.0 * (1.0 - tail_uv.x);
	VERTEX.y += sin(TIME * 23.0 + tail_uv.x * 13.0) * 2.0 * (1.0 - tail_uv.x);
}

void fragment() {
	vec2 uv = tail_uv;
	float t = TIME;
	// Noise scrolls tip-wards so smoke streams backwards.
	vec2 np = vec2(uv.x * 3.0 + t * scroll_speed, uv.y * 2.6);
	float n = fbm(np);
	float n2 = fbm(np * 2.4 - vec2(t * scroll_speed * 0.7, 0.0));

	float d = abs(uv.y - 0.5) * 2.0;
	// Silhouette: thick root behind head, long taper to a point,
	// slight sag below the axis like the reference.
	float profile = mix(0.08, 0.92, pow(uv.x, 0.62));
	profile *= 1.0 - smoothstep(0.96, 1.0, uv.x) * 0.25;
	float sag = (1.0 - uv.x) * 0.08;
	float body = profile - abs(d - sag);

	// Erosion holes: stronger towards the tip, oval via stretched
	// noise; root stays solid black.
	float holes = (n - 0.5) * hole_amount * (1.15 - uv.x)
			+ (n2 - 0.5) * hole_amount * 0.5;
	float field = body + holes - (1.0 - uv.x) * 0.27;
	float a = smoothstep(-0.06, 0.16, field);
	a *= smoothstep(0.0, 0.04, uv.x);
	a *= 1.0 - smoothstep(0.92, 1.0, d);

	// Near-black body, faint warm rim where it meets the head,
	// sparse orange ember flecks inside the holes' edges.
	vec3 col = vec3(0.015, 0.012, 0.012);
	col += vec3(0.35, 0.1, 0.01) * smoothstep(0.82, 1.0, uv.x) * 0.6;
	float ember = smoothstep(0.78, 0.92, n2) * smoothstep(0.1, 0.45, uv.x)
			* (1.0 - smoothstep(0.7, 0.95, uv.x));
	col += vec3(1.0, 0.42, 0.05) * ember * 0.8;
	COLOR = vec4(col, a * opacity);
}
