// Firen fireball head — shader mesh, not particles.
//
// 2D adaptation of the scenario-godot-vfx fireball recipe (Le Lu):
// the projectile head is a mesh with scrolling noise erosion and a
// heat colour ramp, while particles only supply tail/sparks/smoke.
// UV.x runs tail (0) -> nose (1); noise scrolls towards the tail so
// the flame churns backwards, erosion forks the tail into tongues,
// and the profile keeps the head round and tall like the Yoga Flame
// reference (Wan 2026-12-28). Procedural FBM: zero image assets,
// GL Compatibility / Web safe (4 octaves, no turbulence).
shader_type canvas_item;
render_mode blend_add;

uniform float intensity : hint_range(0.0, 3.0) = 1.0;
uniform float scroll_speed : hint_range(0.0, 6.0) = 1.7;
uniform vec2 noise_scale = vec2(3.8, 2.8);
uniform float erosion : hint_range(0.0, 1.5) = 0.85;
uniform float tail_fork : hint_range(0.0, 1.5) = 0.4;
// Head quad bounds in local px (must match the Polygon2D in
// FIREN_fireball.tscn). UV is derived from VERTEX because a
// texture-less Polygon2D does not feed its uv array to shaders.
uniform vec2 quad_min = vec2(-140.0, -68.0);
uniform vec2 quad_size = vec2(215.0, 136.0);

varying vec2 head_uv;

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

vec3 heat_ramp(float h) {
	vec3 deep = vec3(0.45, 0.03, 0.0);
	vec3 red_orange = vec3(0.92, 0.18, 0.01);
	vec3 orange = vec3(1.0, 0.42, 0.03);
	vec3 yellow = vec3(1.0, 0.76, 0.16);
	vec3 white = vec3(1.0, 0.98, 0.9);
	vec3 c = mix(deep, red_orange, smoothstep(0.0, 0.3, h));
	c = mix(c, orange, smoothstep(0.3, 0.55, h));
	c = mix(c, yellow, smoothstep(0.55, 0.8, h));
	c = mix(c, white, smoothstep(0.92, 1.18, h));
	return c;
}

void vertex() {
	head_uv = (VERTEX - quad_min) / quad_size;
	// Tail waves more than the nose; keeps the silhouette alive
	// without a per-frame script.
	VERTEX.y += sin(TIME * 21.0 + head_uv.x * 9.0) * 3.5 * (1.0 - head_uv.x);
	VERTEX.y += sin(TIME * 33.0 + head_uv.x * 17.0) * 1.5 * (1.0 - head_uv.x);
}

void fragment() {
	vec2 uv = head_uv;
	float t = TIME;
	// Domain-warped scrolling noise: churn, not a smooth gradient.
	vec2 np = vec2(uv.x * noise_scale.x + t * scroll_speed,
			uv.y * noise_scale.y);
	float warp = fbm(np * 1.4 - vec2(t * scroll_speed * 0.55, 0.0));
	float n = fbm(np + vec2(0.0, (warp - 0.5) * 1.6));
	float n2 = fbm(np * 2.9 - vec2(t * scroll_speed * 0.8, t * 0.35));

	float d = abs(uv.y - 0.5) * 2.0;
	// Silhouette (Wan 2026-12-28 upload): round near-spherical
	// head with a semicircular nose, flame tongues licking back
	// into the black tail. Ellipse head + tapered tongue field.
	vec2 ep = (uv - vec2(0.7, 0.5)) * vec2(1.5, 2.05);
	float round_head = 0.54 - length(ep);
	float profile = 0.1 + 0.62 * smoothstep(0.0, 0.55, uv.x);
	profile *= 1.0 - smoothstep(0.86, 1.0, uv.x) * 0.55;
	float tongues = profile - d;
	float body = max(round_head, tongues * 0.82);

	float field = body * 1.2
			+ (n - 0.5) * erosion
			+ (n2 - 0.5) * erosion * 0.45
			- (1.0 - uv.x) * tail_fork;
	float a = smoothstep(-0.1, 0.24, field);
	// Never clip against the quad: fade every edge out first.
	a *= 1.0 - smoothstep(0.9, 1.0, uv.x);
	a *= smoothstep(0.0, 0.05, uv.x);
	a *= 1.0 - smoothstep(0.9, 1.0, d);

	// White-yellow turbulent core at the head, cooling to deep
	// orange-red at the forked tail and the silhouette edge.
	// Strong noise modulation: lacy white strands with orange/red
	// holes, not a solid white blob.
	// White-hot core sits inside the round head (reference: white
	// centre-left of head, orange textured rim, tongues cooling).
	float core_dist = length((uv - vec2(0.66, 0.5)) * vec2(2.3, 1.55));
	float heat = clamp(field * 0.62 + uv.x * 0.22
			+ (0.42 - core_dist) * 1.15
			+ (n - 0.5) * 0.95 + (n2 - 0.5) * 0.45, 0.0, 1.3);
	float flicker = 0.94 + 0.06 * sin(t * 39.0) * sin(t * 17.3);
	COLOR = vec4(heat_ramp(heat) * intensity * flicker, a);
}
