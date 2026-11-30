shader_type sky;
// Overcast city night: deep blue-violet above, orange/magenta light pollution low on the
// horizon, slow clouds lit from below by the city.
uniform vec3 zenith : source_color = vec3(0.01, 0.012, 0.03);
uniform vec3 horizon : source_color = vec3(0.16, 0.07, 0.17);
uniform vec3 glow : source_color = vec3(0.55, 0.22, 0.12);
uniform float cloud_amount = 0.55;
uniform vec3 moon_dir = vec3(-0.35, 0.42, -0.84);
uniform float planes = 1.0;   // distant airliners crossing (blinking nav lights)

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) { float a = 0.5, s = 0.0; for (int i = 0; i < 5; i++) { s += a * vnoise(p); p *= 2.1; a *= 0.5; } return s; }

void sky() {
	vec3 d = EYEDIR;
	float h = clamp(d.y, -1.0, 1.0);
	vec3 col = mix(horizon, zenith, pow(clamp(h, 0.0, 1.0), 0.45));
	col += glow * pow(1.0 - clamp(abs(h), 0.0, 1.0), 9.0) * 0.8;
	if (h > 0.0) {
		vec2 cp = d.xz / (h + 0.15) * 1.2 + vec2(TIME * 0.004, TIME * 0.002);
		float c = smoothstep(0.45, 0.85, fbm(cp) * cloud_amount * 1.6);
		vec3 lit = mix(glow * 0.35, horizon * 0.8, clamp(h * 3.0, 0.0, 1.0));
		col = mix(col, lit, c * 0.85);
	}
	// moon glow diffused behind the cloud deck
	float md = max(dot(d, normalize(moon_dir)), 0.0);
	col += vec3(0.25, 0.28, 0.4) * pow(md, 60.0) * 0.6 + vec3(0.06, 0.07, 0.12) * pow(md, 6.0);
	if (h < 0.0) col = horizon * 0.4;
	if (!AT_CUBEMAP_PASS && planes > 0.5 && h > 0.0) {
		// two airliners on slow great-circle paths: red/green nav lights + white strobe
		for (int k = 0; k < 2; k++) {
			float fk = float(k);
			float a = TIME * (0.006 + fk * 0.004) + fk * 2.4;
			vec3 p = normalize(vec3(cos(a), 0.22 + fk * 0.1, sin(a) * 0.8 + 0.3 * fk));
			float dd = distance(d, p);
			float strobe = step(0.92, fract(TIME * 0.9 + fk * 0.37));
			float nav = step(0.5, fract(TIME * 0.5 + fk * 0.2));
			col += vec3(1.0) * smoothstep(0.0016, 0.0, dd) * strobe * 30.0;
			col += mix(vec3(1.0, 0.1, 0.05), vec3(0.1, 1.0, 0.2), fk) * smoothstep(0.0012, 0.0, dd) * (0.4 + nav) * 6.0;
		}
	}
	COLOR = col;
}
