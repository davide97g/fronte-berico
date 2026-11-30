shader_type spatial;
// Raindrop splash ring on the ground (GPU particle draw pass, flat PlaneMesh).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 tint : source_color = vec3(0.55, 0.6, 0.72);
varying float phase;
void vertex() { phase = INSTANCE_CUSTOM.y; }
void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float ring = smoothstep(0.14, 0.0, abs(r - mix(0.1, 0.95, phase)));
	ALBEDO = tint * ring * (1.0 - phase) * 0.7;
}
