shader_type spatial;
// Car paint: base coat + metallic flake + pearl (colour shifts with view angle) under a
// glossy clearcoat, and procedural vinyls projected in object space (side view on the
// flanks, top view on bonnet/roof) so they need no UVs. Rain beads on top when wet.
render_mode cull_back;

uniform vec3 base_color : source_color = vec3(0.8, 0.8, 0.82);
uniform vec3 pearl_color : source_color = vec3(0.3, 0.5, 1.0);
uniform float roughness_base : hint_range(0.0, 1.0) = 0.1;
uniform float metallic_base : hint_range(0.0, 1.0) = 0.4;
uniform float flake : hint_range(0.0, 1.0) = 0.5;
uniform float pearl : hint_range(0.0, 1.0) = 0.0;
uniform int vinyl = 0;
uniform int stickers = 0;          // 0 none, 1 stars, 2 chevron, 3 target, 4 barcode, 5 mix
uniform vec3 vinyl_a : source_color = vec3(0.8, 1.0, 0.1);
uniform vec3 vinyl_b : source_color = vec3(0.0, 0.9, 1.0);
uniform float car_len = 4.4;       // metres, nose at +len/2 (model +Z, glTF frame)
uniform float car_h = 1.3;
uniform float wet : hint_range(0.0, 1.0) = 0.0;

varying vec3 lp;
varying vec3 ln;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) { float a = 0.5, s = 0.0; for (int i = 0; i < 4; i++) { s += a * vnoise(p); p *= 2.03; a *= 0.5; } return s; }

// 5-point star: < 0 inside. r = outer radius, tip pointing up.
float star5(vec2 p, float r) {
	float a = atan(p.x, p.y);
	float f = abs(fract(a * 5.0 / 6.2831853) - 0.5) * 2.0;   // 1 at the tips, 0 between
	return length(p) - mix(r * 0.42, r, f * f);
}

// distance to the edge of a hexagon cell grid (0 at cell edges)
float hex_edge(vec2 p) {
	vec2 r = vec2(1.0, 1.7320508);
	vec2 h = r * 0.5;
	vec2 a = mod(p, r) - h;
	vec2 b = mod(p - h, r) - h;
	vec2 g = dot(a, a) < dot(b, b) ? a : b;
	vec2 q = abs(g);
	return 0.5 - max(dot(q, normalize(vec2(1.0, 1.7320508))), q.x);
}

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
}

// Returns 0 = base, 1 = colour A, 2 = colour B as a soft mask pair (a, b).
vec2 vinyl_mask(vec3 p, vec3 n) {
	float side = smoothstep(0.35, 0.6, abs(n.x));
	float top = smoothstep(0.45, 0.8, n.y);
	// side coordinates: u along the car (0 nose .. 1 tail), v height 0..1
	float u = clamp(0.5 - p.z / car_len, 0.0, 1.0);
	float v = clamp(p.y / car_h, 0.0, 1.2);
	float x = p.x;
	vec2 m = vec2(0.0);
	if (vinyl == 1) {
		// twin racing stripes over the top (+ thin pinstripes down the sides)
		float s = step(abs(abs(x) - 0.2), 0.11);
		float pin = step(abs(abs(x) - 0.36), 0.018);
		m.x = max(s, 0.0) * (1.0 - side * 0.0);
		m.y = pin;
		float side_pin = step(abs(v - 0.46), 0.012) * side;
		m.y = max(m.y, side_pin);
		m *= (top > 0.01 || side > 0.5) ? 1.0 : 0.6;
	} else if (vinyl == 2) {
		// tribal flames licking back from the front wheel arch along the flanks
		float t = u;
		float edge = 0.32 + 0.5 * t + 0.13 * sin(v * 18.0 + t * 7.0) + 0.08 * sin(v * 41.0 - t * 15.0);
		float f = smoothstep(0.02, 0.0, (t - edge * 0.85) * 1.0);
		float tongue = step(fract(v * 5.0 + 0.3 * sin(t * 9.0)), 0.55);
		float fl = f * step(0.15, v) * step(v, 0.75) * mix(1.0, tongue, smoothstep(0.25, 0.6, t));
		m.x = fl * side;
		float core = smoothstep(0.03, 0.0, (t - edge * 0.62)) * step(0.22, v) * step(v, 0.62);
		m.y = core * side;
		m.x = max(m.x - m.y, 0.0);
	} else if (vinyl == 3) {
		// wave sweep along the side
		float w = 0.38 + 0.12 * sin(u * 9.0) + 0.05 * sin(u * 23.0);
		m.x = step(abs(v - w), 0.07) * side;
		m.y = step(abs(v - w - 0.12), 0.025) * side;
	} else if (vinyl == 4) {
		// angular shards from the rear
		float a = fract((u * 3.0 + v * 2.0) * 1.0);
		float sh = step(0.55, u) * step(a, 0.5 * (u - 0.4)) * step(0.15, v);
		m.x = sh * side;
		m.y = step(0.55, u) * step(abs(a - 0.5 * (u - 0.4)), 0.02) * side;
	} else if (vinyl == 5) {
		// fading checker band from the nose
		vec2 c = floor(vec2(u * 26.0, v * 8.0));
		float ck = mod(c.x + c.y, 2.0);
		float fade = smoothstep(0.55, 0.1, u + hash(c) * 0.25);
		m.x = ck * fade * step(0.1, v) * step(v, 0.6) * side;
		m.y = 0.0;
	} else if (vinyl == 6) {
		// blades: long diagonal slashes
		float b1 = step(abs(fract(u * 4.0 - v * 1.6) - 0.5), 0.06 * (1.0 - u));
		m.x = b1 * side * step(0.12, v);
		m.y = step(abs(v - 0.2), 0.02) * side;
		m.x += step(abs(x), 0.05) * top;
	} else if (vinyl == 7) {
		// lightning bolt along the flank
		float zig = 0.42 + 0.14 * (abs(fract(u * 5.0) - 0.5) * 4.0 - 1.0);
		m.x = step(abs(v - zig), 0.035 + 0.02 * (1.0 - u)) * side * step(0.12, u) * step(u, 0.9);
		m.y = step(abs(v - zig), 0.012) * side * step(0.12, u) * step(u, 0.9);
	} else if (vinyl == 8) {
		// gradient fade: halftone dots growing toward the tail, on sides and top
		vec2 cell = vec2(p.z * 14.0, (side > 0.5 ? p.y : p.x) * 14.0);
		float r = smoothstep(0.25, 0.95, u) * 0.62;
		float dots = step(length(fract(cell) - 0.5), r);
		m.x = dots * max(side, top);
		m.y = step(abs(v - 0.2), 0.01) * side * step(0.3, u);
	} else if (vinyl == 9) {
		// paint splatter thrown back from the rear arch
		vec2 q = vec2(p.z * 2.2, p.y * 2.2) + vec2(p.x * 0.6, 0.0);
		float w = smoothstep(0.2, 0.85, u);
		m.x = step(0.62 - 0.12 * w, fbm(q * 2.0 + 3.1)) * w * (side + top * 0.6);
		m.y = step(0.68, fbm(q * 3.3 + 11.7)) * w * side;
		m.x = max(m.x - m.y, 0.0);
	} else if (vinyl == 10) {
		// hex carbon panels: hood/roof and a lower side band
		vec2 hp = (top > 0.5 ? vec2(p.x, p.z) : vec2(p.z, p.y)) * 11.0;
		float e = hex_edge(hp);
		float zone = max(top, side * step(v, 0.34));
		m.x = step(0.06, e) * zone;
		m.y = (1.0 - step(0.035, e)) * zone;
	} else if (vinyl == 11) {
		// livery split: two-tone, lower body in colour A with a pinstripe in B
		float line = 0.36 + 0.16 * (u - 0.2);
		m.x = step(v, line) * side;
		m.y = step(abs(v - line - 0.025), 0.008) * side;
		m.x = max(m.x - m.y, 0.0);
	} else if (vinyl == 12) {
		// sunburst rays fanning forward from behind the rear wheel
		vec2 c = vec2((u - 0.86) * car_len, (v - 0.22) * car_h);
		float ang = atan(c.y, -c.x);
		float r = length(c);
		float rays = step(0.5, fract(ang * 18.0 / 6.2831853 + 0.25));
		float sector = step(-0.2, ang) * step(ang, 1.45);
		m.x = rays * sector * step(r, 2.1) * smoothstep(2.1, 0.9, r) * step(0.08, v) * side;
		m.y = step(abs(r - 0.55), 0.03) * sector * side;
		m.x = max(m.x - m.y, 0.0);
	} else if (vinyl == 13) {
		// digital camo: square pixels in two colours over the base
		vec2 q = (top > 0.5 ? vec2(p.x, p.z) : vec2(p.z, p.y + p.x * 0.3)) * 9.0;
		vec2 big = floor(q / 3.0);
		vec2 small = floor(q);
		float a = step(0.55, hash(big) * 0.6 + hash(small) * 0.4);
		float b = step(0.7, hash(small + 13.0) * 0.5 + hash(big + 7.0) * 0.5);
		m.x = a * (1.0 - b);
		m.y = b;
	} else if (vinyl == 14) {
		// pinstripe flames: only the outlines of licking flames
		float t = u;
		float edge = 0.32 + 0.5 * t + 0.13 * sin(v * 18.0 + t * 7.0) + 0.08 * sin(v * 41.0 - t * 15.0);
		float d = t - edge * 0.85;
		float band = step(0.17, v) * step(v, 0.72);
		m.x = step(abs(d), 0.006) * band * side;
		m.y = step(abs(d + 0.04), 0.004) * band * side * step(t, 0.7);
	} else if (vinyl == 15) {
		// speed lines streaking back from the nose (comic style)
		float row = floor(v * 34.0);
		float len = 0.18 + 0.55 * hash(vec2(row, 3.0));
		float thick = step(abs(fract(v * 34.0) - 0.5), 0.18 + 0.12 * hash(vec2(row, 9.0)));
		float on = step(0.35, hash(vec2(row, 1.0)));
		m.x = thick * on * step(u, len) * smoothstep(len, len - 0.15, u) * step(0.1, v) * step(v, 0.7) * side;
		m.y = thick * (1.0 - on) * step(1.0 - len * 0.5, u) * step(0.1, v) * step(v, 0.7) * side;
	} else if (vinyl == 16) {
		// tribal swirl on the doors
		vec2 c = vec2((u - 0.48) * car_len, (v - 0.42) * car_h);
		float r = length(c);
		float ang = atan(c.y, c.x);
		float arm = fract(ang / 6.2831853 * 3.0 + r * 2.6);
		float taper = smoothstep(1.25, 0.1, r);
		m.x = step(arm, 0.32 * taper) * step(r, 1.25) * side;
		m.y = step(abs(arm - 0.36 * taper), 0.012) * step(r, 1.25) * side * taper;
	}
	return clamp(m, 0.0, 1.0);
}

// Small original stickers (abstract shapes only) on the front fenders and rear quarters.
// Returns (white mask, accent mask).
vec2 sticker_mask(vec3 p, vec3 n) {
	if (stickers == 0) return vec2(0.0);
	float side = smoothstep(0.55, 0.75, abs(n.x));
	float hl = car_len * 0.5;
	vec2 m = vec2(0.0);
	for (int i = 0; i < 2; i++) {
		// spot 0: front fender behind the arch; spot 1: rear quarter ahead of the tail lamp
		vec2 q = i == 0 ? vec2(p.z - hl * 0.42, p.y - car_h * 0.5) : vec2(p.z + hl * 0.72, p.y - car_h * 0.48);
		int k = stickers == 5 ? (i == 0 ? 1 : 4) : stickers;
		if (k == 1) {
			float s1 = star5(q, 0.06);
			float s2 = star5(q - vec2(-0.13, 0.02), 0.04);
			m.x = max(m.x, max(step(s1, 0.0), step(s2, 0.0)));
			m.y = max(m.y, step(abs(s1 - 0.01), 0.005));
		} else if (k == 2) {
			float c = abs(q.y) * 1.2 + q.x;
			float stripe = step(abs(fract(c * 9.0) - 0.5), 0.22);
			m.x = max(m.x, stripe * step(abs(q.y), 0.05) * step(abs(q.x + 0.05), 0.13));
		} else if (k == 3) {
			float d = length(q);
			m.x = max(m.x, step(d, 0.07) * step(0.5, fract(d * 28.0)));
			m.y = max(m.y, step(d, 0.018));
		} else {
			float bars = step(0.45, hash(vec2(floor(q.x * 90.0), 1.0)));
			float box = step(abs(q.x), 0.11) * step(abs(q.y), 0.035);
			float frame = box * (1.0 - step(abs(q.x), 0.1) * step(abs(q.y), 0.026));
			m.x = max(m.x, max(frame, box * bars * step(abs(q.y), 0.022)));
		}
	}
	m *= side;
	if (stickers == 5) {
		// chevron trio on the rear deck (top)
		float top = smoothstep(0.6, 0.85, n.y);
		vec2 q = vec2(p.x - 0.35, p.z + hl * 0.8);
		float c = abs(q.x) * 0.9 - q.y;
		m.y = max(m.y, top * step(abs(fract(c * 12.0) - 0.5), 0.2) * step(abs(q.x), 0.08) * step(abs(q.y), 0.07));
	}
	return clamp(m, 0.0, 1.0);
}

void fragment() {
	vec3 n = normalize(ln);
	vec2 vm = vinyl_mask(lp, n);
	vec2 sm = sticker_mask(lp, n);
	vec3 col = base_color;
	float vin = max(max(vm.x, vm.y), max(sm.x, sm.y));
	col = mix(col, vinyl_a, vm.x);
	col = mix(col, vinyl_b, vm.y);
	col = mix(col, vec3(0.92), sm.x);
	col = mix(col, vinyl_a, sm.y);
	// Pearl: hue shift toward pearl_color at grazing angles.
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	col = mix(col, pearl_color, pearl * fres * (1.0 - vin) * 0.85);
	// Metallic flake: tiny sparkles.
	float fl = hash(floor(lp.xz * 900.0 + lp.y * 300.0));
	float sparkle = step(0.93, fl) * flake * (1.0 - vin);
	ALBEDO = col * (1.0 + sparkle * 0.6);
	METALLIC = mix(metallic_base, 0.0, vin);
	ROUGHNESS = mix(roughness_base, 0.25, vin * 0.5);
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.03 + roughness_base * 0.3;
	SPECULAR = 0.6;
	// Rain beads on horizontal panels.
	if (wet > 0.0) {
		float up = smoothstep(0.3, 0.9, n.y);
		float drops = step(0.82, vnoise(lp.xz * 45.0)) * up * wet;
		ROUGHNESS = mix(ROUGHNESS, 0.0, drops);
		NORMAL_MAP = normalize(vec3((vnoise(lp.xz * 45.0 + 0.3) - 0.5) * drops * 2.0, (vnoise(lp.zx * 45.0) - 0.5) * drops * 2.0, 1.0)) * 0.5 + 0.5;
	}
}
