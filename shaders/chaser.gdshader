shader_type spatial;
// Light-chaser marquee: a border of bulbs lighting in a running sequence around a panel.
// style 0: arcade front (dark glass with moving coloured cabinet glows inside)
// style 1: hall marquee (gold/red gradient with sparkle)
// style 2: border only (transparent-looking dark centre)
render_mode unshaded, cull_back, shadows_disabled;
instance uniform vec2 size = vec2(6.0, 3.0);
instance uniform vec4 tint : source_color = vec4(1.0, 0.8, 0.25, 1.0);
instance uniform float seed = 0.0;
instance uniform float style = 0.0;
uniform float bulb = 0.3;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec2 p = vec2(UV.x, 1.0 - UV.y) * size;
	float d = min(min(p.x, size.x - p.x), min(p.y, size.y - p.y));
	vec3 col;
	float t = TIME + seed * 7.0;
	if (d < bulb * 1.5) {
		vec2 cell = floor(p / bulb);
		vec2 cen = (cell + 0.5) * bulb;
		float r = length(p - cen);
		float idx = cell.x + cell.y;
		float lit = step(fract(idx / 4.0 - t * 2.2), 0.5);
		float b = smoothstep(bulb * 0.42, bulb * 0.15, r);
		col = mix(vec3(0.03, 0.02, 0.02), tint.rgb * mix(0.25, 5.0, lit), b);
	} else if (style < 0.5) {
		vec2 q = p / size;
		float cab = floor(q.x * 6.0);
		float h = hash(vec2(cab, seed));
		vec3 cc = 0.5 + 0.5 * cos(6.2831 * (h + vec3(0.0, 0.33, 0.67)) + t * (0.5 + h));
		float screen = step(0.25, fract(q.x * 6.0)) * step(fract(q.x * 6.0), 0.75) * step(0.35, q.y) * step(q.y, 0.7);
		float flick = 0.7 + 0.3 * sin(t * 13.0 * h + h * 40.0);
		col = cc * screen * 2.2 * flick + vec3(0.02, 0.0, 0.05) + tint.rgb * 0.08 * (1.0 - q.y);
	} else if (style < 1.5) {
		vec2 q = p / size;
		vec3 g = mix(vec3(1.0, 0.25, 0.08), vec3(1.0, 0.8, 0.2), q.y);
		float sp = step(0.985, hash(floor(p * 6.0) + floor(t * 8.0)));
		col = g * (0.9 + 0.5 * sin(q.x * 20.0 - t * 4.0)) + sp * 4.0;
	} else {
		col = vec3(0.015);
	}
	ALBEDO = col;
}
