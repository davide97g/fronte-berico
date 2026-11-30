shader_type spatial;
// Rising steam plume billboard (Y-axis billboard), lit faintly by the street's neon tint.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 tint : source_color = vec3(0.75, 0.7, 0.85);
uniform float density = 0.35;
uniform float seed = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)) * length(MODEL_MATRIX[0].xyz), 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0),
		MODEL_MATRIX[3]);
}

void fragment() {
	vec2 uv = UV;
	float t = TIME * 0.45 + seed * 9.0;
	float up = 1.0 - uv.y;                  // 0 bottom .. 1 top
	vec2 q = vec2((uv.x - 0.5) * (1.0 + up * 1.5), up);
	float n = vnoise(vec2(q.x * 3.0 + seed, q.y * 2.5 - t * 1.6)) * 0.6 + vnoise(vec2(q.x * 7.0, q.y * 6.0 - t * 2.4)) * 0.4;
	float column = smoothstep(0.5, 0.05, abs(q.x));
	float a = n * column * smoothstep(0.0, 0.12, up) * (1.0 - smoothstep(0.45, 1.0, up)) * density;
	ALBEDO = tint * (0.6 + 0.4 * n);
	ALPHA = clamp(a, 0.0, 1.0);
}
