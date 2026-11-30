shader_type spatial;
// Night window glass for the assets/world building kit (`WindowGlass`, `ShopGlass`), re-packed by
// scripts/track/kit.gd. UV = metres aligned to the wall's window grid, UV2 = grid cell size
// (bay width, storey height) in metres; ShopGlass cells have UV2.x negative. Every cell is a
// room: rooms are lit in clusters along a storey (offices: cool fluorescent with ceiling rows
// and blinds; homes: warm lamps behind curtains; a few TVs flickering, LED accents, dim stair
// lights), dark furniture blocks at sill height, rain running down the glass. Shops: bright
// interiors with shelves and noren. Per instance (MultiMesh): COLOR.a = lit ratio,
// INSTANCE_CUSTOM.x = seed (plus the instance origin), so neighbours never match.

#include "res://assets/world/shaders/kit_lod.gdshaderinc"

uniform vec3 glass_color : source_color = vec3(0.035, 0.045, 0.06);
uniform vec3 mullion_color : source_color = vec3(0.02, 0.022, 0.025);
uniform float stray_ratio : hint_range(0.0, 1.0) = 0.07;
uniform float cluster = 3.0;
uniform float energy = 3.2;
uniform float shop_energy = 5.0;
uniform float night : hint_range(0.0, 1.0) = 1.0;
uniform float mullion_w = 0.05;
uniform vec3 col_office : source_color = vec3(0.86, 0.93, 1.0);
uniform vec3 col_warm : source_color = vec3(1.0, 0.62, 0.3);
uniform vec3 col_home : source_color = vec3(1.0, 0.8, 0.55);
uniform vec3 col_accent : source_color = vec3(1.0, 0.4, 0.8);

varying vec3 obj_n;
varying float inst;
varying float lit_ratio;
varying flat int shop;

float hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash3(vec3(i, 1.0));
	float b = hash3(vec3(i + vec2(1.0, 0.0), 1.0));
	float c = hash3(vec3(i + vec2(0.0, 1.0), 1.0));
	float d = hash3(vec3(i + vec2(1.0, 1.0), 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	obj_n = NORMAL;
	vec3 o = MODEL_MATRIX[3].xyz;
	inst = fract(o.x * 0.0137 + o.z * 0.0311 + o.y * 0.0071) * 97.0 + INSTANCE_CUSTOM.x * 61.0;
	lit_ratio = COLOR.a;
	shop = UV2.x < 0.0 ? 1 : 0;
	if (kit_lod_hidden(MODEL_MATRIX, INV_VIEW_MATRIX)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec2 cell = max(abs(UV2), vec2(0.3));
	vec2 q = UV / cell;
	vec2 c = floor(q);
	vec2 f = fract(q);
	float key = floor(obj_n.x * 7.0 + obj_n.z * 13.0 + 0.5);
	float s = inst;
	float h = hash3(vec3(c, key + s));
	float hc = hash3(vec3(c, key + s + 11.0));
	float hl = hash3(vec3(c, key + s + 23.0));
	float hx = hash3(vec3(c, key + s + 37.0));
	vec2 e = min(f, 1.0 - f) * cell;
	float inside = step(mullion_w, e.x) * step(mullion_w * 1.2, e.y);
	// rain on the glass: drops running down, streaky
	float rain = vnoise(vec2(UV.x * 9.0, UV.y * 1.2 + TIME * 0.35)) * vnoise(vec2(UV.x * 23.0, UV.y * 5.0 + TIME * 0.9));
	rain = smoothstep(0.25, 0.6, rain);
	vec3 emit = vec3(0.0);
	if (shop == 1) {
		float lit = step(h, 0.86);
		vec3 col = hc < 0.5 ? vec3(1.0, 0.9, 0.74) : (hc < 0.85 ? vec3(0.86, 0.95, 1.0) : vec3(1.0, 0.55, 0.75));
		float shelves = 0.75 + 0.25 * step(0.5, fract(f.y * 4.0 + hl));
		float lower = mix(0.65, 1.0, smoothstep(0.15, 0.4, f.y));                // counters / products
		float noren = step(0.78, f.y) * step(0.5, hx);
		vec3 noren_col = hx > 0.75 ? vec3(0.5, 0.05, 0.04) : vec3(0.05, 0.08, 0.3);
		emit = col * lit * shelves * lower * shop_energy * (0.85 + 0.3 * hl);
		emit = mix(emit, noren_col * 1.6 * lit, noren);
	} else {
		float g = hash3(vec3(floor(c.x / cluster), c.y, key + 0.5 + s));
		float lit = max(step(g, lit_ratio) * step(h, 0.86), step(h, stray_ratio));
		vec3 col;
		float level = 0.25 + 1.0 * hl;
		float pattern = 1.0;
		if (hc < 0.42) {
			// office: cool fluorescent, ceiling rows, blinds on some
			col = col_office;
			pattern = 0.55 + 0.45 * smoothstep(0.62, 0.9, f.y);
			if (hx < 0.4) {
				pattern *= 0.55 + 0.45 * step(0.35, fract(f.y * 12.0));
			}
			level = 0.6 + 0.7 * hl;
		} else if (hc < 0.8) {
			// home: warm lamp behind curtains
			col = mix(col_home, col_warm, hx);
			float cl = 0.08 + 0.3 * hash3(vec3(c, s + 51.0));
			float cr = 0.08 + 0.3 * hash3(vec3(c, s + 53.0));
			float curtain = 1.0 - step(cl, f.x) * step(f.x, 1.0 - cr);
			vec3 fabric = hash3(vec3(c, s + 57.0)) < 0.5 ? vec3(0.9, 0.55, 0.35) : vec3(0.55, 0.7, 0.9);
			col = mix(col, fabric * 0.45, curtain);
			pattern = 0.45 + 0.55 * (1.0 - f.y * 0.5) * (0.6 + 0.4 * f.x);
		} else if (hc < 0.9) {
			col = col_warm * vec3(1.0, 0.85, 0.7);
			level *= 0.5;
		} else if (hc < 0.96) {
			// TV: flicker, cool, changing
			float t = TIME * (3.0 + h * 4.0) + h * 40.0;
			col = mix(vec3(0.35, 0.5, 1.0), vec3(0.9, 0.95, 1.0), 0.5 + 0.5 * sin(t * 1.7));
			level = 0.5 + 0.5 * (0.6 + 0.4 * sin(t)) * (0.7 + 0.3 * sin(t * 3.1));
		} else {
			col = hx < 0.5 ? col_accent : vec3(0.55, 0.3, 1.0);
		}
		// furniture / sill blocks
		float furn = step(f.y, 0.22 + 0.12 * hx) * step(0.45, hash3(vec3(floor(f.x * 4.0), c.y, s + 71.0)));
		pattern *= 1.0 - 0.75 * furn;
		// stair-well emergency light (dim green) on a few dark cells
		vec3 dim = vec3(0.15, 0.4, 0.25) * step(0.985, hash3(vec3(c, s + 91.0)));
		emit = col * lit * level * pattern * energy + dim * (1.0 - lit) * 0.6;
	}
	emit *= inside * night * (1.0 - 0.25 * rain);
	ALBEDO = mix(mullion_color, glass_color, inside);
	ROUGHNESS = mix(0.06, 0.22, rain) * inside + 0.4 * (1.0 - inside);
	METALLIC = 0.45 * inside;
	SPECULAR = 0.75;
	EMISSION = emit;
}
