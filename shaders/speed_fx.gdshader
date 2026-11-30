shader_type canvas_item;
// Screen-space speed effect: radial blur toward the edges, slight chromatic split,
// vignette and a touch of film grain. amount 0..1 from car speed, nitro adds kick.
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float amount : hint_range(0.0, 1.0) = 0.0;
uniform float nitro : hint_range(0.0, 1.0) = 0.0;
uniform vec2 center = vec2(0.5, 0.45);
uniform float vignette = 0.42;

float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 d = uv - center;
	float r = length(d * vec2(1.6, 1.0));
	float strength = smoothstep(0.18, 0.75, r) * (amount * 0.06 + nitro * 0.05);
	vec3 col = vec3(0.0);
	const int N = 10;
	for (int i = 0; i < N; i++) {
		float t = float(i) / float(N - 1);
		vec2 o = d * strength * t;
		col.r += texture(screen_tex, uv - o * 1.0).r;
		col.g += texture(screen_tex, uv - o * 1.1).g;
		col.b += texture(screen_tex, uv - o * 1.22).b;
	}
	col /= float(N);
	float v = 1.0 - smoothstep(0.35, 1.05, r) * (vignette + amount * 0.15 + nitro * 0.12);
	col *= v;
	col += (hash(uv * 900.0 + TIME) - 0.5) * 0.025;
	// nitro: cool tint at the edges
	col = mix(col, col * vec3(0.8, 0.95, 1.25), nitro * smoothstep(0.3, 0.9, r) * 0.6);
	COLOR = vec4(col, 1.0);
}
