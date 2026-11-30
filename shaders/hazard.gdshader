shader_type spatial;
// Yellow/black diagonal hazard stripes in object space (column bases, door edge, lift).
uniform vec3 a : source_color = vec3(0.95, 0.72, 0.05);
uniform vec3 b : source_color = vec3(0.02, 0.02, 0.02);
uniform float width = 0.12;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float t = fract((lp.x + lp.y + lp.z) / (width * 2.0));
	float m = step(0.5, t);
	ALBEDO = mix(a, b, m);
	ROUGHNESS = 0.55;
	METALLIC = 0.1;
}
