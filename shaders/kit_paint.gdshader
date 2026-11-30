shader_type spatial;
// Recolourable `Paint` surface of kit props / parked vehicles in a MultiMesh: the colour comes
// from INSTANCE_CUSTOM.rgb (default_color when the instance passes none). Wet clear-coat look.

uniform vec3 default_color : source_color = vec3(0.5);
uniform float rough = 0.3;
uniform float metal = 0.25;
uniform float coat = 0.0;

varying vec3 pc;

void vertex() {
	pc = INSTANCE_CUSTOM.rgb;
	if (dot(pc, pc) < 1e-5) {
		pc = default_color;
	}
}

void fragment() {
	ALBEDO = pc;
	ROUGHNESS = rough;
	METALLIC = metal;
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = 0.08;
}
