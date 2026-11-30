shader_type spatial;
// Procedural facades for the OSM town (osm_buildings.gd). One material for all
// walls; per vertex: COLOR = (wall sRGB, type / 15), UV = (u in window cells,
// v metres), UV2 = (cells on this wall + seed, eave + 1000 * round(10 * floor_h)).
// Archetypes: 0 house, 1 apartments, 2 shop, 3 office, 4 industrial, 5 church,
// 6 civic/school, 7 garage/shed, 8 historic, 9 generic, 10 bell tower.
// Italian touches: plaster mottling, stone plinth, wooden shutters (persiane),
// shop fronts with awnings, arched windows, brick and stone. A few windows glow.
render_mode diffuse_lambert, specular_schlick_ggx;

#include "res://shaders/geo/city_common.gdshaderinc"

uniform float lit_amount = 0.14;
global uniform float wx_daylight;
uniform vec3 shadow_fill : source_color = vec3(0.24, 0.28, 0.52);

varying vec3 v_wpos;
varying vec3 v_col;
varying vec2 v_uv;
varying flat int v_type;
varying flat float v_cells;
varying flat float v_seed;
varying flat float v_eave;
varying flat float v_fh;

float spacing(int t) {
	return t == 0 ? 3.2 : t == 1 ? 3.0 : t == 2 ? 3.6 : t == 3 ? 2.0 : t == 4 ? 6.0
		: t == 5 ? 5.0 : t == 6 ? 3.6 : t == 7 ? 3.0 : t == 8 ? 3.4 : t == 9 ? 3.2 : 1.0;
}

float h1(vec2 p) {
	return c_hash12(p * 1.37 + vec2(3.1, 7.7));
}

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_col = COLOR.rgb;
	v_uv = UV;
	v_type = int(COLOR.a * 15.0 + 0.5);
	v_cells = floor(UV2.x + 0.001);
	v_seed = fract(UV2.x + 0.001);
	float q = floor(UV2.y / 1000.0);
	v_fh = max(q / 10.0, 1.0);
	v_eave = UV2.y - q * 1000.0;
}

void fragment() {
	int t = v_type;
	float u = v_uv.x;
	float v = v_uv.y;
	float spc = spacing(t);
	float um = u * spc;
	vec3 wall = v_col;
	float seed = v_seed;

	// --- wall material
	float mott = c_fbm(vec2(um * 0.35, v * 0.35) + vec2(seed * 40.0));
	wall *= 0.9 + 0.16 * mott;
	if (t == 8 && seed < 0.55 || (t == 7 && seed < 0.3)) {
		// brick
		vec2 b = vec2(um / 0.5, v / 0.17);
		b.x += step(0.5, fract(b.y * 0.5)) * 0.5;
		vec2 g = fract(b);
		float j = smoothstep(0.0, 0.08, min(g.x, 1.0 - g.x)) * smoothstep(0.0, 0.14, min(g.y, 1.0 - g.y));
		wall *= (0.86 + 0.22 * c_hash12(floor(b))) * mix(0.8, 1.0, j);
	} else if (t == 5 || t == 10 || (t == 8)) {
		// dressed stone courses
		vec2 b = vec2(um / 0.9, v / 0.45);
		b.x += step(0.5, fract(b.y * 0.5)) * 0.5;
		vec2 g = fract(b);
		float j = smoothstep(0.0, 0.02, min(g.x, 1.0 - g.x)) * smoothstep(0.0, 0.04, min(g.y, 1.0 - g.y));
		wall *= (0.95 + 0.07 * c_hash12(floor(b))) * mix(0.92, 1.0, j);
	} else if (t == 4) {
		// corrugated metal cladding
		wall *= 0.86 + 0.14 * smoothstep(0.2, 0.6, abs(fract(um / 0.5) - 0.5) * 2.0);
	} else if (t == 3) {
		// office panels
		float pj = min(abs(fract(um / 2.0) - 0.5), abs(fract(v / 3.5) - 0.5));
		wall *= 0.92 + 0.08 * smoothstep(0.47, 0.5, 0.5 - pj);
	}
	// weathering: darker near the ground, rain streaks below the eave
	wall *= 0.86 + 0.14 * smoothstep(0.0, 2.0, v);
	wall *= 1.0 - 0.06 * smoothstep(0.55, 0.9, c_vnoise(vec2(um * 1.3, v * 0.08)));

	float eave = v_eave;
	bool italian = t == 0 || t == 1 || t == 2 || t == 6 || t == 8 || t == 9;
	// plinth (zoccolatura) in stone
	if (italian && v < 0.75) {
		wall = mix(wall, vec3(0.72, 0.68, 0.62) * (0.9 + 0.12 * mott), 0.75);
	}
	// cornice under the eave / parapet coping zone
	if (v > eave - 0.35 && v < eave + 0.05 && t != 4 && t != 7) {
		wall = mix(wall, vec3(0.93, 0.89, 0.80), 0.6) * (v > eave - 0.12 ? 0.82 : 1.0);
	}
	if (v > eave + 0.05) {
		wall *= 0.9;
	}

	vec3 col = wall;
	vec3 emit = vec3(0.0);
	float rough = 0.95;
	float spec = 0.1;

	// --- openings
	float floors = max(1.0, floor(eave / v_fh + 0.5));
	float fl = floor(v / v_fh);
	float fv = fract(v / v_fh);
	float cell = floor(u);
	float fu = fract(u);
	float dx = abs(fu - 0.5) * spc;          // metres from the cell centre
	bool grid = cell >= 0.0 && cell < v_cells && v < eave - 0.25 && fl < floors;
	float cell_h = h1(vec2(cell + seed * 91.0, fl + float(t) * 17.0));
	bool shop_row = (t == 2 || ((t == 1 || t == 9) && seed > 0.55 && floors >= 3.0)) && fl < 0.5;

	// window shape (half width m, bottom, top in floor fraction, arched)
	float ww = 0.62;
	float y0 = 0.3;
	float y1 = 0.82;
	bool arched = false;
	if (t == 3) { ww = 0.92; y0 = 0.14; y1 = 0.9; }
	else if (t == 4) { ww = 1.6; y0 = 0.74; y1 = 0.9; }
	else if (t == 5) { ww = 0.55; y0 = 0.3; y1 = 0.78; arched = true; }
	else if (t == 6) { ww = 0.7; y0 = 0.24; y1 = 0.86; }
	else if (t == 7) { ww = 0.0; }
	else if (t == 8) { ww = 0.55; y0 = 0.3; y1 = 0.8; arched = true; }
	else if (t == 10) { ww = 0.55; arched = true; }

	float glass_m = 0.0;   // 1 inside glass
	float frame_m = 0.0;
	float shutter_m = 0.0;
	float door_m = 0.0;
	float wy = fv * v_fh;  // metres within the floor
	float wy0 = y0 * v_fh;
	float wy1 = y1 * v_fh;

	if (t == 10) {
		// bell tower: tall arched belfry openings near the top, one per face
		wy = v;
		wy0 = eave - 5.2;
		wy1 = eave - 1.4;
		grid = true;
		dx = abs(fu - 0.5) * 4.0;   // tower faces span u 0..1 over ~4-7 m
		ww = 0.7;
	}
	if (grid && shop_row) {
		// shop front: big glass, dark frame, striped awning above
		float sw = spc * 0.42;
		if (dx < sw && v > 0.1 && v < v_fh * 0.72) {
			glass_m = 1.0;
			if (dx > sw - 0.08 || v < 0.18 || v > v_fh * 0.72 - 0.08) frame_m = 1.0;
		}
		if (dx < sw + 0.2 && v > v_fh * 0.74 && v < v_fh * 0.9) {
			float stripe = step(0.5, fract((fu * spc) / 0.4));
			vec3 aw = h1(vec2(seed * 13.0, cell)) < 0.5 ? vec3(0.62, 0.27, 0.20) : vec3(0.27, 0.42, 0.33);
			col = mix(aw, vec3(0.93, 0.90, 0.82), stripe * 0.85);
			col *= mix(0.75, 1.0, smoothstep(v_fh * 0.74, v_fh * 0.9, v));
			grid = false;
		}
	} else if (grid && ww > 0.0) {
		bool door = (t == 0 || t == 1 || t == 6 || t == 8 || t == 9) && fl < 0.5
			&& cell == floor(seed * v_cells);
		if (door) {
			if (dx < 0.65 && v < 2.4) {
				door_m = 1.0;
			} else if (dx < 0.8 && v < 2.55) {
				frame_m = 1.0;
			}
		} else if (t == 4 && fl < 0.5 && mod(cell, 3.0) < 0.5 && v < min(eave * 0.7, 5.0)) {
			// industrial roller door
			if (dx < 2.0) {
				col = vec3(0.62, 0.64, 0.62) * (0.85 + 0.15 * step(0.5, fract(v / 0.25)));
			}
		} else {
			float top_y = wy1;
			bool in_w = dx < ww && wy > wy0 && wy < top_y;
			if (arched && dx < ww && wy >= top_y - ww && wy < top_y + 0.01) {
				in_w = length(vec2(dx, wy - (top_y - ww))) < ww;
			}
			if (in_w) {
				glass_m = 1.0;
				// mullions / frame
				if (dx > ww - 0.07 || wy < wy0 + 0.07 || dx < 0.03 || abs(wy - mix(wy0, top_y, 0.62)) < 0.03) frame_m = 1.0;
				if (t == 3 && (abs(dx - ww * 0.5) < 0.03)) frame_m = 1.0;
			}
			// stone sill + lintel
			if (italian && dx < ww + 0.1 && ((wy > wy0 - 0.1 && wy <= wy0) || (!arched && wy >= top_y && wy < top_y + 0.12))) {
				col = vec3(0.90, 0.87, 0.80) * (0.92 + 0.08 * mott);
			}
			// wooden shutters (persiane) on Italian homes
			bool has_shutters = (t == 0 || t == 1 || t == 9 || t == 8) && h1(vec2(seed * 7.0, 1.0)) < 0.8 && wy > wy0 && wy < top_y;
			if (has_shutters) {
				bool closed = cell_h > 0.72;
				if (closed && in_w) {
					shutter_m = 1.0;
				} else if (dx >= ww && dx < ww * 1.9) {
					shutter_m = 1.0;
				}
			}
		}
	}
	if (glass_m > 0.5) {
		float refl = smoothstep(0.0, 1.0, fv) * 0.15 + 0.1 * c_vnoise(vec2(um * 0.6, v * 0.6));
		vec3 glass = mix(vec3(0.24, 0.29, 0.34), vec3(0.55, 0.64, 0.70), refl + (t == 3 ? 0.3 : 0.08));
		bool lit = cell_h < mix(0.42, lit_amount * 0.4, wx_daylight) && t != 5 && t != 10;
		if (lit) {
			glass = vec3(0.95, 0.72, 0.42);
			emit = vec3(1.0, 0.7, 0.36) * mix(2.2, 0.3, wx_daylight);
		}
		if (t == 10) {
			glass = vec3(0.07, 0.06, 0.06);
		}
		col = glass;
		rough = 0.25;
		spec = 0.5;
		if (frame_m > 0.5) {
			col = t == 3 ? vec3(0.32, 0.34, 0.36) : vec3(0.92, 0.90, 0.84);
			emit = vec3(0.0);
			rough = 0.9;
			spec = 0.1;
		}
	} else if (frame_m > 0.5) {
		col = vec3(0.86, 0.83, 0.76);
	}
	if (door_m > 0.5) {
		col = vec3(0.40, 0.26, 0.17) * (0.85 + 0.2 * step(0.5, fract(fu * spc / 0.3)));
	}
	if (shutter_m > 0.5) {
		float hs = h1(vec2(seed * 3.0, 5.0));
		vec3 sc = hs < 0.5 ? vec3(0.36, 0.50, 0.36) : hs < 0.8 ? vec3(0.55, 0.38, 0.26) : vec3(0.60, 0.64, 0.56);
		float slat = 0.8 + 0.2 * step(0.5, fract(wy / 0.09));
		col = sc * slat;
		emit = vec3(0.0);
		rough = 0.9;
		spec = 0.1;
	}

	ALBEDO = c_lin(col);
	EMISSION = emit;
	ROUGHNESS = rough;
	SPECULAR = spec;
}
