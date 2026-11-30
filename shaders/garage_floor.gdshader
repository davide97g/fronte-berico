shader_type spatial;
// Garage floor: sealed concrete with slab joints, oil stains and wet patches that turn
// glossy (SSR picks up the neon). World-space UV so any plane size works.
uniform vec3 base_col : source_color = vec3(0.075, 0.078, 0.085);
uniform float slab = 4.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) { float v = 0.0; float a = 0.5; for (int i = 0; i < 5; i++) { v += a * noise(p); p *= 2.03; a *= 0.5; } return v; }

varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 p = wpos.xz;
	float grain = fbm(p * 3.0);
	float blotch = fbm(p * 0.35 + 7.0);
	vec3 col = base_col * (0.75 + 0.5 * grain) * (0.8 + 0.4 * blotch);
	// slab joints (saw cuts)
	vec2 g = abs(fract(p / slab) - 0.5) * slab;
	float joint = 1.0 - smoothstep(0.0, 0.025, min(g.x, g.y) - (slab * 0.5 - 0.03));
	col *= 1.0 - 0.6 * joint;
	// oil stains
	float oil = smoothstep(0.62, 0.7, fbm(p * 0.6 + 31.0));
	col = mix(col, vec3(0.015, 0.014, 0.016), oil * 0.8);
	// wet patches: mirror-like
	float wet = smoothstep(0.5, 0.58, fbm(p * 0.22 + 3.3));
	ALBEDO = col * (1.0 - 0.35 * wet);
	ROUGHNESS = mix(0.62 - 0.2 * oil, 0.04, wet);
	METALLIC = 0.05;
	SPECULAR = mix(0.4, 0.7, wet);
}
