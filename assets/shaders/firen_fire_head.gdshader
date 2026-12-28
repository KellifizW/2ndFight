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

uniform float intensity : hint_range(0.0, 3.0) = 1.55;
uniform float max_alpha : hint_range(0.0, 1.0) = 0.98;
uniform float scroll_speed : hint_range(0.0, 6.0) = 2.4;
uniform vec2 noise_scale = vec2(2.3, 1.8);
uniform float erosion : hint_range(0.0, 1.5) = 0.62;
uniform float tail_fork : hint_range(0.0, 1.5) = 0.0; // unused: round head, no fork
// Head quad bounds in local px (must match the Polygon2D in
// FIREN_fireball.tscn). UV is derived from VERTEX because a
// texture-less Polygon2D does not feed its uv array to shaders.
uniform vec2 quad_min = vec2(-84.0, -84.0);
uniform vec2 quad_size = vec2(168.0, 168.0);

varying vec2 head_uv;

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

vec3 heat_ramp(float h) {
	vec3 deep = vec3(0.62, 0.08, 0.0);
	vec3 red_orange = vec3(0.92, 0.18, 0.01);
	vec3 orange = vec3(1.0, 0.42, 0.03);
	vec3 yellow = vec3(1.0, 0.76, 0.16);
	vec3 white = vec3(1.0, 0.98, 0.9);
	vec3 c = mix(deep, red_orange, smoothstep(0.0, 0.3, h));
	c = mix(c, orange, smoothstep(0.3, 0.55, h));
	c = mix(c, yellow, smoothstep(0.55, 0.8, h));
	c = mix(c, white, smoothstep(1.08, 1.30, h));
	return c;
}

void vertex() {
	head_uv = (VERTEX - quad_min) / quad_size;
	// Tail waves more than the nose; keeps the silhouette alive
	// without a per-frame script.
	VERTEX.y += sin(TIME * 14.0 + head_uv.x * 7.0) * 2.5 * (1.0 - head_uv.x);
	VERTEX.y += sin(TIME * 22.0 + head_uv.x * 12.0) * 1.0 * (1.0 - head_uv.x);
}

void fragment() {
	vec2 uv = head_uv;
	float t = TIME;
	// Domain-warped scrolling noise: churn, not a smooth gradient.
	vec2 np = vec2(uv.x * noise_scale.x + t * scroll_speed,
			uv.y * noise_scale.y);
	float warp = fbm(np * 1.25 - vec2(t * scroll_speed * 0.5, 0.0));
	float n = fbm(np + vec2(0.0, (warp - 0.5) * 1.1));
	float n2 = fbm(np * 1.9 - vec2(t * scroll_speed * 0.7, t * 0.25));

	float d = abs(uv.y - 0.5) * 2.0;
	// Silhouette (Wan 2026-12-28 correction): ONE round head.
	// No forked tongues, no three-prong shape. A single ellipse
	// (near-circular once node scale is applied); noise only
	// churns texture inside the rim, erosion kept small so the
	// circular outline stays intact.
	// TRUE CIRCLE in pixel space (Wan 2026-12-28: still not round).
	// Isotropic distance, square quad, no node Y-scale: head bbox
	// width == height by construction.
	vec2 px = quad_min + uv * quad_size;
	float body = (76.0 - length(px - vec2(6.0, 0.0))) / 76.0;

	// Burning rim (Wan 2026-12-28: lacks burning feel): flame
	// licks churn around the whole rim — noise scrolls up and
	// backwards, weighted to the rim band so the round solid
	// core stays round and opaque, no forked tongues.
	float rim = 1.0 - smoothstep(0.0, 0.45, abs(body));
	float lick = fbm(vec2(px.x * 0.028 + t * 1.7, px.y * 0.028 - t * 2.6));
	float lick2 = fbm(vec2(px.x * 0.055 - t * 1.1, px.y * 0.055 - t * 3.4));
	float field = body
			+ (n - 0.5) * erosion * 0.16
			+ (n2 - 0.5) * erosion * 0.07
			+ (lick - 0.5) * 0.30 * rim
			+ (lick2 - 0.5) * 0.16 * rim;
	// Density alpha (Wan 2026-12-28: solid cigarette look): never
	// saturate. Core densest, rim translucent, noise carves see-through
	// lacy holes so the stage shows through the flame.
	// Solid head (Wan: head not too transparent): near-opaque core,
	// alpha only falls at the rim; translucency lives in the tail.
	float density = smoothstep(-0.10, 0.16, field);
	float lace = smoothstep(0.28, 0.78, n * 0.65 + n2 * 0.35);
	float a = density * mix(0.88, 1.0, lace) * max_alpha;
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
	float core_dist = length(px - vec2(2.0, 0.0)) / 76.0;
	float heat = clamp(0.52 + field * 0.55
			+ (0.62 - core_dist) * 0.72
			+ (n - 0.5) * 0.58 + (n2 - 0.5) * 0.26 + (lick - 0.5) * 0.30 * rim, 0.0, 1.28);
	float flicker = 0.92 + 0.08 * sin(t * 23.0) * sin(t * 11.3) + 0.05 * sin(t * 41.0 + n * 6.28);
	COLOR = vec4(heat_ramp(heat) * intensity * flicker * (0.75 + 0.25 * density), a);
}
