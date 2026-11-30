shader_type spatial;
// OSM land use overlays (parks, fields, parking, piazzas...). Flat polygons on
// the ground, drawn with a view-ray depth bias instead of a height offset.
// COLOR.rgb = base tint, UV = area-local metres (aligned to the area's main
// axis), UV2 = (kind, layer).
render_mode diffuse_lambert, specular_disabled;

#include "res://shaders/geo/city_common.gdshaderinc"

uniform float radius = 700.0;
uniform vec3 shadow_fill : source_color = vec3(0.24, 0.28, 0.52);

varying vec3 v_wpos;
varying vec3 v_col;
varying vec2 v_local;
varying flat int v_kind;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_col = COLOR.rgb;
	v_local = UV;
	v_kind = int(UV2.x + 0.5);
	POSITION = c_biased_position(PROJECTION_MATRIX, MODELVIEW_MATRIX, VERTEX, UV2.y);
}

void fragment() {
	vec2 xz = v_wpos.xz;
	float mid = c_fbm(xz * 0.12 + vec2(2.0, 5.0));
	float fine = c_vnoise(xz * 1.7);
	vec3 col = v_col;
	if (v_kind == 5 || v_kind == 6) {
		// park / forest: lusher painterly grass
		vec3 g = mix(c_grass(xz), v_col, 0.55);
		col = g * (0.9 + 0.2 * fine);
	} else if (v_kind == 4) {
		// farmland rows along the field axis
		float rows = 0.5 + 0.5 * sin(v_local.x * 2.4);
		col = mix(v_col, v_col * 0.78, rows) * (0.92 + 0.16 * mid);
	} else if (v_kind == 8) {
		// pitch: mowing stripes and a white touchline feel
		float st = step(0.5, fract(v_local.x / 6.0));
		col = v_col * (0.92 + 0.12 * st) * (0.95 + 0.1 * fine);
	} else if (v_kind == 9) {
		// parking: asphalt with bay lines across the long axis
		float bay = 1.0 - smoothstep(0.04, 0.08, abs(fract(v_local.x / 2.6) - 0.5) * 2.6);
		float lane = step(fract(v_local.y / 14.0), 0.36);
		col = v_col * (0.9 + 0.15 * mid);
		col = mix(col, vec3(0.86, 0.85, 0.80), bay * lane * 0.85);
	} else if (v_kind == 10) {
		// piazza paving: stone slabs
		vec2 g = fract(xz / vec2(0.9, 0.6) + vec2(step(0.5, fract(xz.y / 1.2)) * 0.5, 0.0));
		float joint = smoothstep(0.03, 0.08, min(min(g.x, 1.0 - g.x) * 0.9, min(g.y, 1.0 - g.y) * 0.6));
		float tone = c_hash12(floor(xz / vec2(0.9, 0.6)));
		col = v_col * (0.88 + 0.16 * tone) * mix(0.82, 1.0, joint);
	} else {
		// residential / industrial / commercial / sand: soft tint over town ground
		col = mix(c_town(xz), v_col, 0.5) * (0.94 + 0.12 * fine);
	}
	// Blend into the plain ground near the clipped rim.
	float rim = smoothstep(radius + 15.0, radius + 55.0, length(xz));
	col = mix(col, c_grass(xz), rim);
	ALBEDO = c_lin(col);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float lit = ndl * ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR * lit / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		SPECULAR_LIGHT += shadow_fill * 0.02 * (1.0 - smoothstep(0.0, 0.25, lit));
	}
}
