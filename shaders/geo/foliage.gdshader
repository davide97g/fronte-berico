shader_type spatial;
// Painterly tree / bush foliage made of alpha-cutout leaf-cluster cards.
// - per-instance tint = MultiMesh instance colour (already multiplied into COLOR by Godot;
//   INSTANCE_CUSTOM is unreliable in Compatibility), random from the instance position
// - mesh COLOR.rgb = baked per-card shade (inner cards darker), COLOR.a = flutter weight
// - mesh normals radiate from the canopy centre -> canopies shade as soft blobs
// - wrap diffuse + back-light translucency in light()
// Works in Compatibility (WebGL2) and Forward+.
render_mode cull_disabled, specular_disabled;

uniform sampler2D leaf_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cut : hint_range(0.0, 1.0) = 0.45;
uniform float sway = 0.02;           // trunk-level sway per metre of height
uniform float flutter = 0.06;        // per-card flutter (metres)
uniform float wrap = 0.55;           // diffuse wrap
uniform float translucency = 0.55;
uniform vec3 shadow_tint : source_color = vec3(0.55, 0.6, 0.8);
uniform float hue_jitter = 0.08;
// Per-tree LOD handover (scripts/trips/scene_vegetation.gd): instances farther than far_cut (> 0)
// or nearer than near_cut from the player's eye collapse to a point (no raster work). Neighbouring
// layers use the same thresholds on the same distance, so every tree is drawn by exactly one layer
// (full mesh | LOD cards | impostor) at any distance: nothing vanishes between them. The distance
// is to veg_eye (the main camera, set before each frame), not CAMERA_POSITION_WORLD, which in the
// shadow pass is the light's camera.
uniform float far_cut = 0.0;
uniform float near_cut = 0.0;
global uniform vec3 veg_eye;
// Weather (scripts/weather/sky_driver.gd, project.godot [shader_globals]):
// wind (dir.xz, strength 1 = default breeze, gust 0..1), snow cover 0..1, wetness 0..1.
global uniform vec4 wx_wind;
global uniform float wx_snow;
global uniform float wx_wet;

varying vec3 v_tint;
varying float v_up;

void vertex() {
	vec3 inst = MODEL_MATRIX[3].xyz;
	float rnd = fract(sin(dot(inst.xz, vec2(12.9898, 78.233))) * 43758.5453);
	// tiny per-instance warm/cool shift so neighbours never match exactly
	vec3 jitter = vec3(1.0 + hue_jitter * (rnd - 0.5), 1.0, 1.0 - hue_jitter * (rnd - 0.5));
	v_tint = COLOR.rgb * jitter;

	float t = TIME;
	float ph = t * 0.9 + inst.x * 0.045 + inst.z * 0.06;
	float h = max(VERTEX.y, 0.0);
	float ws = clamp(wx_wind.z * (0.8 + 0.5 * wx_wind.w), 0.2, 4.0);   // 1.0 at the default breeze
	vec3 wind_w = vec3(sin(ph) + 0.35 * sin(ph * 2.3 + 1.0), 0.0, 0.6 * sin(ph * 0.77 + 2.0)) * sway * h * h * 0.1 * ws;
	// strong wind: the crown leans downwind
	wind_w += vec3(wx_wind.x, 0.0, wx_wind.y) * sway * h * h * 0.06 * max(ws - 1.0, 0.0);
	// world wind -> object space. The instance basis is uniform scale * rotation (+ tiny tilt),
	// so its inverse is the transpose over the squared scale (no per-vertex inverse()).
	mat3 b = mat3(MODEL_MATRIX);
	VERTEX += (transpose(b) * wind_w) / max(dot(b[0], b[0]), 1e-4);
	float f = sin(t * 3.1 + dot(VERTEX, vec3(1.7, 2.3, 1.9)) + rnd * 6.283);
	VERTEX += NORMAL * f * flutter * COLOR.a * clamp(ws, 0.5, 2.5);
	v_up = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
	float d_eye = distance(inst, veg_eye);
	if ((far_cut > 0.0 && d_eye > far_cut) || d_eye < near_cut) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec4 tex = texture(leaf_tex, UV);
	ALBEDO = v_tint * tex.rgb * (1.0 - 0.12 * wx_wet);
	// snow settles on the upper side of the canopy
	ALBEDO = mix(ALBEDO, vec3(0.9, 0.93, 0.98), wx_snow * smoothstep(0.1, 0.7, v_up) * 0.75);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	// Undo the automatic back-face normal flip: keep the canopy's radial normals.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ROUGHNESS = 1.0;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	// light passing through leaves when looking toward the sun
	float back = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0) * translucency * (1.0 - diff * 0.5);
	vec3 lit = LIGHT_COLOR * ATTENUATION;
	// cool, soft shadow side instead of pure black
	vec3 shade = mix(shadow_tint * 0.25, vec3(1.0), diff);
	DIFFUSE_LIGHT += (lit * diff + LIGHT_COLOR * shadow_tint * 0.08 + lit * back * 0.8) * shade / PI;
}
