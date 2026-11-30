shader_type spatial;
// Roofs of the OSM town: terracotta coppi (curved clay tiles running down the
// slope), corrugated metal for sheds/industry, gravel for flat roofs, dark
// wood soffits. COLOR = (sRGB, style / 15: 0 flat, 1 tiles, 2 metal);
// UV = (metres along the eave, metres up the slope).
render_mode diffuse_lambert, specular_disabled, cull_disabled;

#include "res://shaders/geo/city_common.gdshaderinc"

varying vec3 v_wpos;
varying vec3 v_col;
varying vec2 v_uv;
varying flat int v_style;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_col = COLOR.rgb;
	v_uv = UV;
	v_style = int(COLOR.a * 15.0 + 0.5);
}

void fragment() {
	vec3 col = v_col;
	vec2 uv = v_uv;
	float big = c_fbm(v_wpos.xz * 0.2);
	if (v_style == 1) {
		vec2 cell = vec2(uv.x / 0.24, uv.y / 0.4);
		float ch = abs(fract(cell.x) - 0.5) * 2.0;          // 0 crest .. 1 trough
		float course = fract(cell.y);
		float tone = c_hash12(floor(cell));
		col *= 0.82 + 0.3 * tone * 0.6;
		col *= mix(1.08, 0.72, ch * ch);
		col *= mix(0.78, 1.0, smoothstep(0.0, 0.18, course));
		// lichen / soot patches
		col = mix(col, vec3(0.42, 0.40, 0.33), smoothstep(0.62, 0.8, big) * 0.35);
	} else if (v_style == 2) {
		float rib = abs(fract(uv.x / 0.6) - 0.5) * 2.0;
		col *= 0.84 + 0.18 * smoothstep(0.75, 0.95, rib);
		col *= 0.92 + 0.12 * big;
	} else {
		float g = c_vnoise(v_wpos.xz * 1.5);
		col *= (0.95 + 0.07 * g) * (0.93 + 0.1 * big);
	}
	ALBEDO = c_lin(col);
	ROUGHNESS = 0.9;
	SPECULAR = 0.0;
}
