shader_type spatial;
// Night facades: UV in metres on each face (u along the wall, v up). Window grid with
// per-window random lights (warm office, cool LED, TV flicker, dark), mullions, floor
// slabs, ground-floor shop band (bright), and roof parapet darker. instance seed varies
// the palette so blocks don't look copy-pasted.
// Per-vertex options: COLOR.a < 1 overrides the lit-window ratio; UV2.x >= 2 = no shop
// band at street level; UV2.y >= 2 = warehouse cladding (corrugated, roller doors).
uniform float floor_h = 3.4;
uniform float win_w = 2.2;
uniform float lit_ratio = 0.45;
uniform float seed = 0.0;
uniform float shop_band = 1.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7)) + seed * 13.7) * 43758.5453); }

varying vec3 n_world;
varying vec3 wpos;
void vertex() {
	n_world = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 wall_color = COLOR.rgb;
	float lr = COLOR.a > 0.99 ? lit_ratio : COLOR.a;
	float shop_on = UV2.x >= 2.0 ? 0.0 : shop_band;
	bool warehouse = UV2.y >= 2.0;
	vec2 s2 = fract(UV2);
	vec2 uv = UV;
	float is_roof = step(0.7, n_world.y);
	vec2 cell = vec2(floor(uv.x / win_w), floor(uv.y / floor_h));
	vec2 f = vec2(fract(uv.x / win_w), fract(uv.y / floor_h));
	float h = hash(cell + floor(s2 * 37.0));
	float h2 = hash(cell.yx + 3.1 + floor(s2 * 11.0));
	// window rectangle
	float wx = step(0.12, f.x) * step(f.x, 0.88);
	float wy = step(0.22, f.y) * step(f.y, 0.82);
	float win = wx * wy * (1.0 - is_roof);
	float ground = step(uv.y, 4.2) * shop_on;
	vec3 col = wall_color * (0.85 + 0.3 * hash(cell * 0.37));
	float rough = 0.85;
	vec3 emit = vec3(0.0);
	if (win > 0.5 && ground < 0.5) {
		col = vec3(0.02, 0.025, 0.03);
		rough = 0.08;
		if (h < lr) {
			vec3 warm = vec3(1.0, 0.72, 0.42);
			vec3 cool = vec3(0.65, 0.85, 1.0);
			vec3 pink = vec3(1.0, 0.45, 0.8);
			vec3 c = h2 < 0.55 ? warm : (h2 < 0.9 ? cool : pink);
			// blinds / gradient inside the room
			float blind = 0.6 + 0.4 * step(0.5, fract(f.y * 9.0)) * step(0.7, hash(cell + 9.0));
			float tv = h2 > 0.95 ? 0.6 + 0.4 * sin(TIME * 7.0 + h * 40.0) : 1.0;
			emit = c * (0.5 + 1.6 * h) * blind * tv * (0.6 + 0.4 * f.y);
		}
	}
	if (ground > 0.5 && is_roof < 0.5) {
		// shop fronts: big glass with bright interiors, shutters on some
		float sx = fract(uv.x / 6.0);
		float sh = hash(vec2(floor(uv.x / 6.0), 5.0));
		float glass = step(0.06, sx) * step(sx, 0.94) * step(0.15, uv.y) * step(uv.y, 3.1);
		if (glass > 0.5) {
			if (sh < 0.75) {
				vec3 c = mix(vec3(1.0, 0.9, 0.75), vec3(0.85, 0.95, 1.0), hash(vec2(sh, 2.0)));
				emit = c * 2.2 * (0.7 + 0.3 * f.y);
				col = vec3(0.05);
				rough = 0.05;
			} else {
				// rolling shutter
				col = vec3(0.32, 0.33, 0.35) * (0.7 + 0.3 * step(0.5, fract(uv.y * 12.0)));
				rough = 0.5;
			}
		}
		// awning strip above
		if (uv.y > 3.1 && uv.y < 3.9) {
			col = vec3(0.04);
			emit = mix(vec3(1.0, 0.25, 0.5), vec3(0.2, 0.9, 1.0), step(0.5, sh)) * 0.8 * step(0.5, hash(vec2(floor(uv.x / 6.0), 9.0)));
		}
	}
	if (warehouse && is_roof < 0.5) {
		// corrugated metal cladding, a strip of high windows, roller doors with lamps
		float rib = 0.5 + 0.5 * sin(uv.x * 20.0);
		col = wall_color * (0.75 + 0.25 * rib);
		rough = 0.45;
		emit = vec3(0.0);
		float hiwin = step(0.15, fract(uv.x / 3.0)) * step(fract(uv.x / 3.0), 0.85) * step(7.0, uv.y) * step(uv.y, 8.2);
		if (hiwin > 0.5) { col = vec3(0.02); emit = vec3(0.9, 0.95, 1.0) * 0.6 * step(0.6, hash(vec2(floor(uv.x / 3.0), 2.0))); }
		float dx = fract(uv.x / 14.0);
		float door = step(0.3, dx) * step(dx, 0.7) * step(uv.y, 5.0);
		if (door > 0.5) { col = vec3(0.3, 0.31, 0.3) * (0.75 + 0.25 * step(0.5, fract(uv.y * 5.0))); }
		float lamp = step(0.47, dx) * step(dx, 0.53) * step(5.3, uv.y) * step(uv.y, 5.6);
		emit += vec3(1.0, 0.75, 0.4) * lamp * 6.0;
	}
	// floor slab lines
	float slab = 1.0 - smoothstep(0.0, 0.04, abs(f.y - 0.05));
	col *= 1.0 - 0.3 * slab * (1.0 - is_roof);
	if (is_roof > 0.5) { col = wall_color * 0.5; rough = 0.95; }
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = win > 0.5 ? 0.3 : 0.0;
	EMISSION = emit;
}
