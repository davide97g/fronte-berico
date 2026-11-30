shader_type spatial;
// Lit carriage windows on a QuadMesh (train cars): warm-white glow behind mullions, a few
// window blinds drawn. instance uniform `n_win` sets the number of windows.
render_mode cull_disabled, shadows_disabled;
uniform vec3 glow : source_color = vec3(0.85, 0.95, 1.0);
instance uniform float n_win = 8.0;
instance uniform float seed = 0.0;
float hash(float x) { return fract(sin(x * 91.7 + seed * 13.1) * 43758.5453); }
void fragment() {
	float x = UV.x * n_win;
	float wi = floor(x);
	float f = fract(x);
	float win = step(0.1, f) * step(f, 0.9) * step(0.15, UV.y) * step(UV.y, 0.85);
	float blind = step(0.8, hash(wi));
	ALBEDO = vec3(0.03);
	ROUGHNESS = 0.1;
	EMISSION = glow * win * mix(2.6, 0.6, blind);
}
