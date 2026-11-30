shader_type spatial;
// Solid surfaces of the assets/world building kit, re-packed by scripts/track/kit.gd into one
// surface per building: UV = metres (walls: u along, v up; roofs: x / -z), UV2.x = material
// class (1 Facade, 2 FacadeAlt, 3 Concrete, 4 Cladding, 5 Trim, 6 Metal, 7 Roof, 8 RoofTile,
// 9 Shutter, 10 Awning, 11 Reflector). Per instance (MultiMesh): COLOR.rgb = wall tint,
// INSTANCE_CUSTOM.x = seed. Rainy night: tile / panel joints, rain streaks under ledges, a damp
// band at street level, puddled flat roofs, wet sheen everywhere.

#include "res://assets/world/shaders/kit_lod.gdshaderinc"

uniform float wetness : hint_range(0.0, 1.0) = 0.75;
uniform float streaks = 0.4;

varying vec3 tint;
varying float seed;
varying vec3 wpos;
varying vec3 wnrm;
varying flat int cls;

float hash2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), u.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
}

float joints(vec2 uv, vec2 size, float w) {
	vec2 g = abs(fract(uv / size + 0.5) - 0.5) * size;
	return 1.0 - smoothstep(w * 0.5, w, min(g.x, g.y));
}

void vertex() {
	tint = COLOR.rgb;
	if (dot(tint, tint) < 0.0001) {
		tint = vec3(1.0);
	}
	seed = INSTANCE_CUSTOM.x;
	cls = int(UV2.x + 0.5);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (kit_lod_hidden(MODEL_MATRIX, INV_VIEW_MATRIX)) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec2 uv = UV;
	float up = wnrm.y;
	vec3 col = vec3(0.5);
	float rough = 0.8;
	float metal = 0.0;
	float wall = 1.0 - step(0.6, abs(up));        // vertical faces
	float grime = vnoise(vec2(uv.x * 3.1, uv.y * 0.15) + seed * 17.0) * vnoise(vec2(uv.x * 0.7, uv.y * 0.05 + 3.0));
	vec3 nmod = vec3(0.0);
	if (cls == 1) {
		// render / tiles / precast: zone tint, small joints
		col = vec3(0.6, 0.585, 0.55) * tint;
		col *= 1.0 - 0.14 * joints(uv, vec2(1.2, 0.9), 0.025);
		col *= 0.92 + 0.08 * vnoise(uv * 0.9 + seed * 9.0);
		rough = 0.82;
	} else if (cls == 2) {
		// accent: stone podiums, spandrels, frosted parapets - darker, less saturated tint
		col = vec3(0.3, 0.3, 0.31) * mix(vec3(1.0), tint, 0.45);
		col *= 1.0 - 0.18 * joints(uv, vec2(1.5, 0.75), 0.03);
		rough = 0.6;
	} else if (cls == 3) {
		col = vec3(0.4, 0.395, 0.385) * mix(vec3(1.0), tint, 0.2);
		col *= 0.85 + 0.15 * vnoise(uv * 1.7 + 5.0);
		// form-tie dots
		vec2 ft = abs(fract(uv / vec2(0.9, 0.6)) - 0.5);
		col *= 1.0 - 0.25 * (1.0 - smoothstep(0.02, 0.035, length(ft * vec2(0.9, 0.6)))) * wall;
		rough = 0.9;
	} else if (cls == 4) {
		// corrugated cladding (ribs every 0.2 m along u)
		float r = sin(uv.x * 31.4159);
		col = vec3(0.5, 0.52, 0.53) * tint * (0.86 + 0.14 * r);
		col *= 0.8 + 0.2 * vnoise(vec2(uv.x * 0.3, uv.y * 2.0) + seed * 3.0);   // rust / dirt
		rough = 0.42;
		metal = 0.55;
		nmod = TANGENT * cos(uv.x * 31.4159) * 0.4;
	} else if (cls == 5) {
		col = vec3(0.05, 0.055, 0.06);
		rough = 0.32;
		metal = 0.6;
	} else if (cls == 6) {
		col = vec3(0.42, 0.44, 0.46);
		rough = 0.38;
		metal = 0.75;
	} else if (cls == 7) {
		col = vec3(0.075, 0.075, 0.08) * (0.8 + 0.4 * vnoise(uv * 0.5));
		rough = 0.85;
	} else if (cls == 8) {
		// kawara tiles: ridges every 0.3 m along v
		float rr = fract(uv.y / 0.3);
		col = vec3(0.12, 0.13, 0.16) * (0.75 + 0.25 * rr);
		rough = 0.35;
		metal = 0.2;
	} else if (cls == 9) {
		// roll shutter: horizontal ribs every 0.1 m
		float rr = abs(fract(uv.y / 0.1) - 0.5);
		col = vec3(0.36, 0.37, 0.38) * (0.8 + 0.4 * rr);
		col *= 0.85 + 0.15 * vnoise(uv * vec2(0.6, 3.0) + seed * 21.0);
		rough = 0.45;
		metal = 0.5;
	} else if (cls == 10) {
		// shop awnings: one colour per shop bay, a few striped
		float bay = floor(wpos.x * 0.17 + wpos.z * 0.13);
		float h = hash2(vec2(bay, seed * 113.0));
		vec3 c = h < 0.25 ? vec3(0.45, 0.04, 0.04) : (h < 0.5 ? vec3(0.04, 0.08, 0.28) : (h < 0.75 ? vec3(0.05, 0.25, 0.1) : vec3(0.6, 0.22, 0.03)));
		float stripe = step(0.5, fract(uv.x / 0.6)) * step(0.6, hash2(vec2(bay, 7.0)));
		col = mix(c, vec3(0.75, 0.74, 0.7), stripe);
		rough = 0.55;
	} else if (cls == 11) {
		col = vec3(0.82, 0.82, 0.8);
		rough = 0.35;
	}
	// rain streaks and grime on walls
	col *= 1.0 - streaks * smoothstep(0.15, 0.6, grime) * wall * (cls <= 4 ? 1.0 : 0.3);
	// damp band at street level + splash zone
	col *= mix(0.62, 1.0, smoothstep(0.0, 1.4, wpos.y));
	// wet: darker albedo, lower roughness; puddles on flat roofs
	float wet = wetness * (0.55 + 0.45 * smoothstep(0.25, 0.7, vnoise(uv * 0.45 + seed * 3.0)));
	float puddle = (1.0 - wall) * smoothstep(0.55, 0.7, vnoise(wpos.xz * 0.25));
	col *= mix(1.0, 0.7, wet * 0.6);
	rough = mix(rough, rough * 0.35, wet);
	rough = mix(rough, 0.04, puddle * wetness);
	if (cls == 4) {
		NORMAL = normalize(NORMAL + nmod);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.5 + 0.3 * wet;
}
