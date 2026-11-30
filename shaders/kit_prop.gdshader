shader_type spatial;
// Opaque surfaces of a kit prop / vehicle merged into one (scripts/track/kit.gd): albedo in
// vertex COLOR, roughness / metallic in UV2 (already rain-wet).

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = UV2.x;
	METALLIC = UV2.y;
}
