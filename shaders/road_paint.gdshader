shader_type spatial;
// Road paint decals (crosswalks, stop lines, diamonds, bay lines, arrows): thermoplastic
// white / yellow, scuffed by tyres (alpha-scissored so the asphalt shows through), wet sheen.
// COLOR.rgb = paint colour.
render_mode cull_back;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	float wear = vnoise(wpos.xz * 2.2) * 0.65 + vnoise(wpos.xz * 9.0) * 0.35;
	ALPHA = 1.0;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	if (wear < 0.3) {
		ALPHA = 0.0;
	}
	ALBEDO = COLOR.rgb * (0.55 + 0.3 * vnoise(wpos.xz * 5.0));
	ROUGHNESS = 0.3;
	SPECULAR = 0.6;
}
