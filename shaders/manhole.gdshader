shader_type spatial;
// Cast-iron manhole cover / drain grate seen from above (on a flat cylinder top or quad).
uniform float grate = 0.0;
void fragment() {
	vec2 p = UV - 0.5;
	float r = length(p) * 2.0;
	if (r > 1.0) discard;
	float rings = step(0.55, fract(r * 6.0));
	float spokes = step(0.85, fract(atan(p.y, p.x) / 6.2831 * 16.0));
	float hexes = step(0.5, fract(p.x * 14.0 + step(0.5, fract(p.y * 7.0)) * 0.5)) * step(0.5, fract(p.y * 14.0));
	float pat = grate > 0.5 ? step(0.5, fract(p.x * 12.0)) : clamp(rings + spokes * step(0.3, r) + hexes * step(r, 0.3), 0.0, 1.0);
	ALBEDO = mix(vec3(0.05, 0.05, 0.055), vec3(0.16, 0.15, 0.14), pat);
	ROUGHNESS = mix(0.15, 0.45, pat);
	METALLIC = 0.7;
}
