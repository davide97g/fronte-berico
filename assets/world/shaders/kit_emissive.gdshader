shader_type spatial;
// Light-emitting surfaces of the city kit (scripts/track/kit.gd):
//  - SignPanel (UV 0..1 per panel, (0,0) top-left; UV2 = panel size in m): original signage.
//    INSTANCE_CUSTOM.y picks the mode: 0 procedural glyph signs (each panel its own style:
//    lightbox with dark characters, neon characters on black, saturated LED box, scrolling
//    marquee), 1 plain lit lightbox (a Label3D carries the text), 2 dark backing with a neon
//    rim (neon Label3D on top), 3 green expressway board, 4 blue city sign, 5 LED screen.
//    No real words: the glyphs are random stroke patterns that only read as "lettering".
//  - Emissive (UV2 = (-1, 0)): warm downlights / strips; high up (crowns) they hue-cycle.
//  - LightRed (UV2 = (-2, 0)): aviation lights, slow blink.
// Per instance: INSTANCE_CUSTOM = (seed, sign mode, hue, unused). Each panel gets its own hash
// from its centre (computed per vertex from UV / UV2), so panels on one building differ.

#include "res://assets/world/shaders/kit_lod.gdshaderinc"

uniform float sign_energy = 2.4;
uniform float neon_energy = 6.0;

varying float seed;
varying flat int mode;
varying float hue;
varying float ph;
varying flat int kind;
varying float wy;

float h1(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

float h3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

vec3 hsv(float h, float s, float v) {
	vec3 k = clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
	return v * mix(vec3(1.0), k, s);
}

// distance-ish coverage of a bar from a to b (cell space), thickness t
float bar(vec2 p, vec2 a, vec2 b, float t, float soft) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float k = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0.0, 1.0);
	float d = length(pa - ba * k);
	return 1.0 - smoothstep(t, t + soft, d);
}

// Random kanji-like glyph in a unit cell: horizontal / vertical / diagonal strokes on a 5x5 grid.
float glyph(vec2 g, float id, float soft) {
	if (g.x < 0.0 || g.x > 1.0 || g.y < 0.0 || g.y > 1.0) {
		return 0.0;
	}
	float t = 0.055;
	float cov = 0.0;
	for (int r = 0; r < 5; r++) {
		float fr = float(r);
		if (h1(id * 7.1 + fr) < 0.42) {
			float y = 0.12 + 0.19 * fr;
			float x0 = 0.12 + 0.34 * step(0.6, h1(id * 3.3 + fr + 9.0));
			float x1 = 0.88 - 0.34 * step(0.6, h1(id * 5.7 + fr + 4.0));
			cov = max(cov, bar(g, vec2(x0, y), vec2(x1, y), t, soft));
		}
		if (h1(id * 9.7 + fr + 20.0) < 0.36) {
			float x = 0.12 + 0.19 * fr;
			float y0 = 0.1 + 0.36 * step(0.6, h1(id * 2.9 + fr + 31.0));
			float y1 = 0.9 - 0.36 * step(0.65, h1(id * 4.1 + fr + 17.0));
			cov = max(cov, bar(g, vec2(x, y0), vec2(x, y1), t, soft));
		}
	}
	if (h1(id * 1.3 + 50.0) < 0.35) {
		cov = max(cov, bar(g, vec2(0.5, 0.55), vec2(0.15, 0.1), t, soft));
	}
	if (h1(id * 1.7 + 60.0) < 0.35) {
		cov = max(cov, bar(g, vec2(0.5, 0.55), vec2(0.85, 0.1), t, soft));
	}
	return cov;
}

void vertex() {
	seed = INSTANCE_CUSTOM.x;
	mode = int(INSTANCE_CUSTOM.y + 0.5);
	hue = INSTANCE_CUSTOM.z;
	wy = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
	kind = UV2.x > 0.0 ? 0 : (UV2.x > -1.5 ? 1 : 2);
	vec3 side = abs(NORMAL.y) < 0.9 ? normalize(cross(vec3(0.0, 1.0, 0.0), NORMAL)) : vec3(1.0, 0.0, 0.0);
	vec3 centre = VERTEX - (UV.x - 0.5) * UV2.x * side + (UV.y - 0.5) * UV2.y * vec3(0.0, 1.0, 0.0);
	vec3 o = MODEL_MATRIX[3].xyz;
	ph = h3(floor(centre * 4.0 + 0.5) + vec3(seed * 97.0 + o.x * 0.13, o.z * 0.07, 3.0));
	if (kit_lod_hidden(MODEL_MATRIX, INV_VIEW_MATRIX)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec3 albedo = vec3(0.05);
	vec3 emit = vec3(0.0);
	float rough = 0.3;
	if (kind == 1) {
		// downlights, LED strips, crown bands
		vec3 c = vec3(1.0, 0.86, 0.66);
		float e = 4.0;
		if (wy > 28.0) {
			c = hsv(hue + TIME * 0.015 + seed * 0.3, 0.75, 1.0);
			e = 3.5;
		}
		emit = c * e;
		albedo = c * 0.3;
	} else if (kind == 2) {
		float on = step(fract(TIME * 0.55 + seed * 7.0 + ph), 0.45);
		emit = vec3(1.0, 0.05, 0.03) * mix(0.25, 9.0, on);
		albedo = vec3(0.5, 0.02, 0.02);
	} else {
		vec2 sz = max(UV2, vec2(0.05));
		vec2 p = vec2(UV.x, 1.0 - UV.y) * sz;          // metres from the bottom-left
		vec2 uvn = vec2(UV.x, 1.0 - UV.y);
		float edge = min(min(p.x, sz.x - p.x), min(p.y, sz.y - p.y));
		float pal = fract(ph * 7.31 + hue);
		vec3 neon = hsv(pal < 0.3 ? 0.92 + pal * 0.2 : (pal < 0.55 ? 0.5 : (pal < 0.75 ? 0.13 : (pal < 0.9 ? 0.75 : 0.0))), 0.85, 1.0);
		if (mode == 1) {
			// plain lightbox, faintly tinted, brighter centre, dark rim
			vec3 bg = mix(vec3(1.0, 0.97, 0.9), neon, 0.18 + 0.2 * step(0.6, ph));
			float grad = 0.8 + 0.2 * (1.0 - abs(uvn.y - 0.5) * 2.0);
			float rim = smoothstep(0.02, 0.07, edge);
			emit = bg * grad * rim * sign_energy;
			albedo = bg * 0.6;
		} else if (mode == 2) {
			float rim = 1.0 - smoothstep(0.03, 0.08, edge);
			emit = neon * rim * neon_energy * 0.6 + neon * 0.04;
			albedo = vec3(0.02);
		} else if (mode == 3 || mode == 4) {
			vec3 bg = mode == 3 ? vec3(0.0, 0.3, 0.13) : vec3(0.02, 0.12, 0.42);
			float border = 1.0 - smoothstep(0.05, 0.07, abs(edge - 0.09));
			albedo = mix(bg, vec3(0.9), border);
			emit = albedo * 0.55;
			rough = 0.45;
		} else if (mode == 5) {
			float t = TIME * 0.6 + ph * 10.0;
			vec3 a = hsv(ph + t * 0.05, 0.8, 1.0);
			vec3 b = hsv(ph + 0.4 + t * 0.03, 0.9, 1.0);
			float wave = 0.5 + 0.5 * sin(uvn.x * 6.0 + uvn.y * 3.0 - t * 2.0);
			vec2 px = fract(p * 12.0);
			float dots = smoothstep(0.1, 0.25, min(px.x, px.y)) * smoothstep(0.1, 0.25, min(1.0 - px.x, 1.0 - px.y));
			emit = mix(a, b, wave) * (0.6 + 0.4 * dots) * 3.0;
		} else {
			// procedural glyph sign
			bool vert = sz.y > sz.x * 1.3;
			float ch = vert ? sz.x * 0.78 : sz.y * 0.7;
			float along = vert ? sz.y : sz.x;
			float n = max(floor(along * 0.92 / ch), 1.0);
			float used = n * ch;
			float a0 = (along - used) * 0.5;
			vec2 g;
			float idx;
			if (vert) {
				float yy = sz.y - a0 - p.y;            // from the top
				idx = floor(yy / ch);
				g = vec2((p.x - (sz.x - ch) * 0.5) / ch, 1.0 - fract(yy / ch));
				if (yy < 0.0 || idx >= n) { idx = -1.0; }
			} else {
				float style_scroll = step(0.86, ph) * step(sz.x, sz.y * 9.0);
				float xx = p.x - a0 + style_scroll * mod(TIME * 1.6, used + ch * 2.0) - style_scroll * ch;
				xx = style_scroll > 0.5 ? mod(xx, used) : xx;
				idx = floor(xx / ch);
				g = vec2(fract(xx / ch), (p.y - (sz.y - ch) * 0.5) / ch);
				if (xx < 0.0 || idx >= n) { idx = -1.0; }
			}
			float gid = floor(ph * 977.0) + idx * 13.7;
			float soft = 0.02 + 0.4 * fwidth(g.x);
			float cov = idx >= 0.0 ? glyph(g * 1.12 - 0.06, gid, soft) : 0.0;
			float style = fract(ph * 3.7);
			float rim = smoothstep(0.02, 0.06, edge);
			if (style < 0.45) {
				// lightbox: bright pastel ground, dark or red characters
				vec3 bg = mix(vec3(1.0, 0.97, 0.92), neon, 0.15 + 0.5 * step(0.7, fract(ph * 11.0)));
				vec3 ink = fract(ph * 17.0) < 0.3 ? vec3(0.7, 0.03, 0.02) : vec3(0.03, 0.03, 0.06);
				vec3 c = mix(bg, ink, cov);
				emit = c * rim * sign_energy;
				albedo = c * 0.5;
			} else if (style < 0.82) {
				// neon tubes on black: core + halo, occasional flicker
				float halo = idx >= 0.0 ? glyph(g * 1.12 - 0.06, gid, 0.18) : 0.0;
				float fl = fract(ph * 41.0) > 0.92 ? step(0.25, fract(sin(TIME * 13.0 + ph * 50.0) * 7.0)) : 1.0;
				emit = neon * (cov * neon_energy + halo * 0.9) * fl + neon * 0.03;
				albedo = vec3(0.02) + neon * cov * 0.2;
			} else {
				// saturated LED box with white characters
				vec3 c = mix(neon * 0.9, vec3(1.0), cov);
				emit = c * rim * sign_energy * 1.2;
				albedo = c * 0.4;
			}
		}
	}
	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = 0.5;
	EMISSION = emit;
}
