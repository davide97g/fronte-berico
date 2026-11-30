shader_type spatial;
// Volumetric-looking light beam on a cone/cylinder mesh (searchlights, helicopter spot).
// Additive, brightest along the axis as seen from the camera, fades with distance from
// the source. `length_m` = mesh height; the source is at local +Y top (y = +length/2).
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 color : source_color = vec3(0.75, 0.85, 1.0);
uniform float intensity = 0.22;
uniform float length_m = 400.0;
varying float along;

void vertex() {
	along = clamp(0.5 - VERTEX.y / length_m, 0.0, 1.0);   // 0 at the source, 1 at the far end
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float core = pow(facing, 2.5);
	float fade = (1.0 - along) * (1.0 - along);
	ALBEDO = color * intensity * core * fade;
}
