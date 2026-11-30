shader_type spatial;
// Paper lanterns / light bulbs on strings: glow colour from the MultiMesh instance colour,
// gentle sway in the wind (rotation about the hanging point at local +Y top).
uniform float energy = 3.0;
uniform float sway = 0.06;
varying vec3 vcol;

void vertex() {
	vcol = COLOR.rgb;
	float ph = MODEL_MATRIX[3].x * 0.37 + MODEL_MATRIX[3].z * 0.21 + INSTANCE_CUSTOM.x * 6.0;
	float a = sin(TIME * 1.6 + ph) * sway;
	float top = 0.3;
	float dy = VERTEX.y - top;
	VERTEX.x += -dy * sin(a);
}

void fragment() {
	float band = 0.8 + 0.2 * step(0.5, fract(UV.y * 10.0));
	ALBEDO = vcol * 0.25;
	ROUGHNESS = 0.7;
	EMISSION = vcol * energy * band * (0.55 + 0.45 * (1.0 - abs(UV.y - 0.5) * 2.0));
}
