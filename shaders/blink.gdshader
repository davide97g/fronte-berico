shader_type spatial;
// Blinking warning / aircraft / hazard light. Unshaded HDR colour so bloom picks it up.
// Per-instance phase: INSTANCE_CUSTOM.x (MultiMesh) + hash of the world origin.
render_mode unshaded, cull_back, shadows_disabled;
uniform vec3 color : source_color = vec3(1.0, 0.05, 0.03);
uniform float energy = 6.0;
uniform float rate = 0.8;          // cycles per second
uniform float duty = 0.3;          // fraction of the cycle that is lit
uniform float off_level = 0.04;
uniform bool use_instance_color = false;
uniform bool double_flash = false; // strobe-style double blink
varying float vphase;
varying vec3 vcol;

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	vphase = INSTANCE_CUSTOM.x + fract(sin(dot(o.xz, vec2(12.9898, 78.233))) * 43758.5453) * 0.37;
	vcol = use_instance_color ? COLOR.rgb : color;
}

void fragment() {
	float t = fract(TIME * rate + vphase);
	float on = step(t, duty);
	if (double_flash) {
		on = step(t, duty * 0.4) + step(duty * 0.7, t) * step(t, duty);
	}
	ALBEDO = vcol * mix(off_level, 1.0, clamp(on, 0.0, 1.0)) * energy;
}
