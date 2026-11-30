shader_type spatial;
// Far trees (scripts/world/tree_impostor.gd): a closed low-poly crown lathed from the LOD
// mesh's foliage, opaque (no alpha cutout, early-z works), no wind. Same colour model and
// light() as foliage.gdshader so the switch from the LOD cards at ~380 m does not pop:
// ALBEDO = instance tint (MultiMesh colour, multiplied into COLOR) * ring shade * leaf mean.
render_mode specular_disabled;

uniform float leaf = 0.5;            // leaf texture mean (linear) * the cards' baked shade
uniform float wrap = 0.55;
uniform float translucency = 0.55;
uniform vec3 shadow_tint : source_color = vec3(0.55, 0.6, 0.8);
uniform float hue_jitter = 0.08;
// instances nearer than near_cut collapse to a point: the LOD cards (foliage.gdshader far_cut) draw
// them; past far_cut (> 0) they are gone, shrinking in over the last fade_band metres before it.
// Distances to veg_eye (main camera), like foliage.gdshader.
uniform float near_cut = 0.0;
uniform float far_cut = 0.0;
uniform float fade_band = 150.0;
global uniform vec3 veg_eye;
// far forest thinning: past thin_start a growing share of trees (to 1 - thin_keep at thin_end)
// collapses, the survivors grow by 1/sqrt(keep) so the canopy keeps its coverage
uniform float thin_start = 700.0;
uniform float thin_end = 1500.0;
uniform float thin_keep = 0.4;
global uniform float wx_snow;
global uniform float wx_wet;

varying vec3 v_tint;
varying float v_up;

void vertex() {
	vec3 inst = MODEL_MATRIX[3].xyz;
	float rnd = fract(sin(dot(inst.xz, vec2(12.9898, 78.233))) * 43758.5453);
	v_tint = COLOR.rgb * vec3(1.0 + hue_jitter * (rnd - 0.5), 1.0, 1.0 - hue_jitter * (rnd - 0.5));
	v_up = NORMAL.y;   // instances are upright (tilt <= 0.05)
	float d = distance(inst, veg_eye);
	float keep = mix(1.0, thin_keep, smoothstep(thin_start, thin_end, d));
	VERTEX *= inversesqrt(keep);
	if (far_cut > 0.0) {
		VERTEX *= smoothstep(far_cut, far_cut - fade_band, d);
	}
	if (d < near_cut || rnd > keep || (far_cut > 0.0 && d > far_cut)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	ALBEDO = v_tint * leaf * (1.0 - 0.12 * wx_wet);
	ALBEDO = mix(ALBEDO, vec3(0.9, 0.93, 0.98), wx_snow * smoothstep(0.1, 0.7, v_up) * 0.75);
	ROUGHNESS = 1.0;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	float back = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0) * translucency * (1.0 - diff * 0.5);
	vec3 lit = LIGHT_COLOR * ATTENUATION;
	vec3 shade = mix(shadow_tint * 0.25, vec3(1.0), diff);
	DIFFUSE_LIGHT += (lit * diff + LIGHT_COLOR * shadow_tint * 0.08 + lit * back * 0.8) * shade / PI;
}
