shader_type spatial;
// One material for every road-ish surface of the OSM town (osm_roads.gd):
// painterly warm asphalt with lane markings, piazza paving, footways, gravel
// paths, red cycle lanes, dirt tracks, sidewalks, curbs and bridge parapets.
// Per vertex: COLOR = (style, lanes, flags, layer) / 255; UV = (lateral m,
// arclength m); UV2 = (distance past the junction cut m, half width m).
// Flat ribbons on y = 0 are ordered by a view-ray depth bias (layer).
render_mode diffuse_lambert, specular_disabled;

#include "res://shaders/geo/city_common.gdshaderinc"

uniform vec3 paint : source_color = vec3(0.93, 0.91, 0.85);
uniform vec3 shadow_fill : source_color = vec3(0.24, 0.28, 0.52);
// Weather globals (scripts/weather/sky_driver.gd): wet asphalt goes dark and shiny, with
// puddles; snow dusts the roads.
global uniform float wx_wet;
global uniform float wx_snow;
global uniform float wx_daylight;

varying vec3 v_wpos;
varying vec2 v_uv;
varying vec2 v_uv2;
varying flat int v_style;
varying flat int v_lanes;
varying flat int v_flags;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_uv = UV;
	v_uv2 = UV2;
	v_style = int(COLOR.r * 255.0 + 0.5);
	v_lanes = int(COLOR.g * 255.0 + 0.5);
	v_flags = int(COLOR.b * 255.0 + 0.5);
	POSITION = c_biased_position(PROJECTION_MATRIX, MODELVIEW_MATRIX, VERTEX, COLOR.a * 255.0);
}

float band(float x, float half_w) {
	float aa = fwidth(x) * 0.8;
	return 1.0 - smoothstep(half_w - aa, half_w + aa, abs(x));
}

vec3 slabs(vec2 p, vec2 size, vec3 base, float joint_dark) {
	vec2 cell = p / size;
	cell.x += step(0.5, fract(cell.y * 0.5)) * 0.5;
	vec2 g = fract(cell);
	vec2 aa = fwidth(cell) * 1.2;
	float jx = smoothstep(0.0, 0.04 + aa.x, min(g.x, 1.0 - g.x));
	float jy = smoothstep(0.0, 0.04 + aa.y, min(g.y, 1.0 - g.y));
	float tone = c_hash12(floor(cell));
	return base * (0.94 + 0.08 * tone) * mix(joint_dark, 1.0, jx * jy);
}

void fragment() {
	vec2 xz = v_wpos.xz;
	float lat = v_uv.x;
	float s = v_uv.y;
	float jd = v_uv2.x;
	float hw = v_uv2.y;
	float big = c_fbm(xz * 0.06);
	float mid = c_fbm(xz * 0.3 + vec2(4.0, 1.0));
	float fine = c_vnoise(xz * 4.0);
	vec3 col;
	int st = v_style;

	if (st <= 4 || st == 11) {
		vec3 base = st == 1 ? vec3(0.55, 0.53, 0.52) : st == 2 ? vec3(0.58, 0.56, 0.54)
			: st == 3 ? vec3(0.61, 0.59, 0.56) : st == 4 ? vec3(0.64, 0.61, 0.57) : vec3(0.66, 0.61, 0.54);
		col = base * (0.86 + 0.22 * big) * (0.95 + 0.1 * fine);
		// patched repairs and darker tyre tracks
		col *= 1.0 - 0.08 * smoothstep(0.62, 0.66, c_vnoise(xz * 0.09 + vec2(9.0)));
		float lane_c = abs(fract((lat + hw) / 3.2) - 0.5);
		col *= 1.0 - 0.05 * smoothstep(0.35, 0.15, abs(lane_c - 0.25));
		// dusty, broken edges
		col = mix(col, vec3(0.55, 0.49, 0.41), smoothstep(hw - 0.25, hw, abs(lat)) * 0.6 * mid);
		if (st == 11) {
			col = slabs(vec2(lat, s), vec2(0.5, 0.25), vec3(0.58, 0.52, 0.46), 0.8);
		}
		// markings
		float mk = 0.0;
		bool zebra = (v_flags & 2) != 0;
		float line_start = zebra ? 3.6 : 0.0;
		if (jd > line_start) {
			if ((v_flags & 4) != 0) {
				mk = max(mk, band(abs(lat) - (hw - 0.35), 0.065));
			}
			if ((v_flags & 8) != 0) {
				float dash = step(fract(s / 12.0), 0.375);
				if ((v_flags & 1) == 0 && st == 1) dash = 1.0;  // continuous on main roads
				if ((v_flags & 1) == 0 && v_lanes >= 4) {
					mk = max(mk, band(lat, 0.07) + band(abs(lat) - hw * 0.5, 0.06) * step(fract(s / 12.0), 0.375));
				} else {
					mk = max(mk, band(lat, 0.065) * dash);
				}
			}
		}
		if (zebra && jd > 0.4 && jd < 3.4 && abs(lat) < hw - 0.3) {
			mk = max(mk, step(0.5, fract((lat + hw) / 1.0)));
		}
		mk *= 0.72 + 0.28 * smoothstep(0.25, 0.6, fine);
		col = mix(col, paint, clamp(mk, 0.0, 1.0) * 0.92);
	} else if (st == 5) {
		// dirt track (terrain.gdshader palette)
		vec3 dirt = mix(vec3(0.56, 0.41, 0.30), vec3(0.42, 0.30, 0.22), c_fbm(xz * 0.7) * 0.6);
		float rut = exp(-pow((abs(lat) - 0.95) / 0.38, 2.0));
		dirt = mix(dirt, vec3(0.36, 0.26, 0.19), rut * 0.5);
		float crown = (1.0 - smoothstep(0.15, 0.45, abs(lat))) * smoothstep(0.55, 0.8, mid);
		dirt = mix(dirt, c_grass(xz) * 0.85, crown * 0.6);
		col = mix(dirt, c_grass(xz), smoothstep(hw - 0.7, hw, abs(lat) + (mid - 0.5) * 0.6));
	} else if (st == 6) {
		// pedestrian street: herringbone-ish stone setts
		col = slabs(vec2(s, lat), vec2(0.8, 0.5), vec3(0.70, 0.63, 0.54), 0.78);
		col *= 0.94 + 0.1 * big;
	} else if (st == 7) {
		col = slabs(vec2(lat, s), vec2(1.0, 0.5), vec3(0.73, 0.68, 0.60), 0.85);
	} else if (st == 8) {
		vec3 g = mix(vec3(0.72, 0.62, 0.47), vec3(0.62, 0.52, 0.39), mid) * (0.9 + 0.2 * fine);
		col = mix(g, c_grass(xz), smoothstep(hw - 0.4, hw, abs(lat) + (mid - 0.5) * 0.4));
	} else if (st == 9) {
		col = vec3(0.62, 0.33, 0.26) * (0.9 + 0.15 * big) * (0.95 + 0.1 * fine);
		col = mix(col, paint, band(abs(lat) - (hw - 0.15), 0.05) * 0.85);
	} else if (st == 10) {
		float stp = fract(s / 0.32);
		col = vec3(0.76, 0.72, 0.66) * mix(0.72, 1.0, smoothstep(0.0, 0.12, stp)) * (0.93 + 0.1 * fine);
	} else if (st == 12) {
		// sidewalk: concrete slabs, darker near the outer edge
		col = slabs(vec2(lat, s), vec2(0.85, 0.85), vec3(0.72, 0.68, 0.62), 0.82);
		col *= 0.95 + 0.08 * big;
	} else if (st == 13) {
		// curb stone
		col = vec3(0.80, 0.78, 0.73) * (0.92 + 0.1 * fine) * mix(0.85, 1.0, smoothstep(0.0, 0.03, v_uv.x));
	} else {
		// bridge parapet: warm brick/stone
		vec2 b = vec2(s, lat) / vec2(1.2, 0.4);
		b.x += step(0.5, fract(b.y * 0.5)) * 0.5;
		vec2 g = fract(b);
		float joint = smoothstep(0.0, 0.03, min(g.x, 1.0 - g.x)) * smoothstep(0.0, 0.06, min(g.y, 1.0 - g.y));
		col = vec3(0.84, 0.78, 0.68) * (0.93 + 0.1 * c_hash12(floor(b))) * mix(0.85, 1.0, joint);
	}
	float gloss = 0.0;
	if (wx_wet > 0.001) {
		bool paved = st <= 4 || st == 6 || st == 7 || st >= 9;
		float wet = wx_wet * (paved ? 1.0 : 0.7);
		col *= 1.0 - wet * (paved ? 0.38 : 0.3);
		float pud = smoothstep(0.58, 0.7, c_fbm(xz * 0.18 + vec2(3.0, 9.0)) + (fine - 0.5) * 0.06) * smoothstep(0.35, 0.9, wx_wet);
		vec3 sky_refl = mix(vec3(0.05, 0.06, 0.09), vec3(0.58, 0.63, 0.7), wx_daylight);
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
		col = mix(col, col * 0.85 + sky_refl * fres * 0.5, wet * (paved ? 0.6 : 0.3));
		col = mix(col, col * 0.5 + sky_refl * (0.2 + 0.6 * fres), pud * (paved ? 0.8 : 0.5));
		gloss = clamp(wet * (paved ? 0.55 : 0.2) + pud * 0.45, 0.0, 1.0);
	}
	if (wx_snow > 0.001) {
		float cover = clamp(wx_snow * 1.4 + (mid - 0.5) * 0.5 - 0.15, 0.0, 1.0);
		cover *= 1.0 - 0.5 * exp(-pow((abs(lat) - 0.95) / 0.5, 2.0));   // tyre tracks
		col = mix(col, vec3(0.9, 0.92, 0.96), cover * 0.9);
		gloss *= 1.0 - cover;
	}
	ALBEDO = c_lin(col);
	ROUGHNESS = 0.95 - gloss * 0.9;
	SPECULAR = 0.0;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float lit = ndl * ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR * lit / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		SPECULAR_LIGHT += shadow_fill * 0.02 * (1.0 - smoothstep(0.0, 0.25, lit));
	}
	// Wet sheen: sun glare and headlight streaks on wet asphalt.
	float gloss = clamp((0.95 - ROUGHNESS) / 0.9, 0.0, 1.0);
	if (gloss > 0.001) {
		float spec = pow(clamp(dot(reflect(-LIGHT, NORMAL), VIEW), 0.0, 1.0), mix(10.0, 80.0, gloss));
		SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec * gloss;
	}
}
