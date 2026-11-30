shader_type spatial;
// Tree trunks of the vegetation layers (scripts/trips/scene_vegetation.gd, scripts/world/forest.gd):
// a textured bark like a StandardMaterial3D (albedo texture * colour, rough, no metal), plus the
// same per-tree near_cut / far_cut handover as foliage.gdshader so the trunk switches layer
// together with its crown (no doubled or missing trunks). Distances to veg_eye (main camera).

uniform sampler2D bark_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness = 1.0;
uniform float near_cut = 0.0;
uniform float far_cut = 0.0;
global uniform vec3 veg_eye;

void vertex() {
	float d = distance(MODEL_MATRIX[3].xyz, veg_eye);
	if ((far_cut > 0.0 && d > far_cut) || d < near_cut) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = albedo.rgb * texture(bark_tex, UV).rgb;
	ROUGHNESS = roughness;
}
