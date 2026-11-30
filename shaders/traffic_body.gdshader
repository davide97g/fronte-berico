shader_type spatial;
// NPC traffic vehicles (scripts/world/traffic.gd): all opaque body surfaces merged into one.
// Vertex COLOR.rgb = baked linear albedo of the source material, COLOR.a = class
// (1 = Paint, 0.66 = Livery, 0 = static), UV2 = (roughness, metallic). Per-vehicle colours come
// from instance uniforms. Wet night look: clear coat on painted panels.
render_mode cull_back;

instance uniform vec3 paint : source_color = vec3(0.85, 0.85, 0.84);
instance uniform vec3 livery : source_color = vec3(0.2, 0.22, 0.24);

varying vec4 vcol;
varying vec2 vrm;

void vertex() {
	vcol = COLOR;
	vrm = UV2;
}

void fragment() {
	vec3 a = vcol.rgb;
	float r = vrm.x;
	float m = vrm.y;
	float cc = 0.0;
	if (vcol.a > 0.85) {
		a = paint;
		r = 0.26;
		m = 0.25;
		cc = 1.0;
	} else if (vcol.a > 0.5) {
		a = livery;
		r = 0.3;
		m = 0.25;
		cc = 0.8;
	}
	ALBEDO = a;
	ROUGHNESS = r;
	METALLIC = m;
	SPECULAR = 0.55;
	CLEARCOAT = cc;
	CLEARCOAT_ROUGHNESS = 0.06;
}
