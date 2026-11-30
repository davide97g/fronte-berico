// Per-instance LOD switch for the city kit MultiMeshes (included by facade / window_glass /
// kit_emissive). Each MultiMeshInstance3D sets lod_mode (0 always, 1 = LOD0: draw only
// instances nearer than lod_dist, 2 = LOD1: only beyond) and lod_dist (m, horizontal distance
// camera -> instance origin). Culled instances collapse to a point (no fragments).
instance uniform float lod_mode = 0.0;
instance uniform float lod_dist = 0.0;

bool kit_lod_hidden(mat4 model, mat4 inv_view) {
	if (lod_mode < 0.5) {
		return false;
	}
	vec2 d = model[3].xz - inv_view[3].xz;
	bool near = dot(d, d) < lod_dist * lod_dist;
	return lod_mode < 1.5 ? !near : near;
}
