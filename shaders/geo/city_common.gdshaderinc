// Shared helpers for the OSM town shaders (ground, land use, roads, water).
// Pure ALU noise so everything runs on WebGL2 / Compatibility.

float c_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float c_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(c_hash12(i), c_hash12(i + vec2(1.0, 0.0)), u.x),
		mix(c_hash12(i + vec2(0.0, 1.0)), c_hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float c_fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int k = 0; k < 3; k++) {
		s += a * c_vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.7);
		a *= 0.5;
	}
	return s / 0.875;
}

// Painterly autumn grass, same palette as terrain.gdshader.
vec3 c_grass(vec2 xz) {
	float big = c_fbm(xz * 0.018);
	float mid = c_fbm(xz * 0.11 + vec2(3.7, 1.3));
	float fine = c_vnoise(xz * 1.3);
	// muted version of terrain.gdshader's autumn palette (town lawns)
	vec3 gold = vec3(0.80, 0.64, 0.38);
	vec3 ochre = vec3(0.72, 0.54, 0.32);
	vec3 pale = vec3(0.86, 0.74, 0.50);
	vec3 green = vec3(0.56, 0.58, 0.32);
	vec3 deep = vec3(0.42, 0.48, 0.27);
	vec3 g = mix(ochre, gold, smoothstep(0.3, 0.75, mid));
	g = mix(g, pale, smoothstep(0.62, 0.9, mid) * 0.3);
	float gr = smoothstep(0.3, 0.6, big + (mid - 0.5) * 0.25);
	g = mix(g, mix(green, deep, smoothstep(0.4, 0.8, mid)), 0.25 + gr * 0.6);
	return g * (0.9 + 0.2 * fine);
}

// Dusty town ground: packed earth / gravel with grass creeping in.
vec3 c_town(vec2 xz) {
	float mid = c_fbm(xz * 0.13 + vec2(1.1, 7.3));
	float fine = c_vnoise(xz * 2.1);
	vec3 dust = mix(vec3(0.62, 0.58, 0.51), vec3(0.72, 0.68, 0.60), mid);
	dust *= 0.92 + 0.14 * fine;
	vec3 g = c_grass(xz);
	return mix(dust, g, smoothstep(0.55, 0.75, c_fbm(xz * 0.05 + vec2(5.0))) * 0.7);
}

// Colours in these shaders are authored in sRGB (like source_color uniforms);
// convert before writing ALBEDO.
vec3 c_lin(vec3 c) {
	return pow(max(c, vec3(0.0)), vec3(2.2));
}

// Pull a vertex toward the camera along its view ray by `layer` steps: same
// screen position, nearer depth. Renderer-agnostic polygon offset for the flat
// overlays (land use, water, roads) lying on the y = 0 ground.
vec4 c_biased_position(mat4 proj, mat4 modelview, vec3 vertex, float layer) {
	vec4 vp = modelview * vec4(vertex, 1.0);
	vp.xyz *= 1.0 - layer * 0.00035;
	return proj * vp;
}
