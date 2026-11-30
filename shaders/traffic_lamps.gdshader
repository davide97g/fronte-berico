shader_type spatial;
// NPC traffic lamp lenses merged into one surface (scripts/world/traffic.gd).
// COLOR.rgb = lens albedo (linear), COLOR.a = class: ~0.1 Headlight (clear lenses: headlamps,
// front markers; rear clear lenses = reversing lamps stay dark), ~0.5 Taillight, ~0.9 Emissive
// (taxi roof lamp, bus destination board, garbage-truck beacon).
render_mode cull_back;

instance uniform float head = 1.0;           // headlamps 0..1
instance uniform float brake = 0.0;          // 0 = tail lamps only, 1 = brake lamps
instance uniform vec4 emis = vec4(1.0, 0.85, 0.5, 2.0);  // rgb + energy of the Emissive parts
instance uniform float emis_blink = 0.0;     // 1 = rotating-beacon flash

varying vec4 vcol;
varying float vz;

void vertex() {
	vcol = COLOR;
	vz = VERTEX.z;    // asset space: front = +Z
}

void fragment() {
	vec3 e = vec3(0.0);
	if (vcol.a < 0.3) {
		e = vec3(1.0, 0.93, 0.8) * head * 5.5 * step(0.0, vz);
	} else if (vcol.a < 0.7) {
		e = vec3(1.0, 0.035, 0.015) * (1.3 + brake * 6.0);
	} else {
		float fl = mix(1.0, step(fract(TIME * 1.7), 0.32), emis_blink);
		e = emis.rgb * emis.a * fl;
	}
	ALBEDO = vcol.rgb * 0.4;
	ROUGHNESS = 0.08;
	METALLIC = 0.0;
	SPECULAR = 0.9;
	EMISSION = e;
}
