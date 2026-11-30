shader_type spatial;
// OSM town ground: dusty packed earth where buildings are dense (density map
// baked by osm_ground.gd), painterly autumn grass in between, and open golden
// fields fading in past the map radius.
render_mode diffuse_lambert, specular_disabled;

#include "res://shaders/geo/city_common.gdshaderinc"

uniform sampler2D density_tex : filter_linear, repeat_disable;
uniform vec4 density_rect = vec4(-800.0, -800.0, 1600.0, 1600.0); // x, z, w, h
uniform float radius = 700.0;
uniform vec3 shadow_fill : source_color = vec3(0.24, 0.28, 0.52);
uniform float shadow_fill_strength = 0.02;

varying vec3 v_wpos;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 xz = v_wpos.xz;
	vec2 duv = (xz - density_rect.xy) / density_rect.zw;
	float dens = texture(density_tex, duv).r;
	float edge = smoothstep(radius * 0.9, radius + 80.0, length(xz));
	dens *= 1.0 - edge;
	vec3 col = mix(c_grass(xz), c_town(xz), smoothstep(0.08, 0.45, dens));
	// Ploughed field stripes far outside the town.
	float fields = smoothstep(radius + 40.0, radius + 160.0, length(xz));
	float plot = c_hash12(floor(xz / 90.0 + vec2(0.37)));
	float rows = 0.5 + 0.5 * sin((plot > 0.5 ? xz.x : xz.y) * 2.2);
	vec3 field = mix(vec3(0.80, 0.56, 0.28), vec3(0.62, 0.42, 0.24), rows * step(0.55, plot));
	field = mix(field, col, step(plot, 0.25));
	col = mix(col, field, fields * 0.7);
	ALBEDO = c_lin(col);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float lit = ndl * ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR * lit / PI;
	if (LIGHT_IS_DIRECTIONAL) {
		SPECULAR_LIGHT += shadow_fill * shadow_fill_strength * (1.0 - smoothstep(0.0, 0.25, lit));
	}
}
