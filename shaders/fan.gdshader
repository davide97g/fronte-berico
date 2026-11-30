shader_type spatial;
// Spinning jet-fan blades seen through the grille (on a disc/quad, UV 0..1).
render_mode cull_disabled;
uniform float speed = 9.0;
void fragment() {
	vec2 p = UV - 0.5;
	float r = length(p) * 2.0;
	float a = atan(p.y, p.x) + TIME * speed;
	float blades = step(0.55, fract(a / 6.2831 * 6.0)) * step(r, 0.92) * step(0.2, r);
	float grille = step(0.9, fract(r * 8.0)) * step(r, 1.0);
	float hub = step(r, 0.2);
	ALBEDO = mix(vec3(0.02), vec3(0.35), clamp(blades * 0.6 + grille + hub * 0.5, 0.0, 1.0));
	ROUGHNESS = 0.5;
	METALLIC = 0.6;
	if (r > 1.0) discard;
}
