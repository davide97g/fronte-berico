shader_type spatial;
// Glowing road-works signage on a QuadMesh.
// style 0: corner chevron board (3 chevrons light up in sequence toward the turn).
// style 1: LED arrow board on a works trailer (flashing arrow).
// style 2: striped barricade (red/white) with a blinking amber lamp row on top.
// Per instance (MultiMesh INSTANCE_CUSTOM): x = direction (-1 flips), y = phase seed, z = style.
render_mode cull_back, shadows_disabled;
uniform vec3 amber : source_color = vec3(1.0, 0.62, 0.05);
varying float dir;
varying float seed;
varying float style;

void vertex() {
	dir = INSTANCE_CUSTOM.x < 0.0 ? -1.0 : 1.0;
	seed = INSTANCE_CUSTOM.y;
	style = INSTANCE_CUSTOM.z;
}

void fragment() {
	vec2 uv = UV;
	if (dir < 0.0) uv.x = 1.0 - uv.x;
	float t = TIME + seed * 3.0;
	vec3 alb = vec3(0.02);
	vec3 em = vec3(0.0);
	if (style < 0.5) {
		float x = uv.x * 3.0 + abs(uv.y - 0.5) * 1.6;
		float ci = floor(x);
		float f = fract(x);
		float band = step(0.3, f) * step(f, 0.78) * step(0.08, uv.y) * step(uv.y, 0.92) * step(x, 3.0);
		float lit = step(ci / 3.0, fract(t * 0.9)) ;
		alb = mix(vec3(0.02), amber * 0.4, band);
		em = amber * band * (0.25 + 3.2 * lit);
	} else if (style < 1.5) {
		vec2 g = uv * vec2(16.0, 9.0);
		vec2 c = fract(g) - 0.5;
		float dot_ = smoothstep(0.35, 0.2, length(c));
		vec2 q = floor(g) + 0.5;
		float shaft = step(3.0, q.x) * step(q.x, 10.0) * step(3.5, q.y) * step(q.y, 5.5);
		float head = step(10.0, q.x) * step(abs(q.y - 4.5) + (q.x - 10.0), 3.6);
		float on = step(0.45, fract(t * 1.2));
		alb = vec3(0.01);
		em = amber * dot_ * clamp(shaft + head, 0.0, 1.0) * on * 5.0;
	} else {
		float stripe = step(0.5, fract((uv.x + uv.y * 0.6) * 4.0));
		alb = mix(vec3(0.75, 0.05, 0.03), vec3(0.85), stripe) * step(0.22, uv.y);
		float lamp = step(uv.y, 0.18) * step(0.5, fract(uv.x * 4.0));
		float on = step(0.5, fract(t * 1.4 + floor(uv.x * 4.0) * 0.5));
		em = amber * lamp * on * 6.0 + alb * 0.35;
	}
	ALBEDO = alb;
	ROUGHNESS = 0.4;
	EMISSION = em;
}
