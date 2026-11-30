shader_type spatial;
// Tunnel lining: cream ceramic tiles (0.25 m) with dark grout above a dark-teal tiled dado,
// grime streaks from the vents, damp at the base, wet glaze. UV = metres (u along, v up).
// UV2.x = 1 for the dado band material, 0 for the upper wall.

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

void fragment() {
	vec2 uv = UV;
	bool dado = UV2.x > 0.5;
	vec2 size = dado ? vec2(0.3, 0.15) : vec2(0.25, 0.25);
	vec2 q = uv / size;
	vec2 c = floor(q);
	vec2 g = abs(fract(q) - 0.5) * size;
	float gr = 1.0 - smoothstep(0.004, 0.009, min(size.x * 0.5 - g.x, size.y * 0.5 - g.y));
	vec3 tile = dado ? vec3(0.05, 0.16, 0.16) : vec3(0.62, 0.58, 0.5);
	tile *= 0.88 + 0.2 * hash(c);
	float grime = vnoise(vec2(uv.x * 0.8, uv.y * 0.12)) * vnoise(vec2(uv.x * 3.0, uv.y * 0.3 + 4.0));
	tile *= 1.0 - 0.45 * smoothstep(0.15, 0.55, grime);
	tile *= mix(0.55, 1.0, smoothstep(0.0, 0.9, uv.y));
	vec3 col = mix(tile, vec3(0.06, 0.06, 0.055), gr);
	ALBEDO = col;
	ROUGHNESS = mix(0.12, 0.7, gr);
	SPECULAR = 0.7;
	METALLIC = 0.0;
}
