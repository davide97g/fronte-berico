shader_type spatial;
// Traffic light lamps for the OSM town. UV.x = lamp (0 red, 1 amber, 2 green);
// instance colour .r = phase offset (0 or 0.5) so crossing directions alternate.
// 24 s cycle: green 10 s, amber 2 s, red 12 s.
render_mode unshaded, cull_back;

uniform float cycle = 24.0;

varying float v_lamp;
varying float v_phase;

void vertex() {
	v_lamp = UV.x;
	v_phase = COLOR.r;
}

void fragment() {
	float t = fract(TIME / cycle + v_phase);
	int active = t < 0.4167 ? 2 : (t < 0.5 ? 1 : 0);
	int lamp = int(v_lamp + 0.5);
	vec3 on = lamp == 0 ? vec3(1.0, 0.18, 0.12) : lamp == 1 ? vec3(1.0, 0.68, 0.1) : vec3(0.2, 1.0, 0.45);
	vec3 col = lamp == active ? on * 2.2 : on * 0.12;
	ALBEDO = col;
}
