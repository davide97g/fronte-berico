shader_type spatial;
// Rivers, canals and lakes for the OSM town: the look of water.gdshader
// (teal-to-deep, fresnel sky tint, drifting ripple bands, sun glints) made
// opaque and depth-biased so it lies flat on the y = 0 ground without
// z-fighting. UV.x = lateral position (-1..1) on river ribbons (0 on areas),
// UV2 = (unused, layer).
render_mode diffuse_lambert, cull_disabled, specular_schlick_ggx;

#include "res://shaders/geo/city_common.gdshaderinc"

uniform vec3 shallow_color : source_color = vec3(0.36, 0.62, 0.66);
uniform vec3 deep_color : source_color = vec3(0.12, 0.30, 0.42);
uniform vec3 sky_color : source_color = vec3(0.70, 0.82, 0.92);
uniform vec3 foam_color : source_color = vec3(0.92, 0.95, 0.97);
uniform vec3 bank_color : source_color = vec3(0.52, 0.47, 0.33);

varying vec3 v_wpos;
varying float v_lat;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_lat = UV.x;
	POSITION = c_biased_position(PROJECTION_MATRIX, MODELVIEW_MATRIX, VERTEX, UV2.y);
}

void fragment() {
	float t = TIME;
	vec2 p = v_wpos.xz;
	float n1 = c_vnoise(p * 0.35 + vec2(t * 0.12, t * 0.05));
	float n2 = c_vnoise(p * 0.9 - vec2(t * 0.08, t * 0.15));
	float ripple = n1 * 0.6 + n2 * 0.4;
	float edge = abs(v_lat);
	float depth = c_fbm(p * 0.02);
	vec3 col = mix(deep_color, shallow_color, clamp(smoothstep(0.55, 1.0, edge) * 0.8 + depth * 0.35 + (ripple - 0.5) * 0.2, 0.0, 1.0));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	col = mix(col, sky_color, fres * 0.6);
	float bands = smoothstep(0.62, 0.68, ripple) * (1.0 - smoothstep(0.68, 0.76, ripple));
	col = mix(col, foam_color, bands * 0.35);
	// muddy bank on river ribbons
	col = mix(col, bank_color, smoothstep(0.9, 0.98, edge));
	ALBEDO = col;
	ROUGHNESS = 0.08 + ripple * 0.12;
	SPECULAR = 0.6;
}
