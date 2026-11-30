shader_type spatial;
// Wet night asphalt with Japanese road markings. UV.x = metres from the carriageway centre
// (signed), UV.y = metres along. UV2 = (half width, lanes per direction; <= 0 no paint).
// COLOR (per vertex): r = road style / 10 (0 one-way city street, 1 avenue, 2 harbour,
// 3 expressway, 4 tunnel, 5 drift venue, 6 two-way side street, 7 unmarked alley / lot),
// g = junction zone (0.5 = approach: solid yellow lane lines, 1 = inside the junction: no
// lane paint), b = expressway deck (1 = expansion joints + scuppers).
// Lanes: N = 2 * lanes across the full width, all one direction except style 6 (centre
// line). White dashes 5/5 m in town, 8/12 m on the expressway; solid white edge lines; a
// concrete gutter with grates at the kerb in town; repair patches, sealed cracks, worn paint,
// tyre-polished wheel paths and rain puddles that go mirror-smooth (SSR picks up the neon).
render_mode cull_back;

uniform float wet : hint_range(0.0, 1.0) = 0.85;
uniform vec3 paint_white : source_color = vec3(0.8, 0.8, 0.78);
uniform vec3 paint_yellow : source_color = vec3(0.86, 0.6, 0.1);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
	float a = 0.5, s = 0.0;
	for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
	return s;
}
// distance to the nearest Voronoi edge (crack network)
float crack(vec2 p) {
	vec2 n = floor(p), f = fract(p);
	float d1 = 8.0, d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = vec2(hash(n + g), hash(n + g + 7.3));
			float d = length(g + o - f);
			if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
		}
	}
	return d2 - d1;
}
float line(float x, float c, float w) {
	return 1.0 - smoothstep(w * 0.5, w * 0.5 + 0.015, abs(x - c));
}

varying vec3 wpos;
varying vec4 vcol;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vcol = COLOR;
}

void fragment() {
	vec2 uv = UV;
	float hw = UV2.x;
	float lanes = UV2.y;
	int style = int(vcol.r * 10.0 + 0.5);
	float jz = vcol.g;
	float deck = vcol.b;
	bool plain = lanes < 0.5 || style == 7 || style == 5;
	float ax = abs(uv.x);
	// aggregate, patches, cracks
	float grain = hash(floor(wpos.xz * 40.0));
	float tone = fbm(wpos.xz * 0.05);
	vec3 base = vec3(0.045, 0.047, 0.052) * (0.8 + 0.4 * tone) * (0.85 + 0.3 * grain);
	// rectangular repair patches (utility cuts) along the lanes
	vec2 pc = vec2(floor(uv.y / 14.0), floor((uv.x + 50.0) / 2.6));
	float ph = hash(pc + 3.7);
	vec2 pf = vec2(fract(uv.y / 14.0), fract((uv.x + 50.0) / 2.6));
	float patch = step(0.86, ph) * step(0.15, pf.x) * step(pf.x, 0.75) * step(0.1, pf.y) * step(pf.y, 0.9);
	float seam = patch * (1.0 - step(0.03, min(min(pf.x - 0.15, 0.75 - pf.x) * 14.0, min(pf.y - 0.1, 0.9 - pf.y) * 2.6)));
	base = mix(base, base * (hash(pc) < 0.5 ? 0.7 : 1.25), patch);
	float ck = crack(wpos.xz * 0.35) ;
	float cracks = (1.0 - smoothstep(0.0, 0.035, ck)) * smoothstep(0.55, 0.7, fbm(wpos.xz * 0.08 + 9.0));
	base = mix(base, vec3(0.012), max(cracks * 0.85, seam * 0.8));
	// lane paint
	float paint = 0.0;
	vec3 pcol = paint_white;
	float lw = (hw - 0.6) / max(lanes, 1.0);
	if (!plain) {
		float dash_len = style == 3 ? 20.0 : 10.0;
		float dash_on = style == 3 ? 0.4 : 0.5;
		float dash = step(fract(uv.y / dash_len + 0.13), dash_on);
		if (style == 6) {
			// two-way side street: centre line (solid yellow near junctions)
			float cl = line(uv.x, 0.0, 0.15);
			if (jz > 0.25) { paint = cl; pcol = paint_yellow; } else { paint = cl * dash; }
		} else if (jz < 0.75) {
			float n = lanes * 2.0;
			for (float k = 1.0; k < 8.0; k += 1.0) {
				if (k >= n) break;
				float x = -(hw - 0.6) + k * lw;
				float l = line(uv.x, x, 0.15);
				if (style == 4 || jz > 0.25) {
					if (l > paint) { paint = l; pcol = paint_yellow; }
				} else {
					paint = max(paint, l * dash);
				}
			}
		}
		// edge lines
		float edge = line(ax, hw - 0.5, 0.15);
		if (style == 3) {
			edge = max(edge, line(ax, hw - 0.5, 0.15));
		}
		if (edge > paint * 0.99) { paint = max(paint, edge); pcol = paint_white; }
		// worn paint: patchy, eaten by tyres
		paint *= 0.55 + 0.45 * smoothstep(0.25, 0.6, vnoise(wpos.xz * 2.5));
		paint *= 1.0 - 0.6 * patch;
	}
	// tyre wear: darker, smoother wheel paths in every lane
	float wear = 0.0;
	if (lanes > 0.5) {
		float n = lanes * 2.0;
		for (float k = 0.0; k < 8.0; k += 1.0) {
			if (k >= n) break;
			float c = -(hw - 0.6) + (k + 0.5) * lw;
			wear = max(wear, 1.0 - smoothstep(0.15, 0.6, abs(abs(uv.x - c) - 0.78)));
		}
	}
	base *= 1.0 - 0.2 * wear;
	float marks = 0.0;
	if (style == 5) {
		// drift venue: layers of rubber swept across the road in long arcs
		for (float k = 0.0; k < 4.0; k += 1.0) {
			float c = sin(uv.y * 0.045 + k * 1.7 + sin(uv.y * 0.017 + k) * 2.0) * hw * 0.6;
			float pair = min(abs(uv.x - c - 0.78), abs(uv.x - c + 0.78));
			marks = max(marks, (1.0 - smoothstep(0.12, 0.32, pair)) * smoothstep(0.42, 0.62, fbm(vec2(uv.y * 0.04 + k * 9.0, k))));
		}
		marks *= 0.75 + 0.25 * vnoise(wpos.xz * 2.0);
		base *= 1.0 - 0.6 * marks;
	}
	vec3 col = mix(base, pcol, paint);
	float rough_extra = 0.0;
	// concrete gutter at the kerb (town), with grates every 10 m
	if (style != 3 && style != 4 && style != 5 && style != 7 && ax > hw - 0.32) {
		float gx = fract(uv.y / 10.0);
		float grate = step(gx, 0.06) * step(hw - 0.28, ax) * step(ax, hw - 0.04);
		float slots = step(0.5, fract(uv.y * 14.0));
		col = mix(vec3(0.16, 0.16, 0.155) * (0.8 + 0.3 * vnoise(wpos.xz * 4.0)), vec3(0.015) + vec3(0.05) * slots, grate);
		paint = 0.0;
		rough_extra = 0.1;
	}
	// expressway deck: steel finger joints every 40 m, scuppers at the edge
	if (deck > 0.5) {
		float jy = abs(fract(uv.y / 40.0 + 0.5) - 0.5) * 40.0;
		float joint = 1.0 - smoothstep(0.18, 0.22, jy);
		float teeth = step(0.5, fract(uv.x * 2.5 + step(jy, 0.1) * 0.5));
		col = mix(col, vec3(0.12, 0.12, 0.13) * (0.6 + 0.4 * teeth), joint);
		float sc = step(abs(fract(uv.y / 10.0) - 0.5) * 10.0, 0.25) * step(hw - 0.35, ax);
		col = mix(col, vec3(0.01), sc);
		rough_extra -= 0.3 * joint;
	}
	// water: thin film everywhere, puddles in dips and ruts, rippling with the rain
	float puddle = smoothstep(0.52, 0.62, fbm(wpos.xz * 0.11 + 3.0) + wear * 0.08 + patch * 0.05);
	float w = wet * clamp(0.55 + puddle, 0.0, 1.0);
	col *= mix(1.0, 0.55, w * (1.0 - paint * 0.5));
	ALBEDO = col;
	float rough = mix(0.78, 0.32, wet);
	rough = mix(rough, 0.03, puddle * wet);
	rough = mix(rough, 0.45, paint * (1.0 - puddle));
	rough = mix(rough, 0.2, marks * 0.6);
	ROUGHNESS = clamp(rough + rough_extra, 0.02, 1.0);
	SPECULAR = mix(0.4, 0.75, w);
	METALLIC = 0.0;
	vec2 rp = wpos.xz * 1.7 + vec2(TIME * 0.3, TIME * 0.21);
	float n1 = vnoise(rp * 3.0) - 0.5;
	float n2 = vnoise(rp.yx * 3.3 + 7.0) - 0.5;
	vec3 nm = normalize(vec3(n1 * 0.12 * (1.0 - puddle * 0.6), n2 * 0.12 * (1.0 - puddle * 0.6), 1.0));
	nm.xy += (vec2(hash(floor(wpos.xz * 30.0)), hash(floor(wpos.zx * 30.0))) - 0.5) * 0.35 * (1.0 - puddle) * (1.0 - wet * 0.5);
	nm.xy += vec2(cracks * 0.3);
	NORMAL_MAP = normalize(nm) * 0.5 + 0.5;
}
