shader_type spatial;
// Raised sidewalks, kerbs and medians (rainy night). UV = metres: x across from the kerb
// (0 at the kerb edge, growing away from the road), y along. UV2.x = style:
// 0 street pavers (small grey / terracotta interlocking blocks) with the yellow tactile
// guide strip, 1 avenue granite slabs + tactile strip, 2 planted median (granite edging,
// clipped low hedge), 3 kerb stone (granite blocks every 1 m), 4 plain concrete (harbour,
// docks, side roads, lots), 5 tactile warning pad (dots) at crossings.
// UV2.y = tactile strip offset from the kerb (m), 0 = none.

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float grout(vec2 p, vec2 size, float w) {
	vec2 g = abs(fract(p / size + 0.5) - 0.5) * size;
	return 1.0 - smoothstep(w * 0.5, w, min(g.x, g.y));
}

varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	int style = int(UV2.x + 0.5);
	float tact = UV2.y;
	vec2 uv = UV;
	vec3 col = vec3(0.2);
	float rough = 0.6;
	vec3 nm = vec3(0.0, 0.0, 1.0);
	if (style == 0) {
		// interlocking pavers, running bond, two tones
		vec2 q = vec2(uv.x / 0.2, uv.y / 0.1);
		q.x += step(0.5, fract(q.y * 0.5)) * 0.5;
		vec2 c = floor(q);
		float h = hash(c);
		col = mix(vec3(0.24, 0.23, 0.22), vec3(0.3, 0.2, 0.17), step(0.72, h)) * (0.8 + 0.3 * hash(c + 3.0));
		col *= 1.0 - 0.45 * grout(vec2(q.x * 0.2, q.y * 0.1), vec2(0.2, 0.1), 0.012);
		rough = 0.55;
	} else if (style == 1) {
		vec2 c = floor(uv / 0.6);
		col = vec3(0.31, 0.31, 0.32) * (0.85 + 0.25 * hash(c)) * (0.9 + 0.2 * vnoise(uv * 3.0));
		col *= 1.0 - 0.5 * grout(uv, vec2(0.6, 0.6), 0.01);
		rough = 0.4;
	} else if (style == 2) {
		float edge = step(uv.x, 0.25) + step(UV2.y - 0.25, uv.x) * step(0.5, UV2.y);
		vec3 hedge = vec3(0.025, 0.06, 0.03) * (0.6 + 0.8 * vnoise(wpos.xz * 2.5)) * (0.7 + 0.5 * vnoise(wpos.xz * 9.0));
		col = mix(hedge, vec3(0.33, 0.33, 0.34), clamp(edge, 0.0, 1.0));
		rough = mix(0.8, 0.4, clamp(edge, 0.0, 1.0));
		tact = 0.0;
	} else if (style == 3) {
		float blk = grout(vec2(uv.y, 0.5), vec2(1.0, 10.0), 0.012);
		col = vec3(0.42, 0.42, 0.43) * (0.85 + 0.2 * vnoise(uv * vec2(2.0, 6.0))) * (1.0 - 0.4 * blk);
		rough = 0.45;
		tact = 0.0;
	} else if (style == 4) {
		col = vec3(0.23, 0.23, 0.235) * (0.75 + 0.35 * vnoise(wpos.xz * 1.3)) * (0.9 + 0.15 * vnoise(wpos.xz * 11.0));
		col *= 1.0 - 0.35 * grout(uv, vec2(3.0, 3.0), 0.01);
		rough = 0.7;
		tact = 0.0;
	} else if (style == 5) {
		vec2 d = fract(uv / 0.075) - 0.5;
		float dot_ = 1.0 - smoothstep(0.22, 0.3, length(d));
		col = vec3(0.75, 0.55, 0.05) * (0.85 + 0.25 * dot_);
		col *= 1.0 - 0.4 * grout(uv, vec2(0.3, 0.3), 0.01);
		rough = 0.5;
		tact = 0.0;
	}
	// yellow tactile guide strip (linear bars along the walking direction)
	if (tact > 0.0 && uv.x > tact && uv.x < tact + 0.3) {
		float bars = step(0.5, fract((uv.x - tact) / 0.075));
		col = vec3(0.78, 0.56, 0.05) * (0.8 + 0.2 * bars);
		col *= 1.0 - 0.4 * grout(vec2(uv.x - tact, uv.y), vec2(0.3, 0.3), 0.01);
		rough = 0.5;
	}
	// rain: darker, glossy, puddles where the slabs sag
	float puddle = smoothstep(0.55, 0.68, vnoise(wpos.xz * 0.35) * 0.6 + vnoise(wpos.xz * 1.1) * 0.4);
	col *= 0.62;
	ALBEDO = col;
	ROUGHNESS = mix(rough * 0.55, 0.04, puddle);
	SPECULAR = 0.6;
	vec2 rp = wpos.xz * 2.0 + vec2(TIME * 0.25, TIME * 0.18);
	nm.xy = (vec2(vnoise(rp * 3.0), vnoise(rp.yx * 3.2 + 5.0)) - 0.5) * 0.12 * puddle;
	NORMAL_MAP = normalize(nm) * 0.5 + 0.5;
}
