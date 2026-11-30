shader_type spatial;
// Car glass: tinted, glossy, see-through. Object-space extras (model frame: +Z = nose, +Y up):
// a windshield sun strip along the top of the forward-facing glass and an optional
// abstract graphic on the rear window. No text, no logos.
render_mode blend_mix, cull_back, depth_draw_opaque;

uniform vec4 tint : source_color = vec4(0.08, 0.1, 0.12, 0.65);
uniform float car_len = 4.4;
uniform float roof_y = 1.3;           // top of the car (roof), metres
uniform int sun_strip = 0;            // 0 none, 1 solid, 2 gradient, 3 stripes, 4 dots
uniform vec3 sun_color : source_color = vec3(0.05);
uniform int decal = 0;                // rear window: 0 none, 1 top band, 2 triangles, 3 wave
uniform vec3 decal_color : source_color = vec3(0.8, 1.0, 0.1);

varying vec3 lp;
varying vec3 ln;

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
}

void fragment() {
	vec3 n = normalize(ln);
	vec3 col = tint.rgb;
	float alpha = tint.a;
	float rough = 0.02;
	// Windshield: glass that faces forward (and up), top band below the roof line.
	float front = smoothstep(0.25, 0.45, n.z) * step(0.0, lp.z + car_len * 0.1);
	if (sun_strip > 0 && front > 0.0) {
		float h = roof_y - lp.y;          // depth below the roof
		float band = 0.0;
		if (sun_strip == 1) {
			band = step(h, 0.13);
		} else if (sun_strip == 2) {
			band = 1.0 - smoothstep(0.05, 0.2, h);
		} else if (sun_strip == 3) {
			band = step(h, 0.06) + step(0.075, h) * step(h, 0.09) + step(0.105, h) * step(h, 0.115);
		} else {
			vec2 c = vec2(lp.x * 40.0, h * 40.0);
			float r = mix(0.48, 0.05, smoothstep(0.05, 0.2, h));
			band = step(length(fract(c) - 0.5), r) * step(h, 0.21);
			band = max(band, step(h, 0.05));
		}
		band *= front;
		col = mix(col, sun_color, band);
		alpha = mix(alpha, 0.97, band);
		rough = mix(rough, 0.3, band);
	}
	// Rear window graphic (glass facing backward).
	float back = smoothstep(0.25, 0.45, -n.z) * step(lp.z, 0.0);
	if (decal > 0 && back > 0.0) {
		float h = roof_y - lp.y;
		float ax = abs(lp.x);
		float m = 0.0;
		if (decal == 1) {
			m = step(h, 0.08) * step(0.025, h) + step(0.095, h) * step(h, 0.105);
		} else if (decal == 2) {
			// row of small triangles hanging from the roof edge
			float cx = fract(lp.x * 8.0) - 0.5;
			m = step(h, 0.04 + 0.09 * (1.0 - abs(cx) * 2.0)) * step(0.02, h);
		} else {
			float w = 0.07 + 0.025 * sin(lp.x * 9.0);
			m = step(abs(h - w), 0.012) + step(abs(h - w - 0.04), 0.006);
			m *= step(ax, 0.6);
		}
		m = clamp(m, 0.0, 1.0) * back;
		col = mix(col, decal_color, m);
		alpha = mix(alpha, 0.95, m);
		rough = mix(rough, 0.35, m);
	}
	ALBEDO = col;
	ALPHA = alpha;
	ROUGHNESS = rough;
	METALLIC = 0.2;
	SPECULAR = 0.9;
}
