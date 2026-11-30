shader_type spatial;
// Strings of light points with animated colour patterns. INSTANCE_CUSTOM.x = position
// along the structure (0..1). mode 0: steady tint with slow twinkle, 1: rainbow chase,
// 2: travelling white pulse over the tint, 3: sequential running light (tunnel rhythm).
render_mode unshaded, cull_back, shadows_disabled;
uniform int mode = 0;
uniform float energy = 4.0;
uniform float speed = 0.15;
varying vec3 vcol;
varying float vpos;

void vertex() {
	vcol = COLOR.rgb;
	vpos = INSTANCE_CUSTOM.x;
}

void fragment() {
	vec3 c = vcol;
	float t = TIME * speed;
	if (mode == 1) {
		float h = fract(vpos * 2.0 - t);
		c = 0.5 + 0.5 * cos(6.2831 * (h + vec3(0.0, 0.33, 0.67)));
		c *= 0.6 + 0.4 * step(0.5, fract(vpos * 24.0 - t * 6.0));
	} else if (mode == 2) {
		float pulse = smoothstep(0.92, 1.0, 1.0 - abs(fract(vpos - t) - 0.5) * 2.0);
		c = mix(vcol, vec3(1.0), pulse) * (1.0 + pulse * 1.5);
	} else if (mode == 3) {
		float pulse = 1.0 - smoothstep(0.0, 0.08, abs(fract(vpos - t) - 0.5));
		c = vcol * (0.85 + pulse * 0.8);
	} else {
		c *= 0.85 + 0.15 * sin(TIME * 2.0 + vpos * 90.0);
	}
	ALBEDO = c * energy;
}
