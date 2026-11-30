shader_type spatial;
// Night harbour water: near-black, mirror-smooth with small wind ripples so SSR draws
// long streaks of the bridge and crane lights.
uniform vec3 deep : source_color = vec3(0.005, 0.012, 0.02);
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wpos.xz * 0.35;
	float t = TIME * 0.35;
	float n1 = vnoise(p + vec2(t, t * 0.6)) - vnoise(p * 1.7 - vec2(t * 0.8, 0.0));
	float n2 = vnoise(p.yx * 1.3 + vec2(0.0, t)) - vnoise(p * 2.3 + 4.0 + t * 0.5);
	ALBEDO = deep;
	ROUGHNESS = 0.06;
	SPECULAR = 0.6;
	METALLIC = 0.0;
	NORMAL_MAP = normalize(vec3(n1 * 0.18, n2 * 0.18, 1.0)) * 0.5 + 0.5;
}
