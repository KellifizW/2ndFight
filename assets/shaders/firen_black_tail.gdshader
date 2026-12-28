// Firen black smoke tail — shader mesh, alpha blend (not additive).
// Reference (Wan 2026-12-28 upload): a solid near-black tapered
// tail streaming behind the round fire head, eroded with oval
// holes that grow towards the tip, faint orange embers inside.
// UV.x runs tip (0) -> head (1). Procedural FBM, zero image
// assets, GL Compatibility / Web safe.
shader_type canvas_item;
render_mode blend_mix;

uniform float opacity : hint_range(0.0, 1.0) = 0.72;
uniform float scroll_speed : hint_range(0.0, 6.0) = 1.6;
uniform float hole_amount : hint_range(0.0, 1.5) = 0.8;
uniform vec2 quad_min = vec2(-340.0, -58.0);
uniform vec2 quad_size = vec2(355.0, 116.0);

varying vec2 tail_uv;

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
		p = p * 1.92 + vec2(17.3, 9.1);
		a *= 0.45;
	}
	return v / 0.85;
}

void vertex() {
	tail_uv = (VERTEX - quad_min) / quad_size;
	// Tip whips more than the root behind the head.
	VERTEX.y += sin(TIME * 9.0 + tail_uv.x * 5.0) * 4.0 * (1.0 - tail_uv.x);
	VERTEX.y += sin(TIME * 15.0 + tail_uv.x * 9.0) * 1.5 * (1.0 - tail_uv.x);
}

void fragment() {
	vec2 uv = tail_uv;
	float t = TIME;
	// Noise scrolls tip-wards so smoke streams backwards.
	vec2 np = vec2(uv.x * 2.2 + t * scroll_speed, uv.y * 1.9);
	float n = fbm(np);
	float n2 = fbm(np * 1.8 - vec2(t * scroll_speed * 0.6, 0.0));

	float d = abs(uv.y - 0.5) * 2.0;
	// Silhouette: thick root behind head, long taper to a point,
	// slight sag below the axis like the reference.
	float profile = mix(0.10, 0.95, pow(uv.x, 0.58));
	profile *= 1.0 - smoothstep(0.96, 1.0, uv.x) * 0.25;
	float sag = (1.0 - uv.x) * 0.08;
	float body = profile - abs(d - sag);

	// Erosion holes: stronger towards the tip, oval via stretched
	// noise; root stays solid black.
	float holes = (n - 0.5) * hole_amount * (1.05 - uv.x)
			+ (n2 - 0.5) * hole_amount * 0.35;
	// Irregular wispy breakup: noise displaces profile so tail is
	// not a hard tapered cylinder; density fades root->tip and
	// centre->edge, tip fully transparent (Wan: no solid cigarette).
	float wisp = (fbm(np * 0.7 + vec2(3.7, 1.3)) - 0.5) * 0.55 * (1.15 - uv.x);
	float field = body + holes + wisp - (1.0 - uv.x) * 0.30;
	float density = smoothstep(-0.20, 0.34, field);
	float axial = mix(0.08, 1.0, smoothstep(0.0, 0.65, uv.x));
	float a = density * axial;
	a *= smoothstep(0.0, 0.04, uv.x);
	a *= 1.0 - smoothstep(0.92, 1.0, d);

	// Visible on the dark stage (Wan 2026-12-28: pure black tail
	// was invisible in game): warm charcoal body lifted by smooth
	// noise, orange rim glow tracing the silhouette edge, orange
	// streaks + embers inside. Still reads as black smoke, but
	// never merges into the background.
	vec3 col = mix(vec3(0.04, 0.035, 0.04), vec3(0.14, 0.095, 0.075),
			smoothstep(0.25, 0.85, n));
	col += vec3(0.55, 0.16, 0.02) * smoothstep(0.78, 1.0, uv.x) * 0.4;
	float streak = smoothstep(0.60, 0.92, n) * smoothstep(0.15, 0.6, uv.x);
	col += vec3(0.85, 0.30, 0.03) * streak * 0.18;
	float ember = smoothstep(0.66, 0.90, n2) * smoothstep(0.08, 0.4, uv.x)
			* (1.0 - smoothstep(0.72, 0.97, uv.x));
	col += vec3(1.0, 0.45, 0.06) * ember * 0.9;
	// Rim band straddling the silhouette edge (field == 0).
	float rim = smoothstep(-0.20, -0.04, field)
			* (1.0 - smoothstep(0.04, 0.22, field));
	col = mix(col, vec3(1.0, 0.40, 0.07), rim * 0.5);
	a = max(a, rim * 0.45 * axial);
	COLOR = vec4(col, a * opacity);
}
