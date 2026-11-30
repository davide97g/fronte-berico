shader_type spatial;
// Amber indicator / hazard lamp for NPC traffic: unshaded HDR blink in sync (about 1.5 Hz).
render_mode unshaded, cull_back, shadows_disabled;
uniform vec3 color : source_color = vec3(1.0, 0.48, 0.04);
uniform float rate = 1.5;
uniform float energy = 7.0;

void fragment() {
	float on = step(fract(TIME * rate), 0.5);
	ALBEDO = color * energy * mix(0.02, 1.0, on);
}
