shader_type spatial;
// Corrugated sheet metal (walls, roller door): ribs via normal perturbation, rust/grime
// streaks running down. Ribs run along UV.y; UV.x scaled by `ribs`.
uniform vec3 tint : source_color = vec3(0.16, 0.17, 0.19);
uniform float ribs = 40.0;
uniform float grime = 0.6;
uniform bool horizontal = false;

float hash(float x) { return fract(sin(x * 91.3) * 43758.5); }

void fragment() {
	vec2 uv = horizontal ? UV.yx : UV;
	float ph = uv.x * ribs * 6.2831;
	float s = sin(ph);
	float c = cos(ph);
	vec3 n = normalize(vec3(c * 0.55, 0.0, 1.0));
	if (horizontal) n = n.yxz;
	NORMAL_MAP = n * 0.5 + 0.5;
	float col_id = floor(uv.x * ribs * 0.25);
	float streak = smoothstep(0.3, 1.0, hash(col_id)) * (1.0 - uv.y) * grime;
	vec3 col = tint * (0.85 + 0.15 * s);
	col = mix(col, vec3(0.12, 0.07, 0.04), streak * 0.6);
	ALBEDO = col;
	ROUGHNESS = 0.45 + 0.35 * streak;
	METALLIC = 0.7 - 0.4 * streak;
}
