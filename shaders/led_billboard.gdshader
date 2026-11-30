shader_type spatial;
// Giant LED screen: abstract motion graphics that cycle every few seconds (gradient
// waves, pulse rings, equalizer bars, synth sun, diagonal sweep), visible LED pixel grid,
// a scrolling ticker band and a dark bezel. Use on a QuadMesh (UV 0..1).
render_mode unshaded, cull_back, shadows_disabled;
uniform vec3 col_a : source_color = vec3(1.0, 0.15, 0.6);
uniform vec3 col_b : source_color = vec3(0.1, 0.8, 1.0);
uniform vec3 col_c : source_color = vec3(1.0, 0.85, 0.1);
uniform vec2 size = vec2(16.0, 9.0);   // metres
uniform float seed = 0.0;
uniform float energy = 2.2;
uniform float px_per_m = 5.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7)) + seed * 3.17) * 43758.5453); }

vec3 scene(float m, vec2 p, float t) {
	vec3 c = vec3(0.0);
	if (m < 0.5) {
		float w = sin(p.x * 6.0 + t * 1.7) + cos(p.y * 5.0 - t * 1.3) + sin((p.x + p.y) * 4.0 + t);
		c = mix(col_a, col_b, 0.5 + 0.5 * sin(w * 1.4)) * (0.55 + 0.45 * sin(w * 2.0 + t));
	} else if (m < 1.5) {
		float r = length((p - 0.5) * vec2(size.x / size.y, 1.0));
		float ring = smoothstep(0.35, 0.5, fract(r * 3.5 - t * 0.9)) * smoothstep(0.65, 0.5, fract(r * 3.5 - t * 0.9));
		c = mix(col_b * 0.15, mix(col_a, col_c, fract(r - t * 0.2)), ring);
	} else if (m < 2.5) {
		float bars = 18.0;
		float b = floor(p.x * bars);
		float hgt = 0.15 + 0.75 * abs(sin(t * (1.3 + hash(vec2(b, 1.0)) * 2.0) + b));
		float on = step(1.0 - p.y, hgt) * step(0.15, fract(p.x * bars));
		c = mix(col_b, col_a, 1.0 - p.y) * on + col_c * 0.05;
	} else if (m < 3.5) {
		vec2 q = p - vec2(0.5, 0.55);
		float sun = step(length(q * vec2(size.x / size.y, 1.0)), 0.3) * step(q.y, 0.0);
		float lines = step(0.5, fract(p.y * 14.0 - t * 0.6)) + step(0.0, -q.y * 1.0) ;
		vec3 sky = mix(col_a * 0.4, col_b * 0.15, p.y);
		c = mix(sky, mix(col_c, col_a, -q.y * 3.0), sun * clamp(lines, 0.0, 1.0));
		float grid = step(0.94, fract((p.x - 0.5) / max(p.y - 0.45, 0.02) * 0.4)) + step(0.9, fract(1.0 / max(p.y - 0.45, 0.02) * 0.3 + t * 0.5));
		c += col_b * grid * step(0.55, p.y);
	} else {
		float d = fract((p.x * size.x / size.y + p.y) * 2.0 - t * 0.7);
		c = mix(col_c, col_b, step(0.5, d)) * (0.4 + 0.6 * step(0.92, hash(floor(p * 24.0) + floor(t * 6.0))));
		c += col_a * 0.5 * step(0.5, d);
	}
	return c;
}

void fragment() {
	vec2 uv = vec2(UV.x, UV.y);
	float t = TIME * 0.8 + seed * 17.0;
	vec2 pix = size * px_per_m;
	vec2 cell = (floor(uv * pix) + 0.5) / pix;
	float slot = floor(t / 7.0);
	float m0 = mod(slot + seed * 5.0, 5.0);
	float m1 = mod(slot + 1.0 + seed * 5.0, 5.0);
	float wipe = smoothstep(6.0, 7.0, mod(t, 7.0));
	vec3 c = mix(scene(floor(m0), cell, t), scene(floor(m1), cell, t), step(cell.x, wipe));
	// ticker band at the bottom
	if (cell.y > 0.86) {
		float tx = cell.x * size.x * 2.0 + t * 8.0;
		float glyph = step(0.45, hash(vec2(floor(tx), floor(cell.y * pix.y)))) * step(0.25, fract(tx));
		glyph *= step(0.3, fract(tx / 7.0));
		c = mix(vec3(0.02), col_c * 1.3, glyph);
	}
	vec2 f = fract(uv * pix);
	float led = smoothstep(0.55, 0.3, length(f - 0.5));
	float bezel = step(0.012, uv.x) * step(uv.x, 0.988) * step(0.02, uv.y) * step(uv.y, 0.98);
	ALBEDO = c * energy * (0.3 + 0.7 * led) * bezel + vec3(0.01) * (1.0 - bezel);
}
