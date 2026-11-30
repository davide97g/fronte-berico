shader_type spatial;
// Alpha-clipped grass / weed / flower cards.
// - per-instance tint = MultiMesh instance colour (already multiplied into COLOR by Godot;
//   INSTANCE_CUSTOM is unreliable in Compatibility), random from the instance position
// - mesh COLOR.a = 0 at the root, 1 at the top (wind weight + root darkening)
// - cards shrink into the ground between fade_start and fade_end (no popping)
// Works in Compatibility (WebGL2) and Forward+.
render_mode cull_disabled, specular_disabled;

uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cut : hint_range(0.0, 1.0) = 0.4;
uniform float fade_start = 45.0;
uniform float fade_end = 65.0;
uniform float wind_strength = 0.18;
uniform float wind_speed = 1.4;
uniform vec2 wind_dir = vec2(0.8, 0.6);
uniform float wrap = 0.6;
uniform float translucency = 0.45;
uniform float root_dark = 0.45;
uniform vec3 shadow_tint : source_color = vec3(0.55, 0.6, 0.8);
// Weather globals (scripts/weather/sky_driver.gd): wind dir.xz / strength / gust, snow cover.
global uniform vec4 wx_wind;
global uniform float wx_snow;
global uniform float wx_wet;

varying vec3 v_tint;
varying float v_h;

void vertex() {
	vec3 inst = MODEL_MATRIX[3].xyz;
	float rnd = fract(sin(dot(inst.xz, vec2(12.9898, 78.233))) * 43758.5453);
	v_tint = COLOR.rgb;
	v_h = COLOR.a;
	float dist = distance(inst, CAMERA_POSITION_WORLD);
	float fade = 1.0 - smoothstep(fade_start, fade_end, dist);

	float w = COLOR.a * COLOR.a;
	vec2 wd = length(wx_wind.xy) > 0.01 ? normalize(wx_wind.xy) : wind_dir;
	float ws = clamp(wx_wind.z * (0.8 + 0.5 * wx_wind.w), 0.2, 4.0);   // 1.0 at the default breeze
	float ph = TIME * wind_speed + dot(inst.xz, wd) * 0.12;
	float gust = 0.55 + 0.45 * sin(ph * 0.37 + inst.x * 0.02);
	float bend = (sin(ph) * 0.6 + sin(ph * 2.1 + rnd * 6.0) * 0.25 + 0.5) * gust;
	vec3 wind_w = vec3(wd.x, 0.0, wd.y) * bend * wind_strength * w * ws;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * wind_w;
	VERTEX.y *= fade;
	VERTEX *= 1.0 - 0.8 * wx_snow;   // buried under the snow
}

void fragment() {
	vec4 tex = texture(grass_tex, UV);
	ALBEDO = v_tint * tex.rgb * mix(1.0 - root_dark, 1.0, smoothstep(0.0, 0.6, v_h)) * (1.0 - 0.15 * wx_wet);
	ALBEDO = mix(ALBEDO, vec3(0.9, 0.93, 0.98), wx_snow * 0.6 * smoothstep(0.3, 1.0, v_h));
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ROUGHNESS = 1.0;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float diff = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	float back = pow(clamp(dot(VIEW, -LIGHT), 0.0, 1.0), 3.0) * translucency;
	vec3 lit = LIGHT_COLOR * ATTENUATION;
	vec3 shade = mix(shadow_tint * 0.3, vec3(1.0), diff);
	DIFFUSE_LIGHT += (lit * diff + LIGHT_COLOR * shadow_tint * 0.08 + lit * back * 0.8) * shade / PI;
}
