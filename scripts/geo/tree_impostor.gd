extends RefCounted
## Far-tree impostors: a closed lathe (SIDES-gon rings + apex, ~30 triangles, opaque, no wind)
## fitted to a tree LOD mesh's foliage, for trees beyond ~380 m where the LOD's alpha-cut cards
## (~100 triangles, discard, per-vertex wind) cost the most and show the least. One impostor per
## tree family (pine / birch / broadleaf), shared by its variants, so a chunk is one draw call.
##   var mesh := TreeImpostor.from_lod(lod_mesh, near_cut, far_cut)   # shaders/tree_impostor.gdshader
## near_cut: instances nearer than that collapse in the vertex shader, so the impostor chunks can be
## big (few draw calls) and still hand over per tree to the LOD layer (foliage.gdshader far_cut).

const SHADER := preload("res://shaders/geo/tree_impostor.gdshader")
const SIDES := 5
## sRGB mean of leaves.png over its opaque texels (alpha > 0.45), measured once.
const LEAF_SRGB := 0.77

const BARK_SHADER := preload("res://shaders/geo/tree_bark.gdshader")

static var _mats := {}   ## Vector2(near_cut, far_cut) -> ShaderMaterial


static func material(near_cut := 0.0, far_cut := 0.0) -> ShaderMaterial:
	var k := Vector2(near_cut, far_cut)
	if not _mats.has(k):
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("leaf", pow(LEAF_SRGB, 2.2))
		m.set_shader_parameter("near_cut", near_cut)
		m.set_shader_parameter("far_cut", far_cut)
		_mats[k] = m
	return _mats[k]


## Keeps the `veg_eye` shader global (where the tree layers measure their per-tree handover from)
## on the current camera of `node`'s viewport whenever `node` is in the tree (the forest world is
## detached and re-attached around trips). Set right before drawing, after every script has moved
## the camera this frame.
static func track_eye(node: Node) -> void:
	var publish := func() -> void:
		var cam := node.get_viewport().get_camera_3d() if node.is_inside_tree() else null
		if cam:
			RenderingServer.global_shader_parameter_set(&"veg_eye", cam.global_position)
	var on := func() -> void:
		if not RenderingServer.frame_pre_draw.is_connected(publish):
			RenderingServer.frame_pre_draw.connect(publish)
	node.tree_entered.connect(on)
	node.tree_exiting.connect(func() -> void:
		if RenderingServer.frame_pre_draw.is_connected(publish):
			RenderingServer.frame_pre_draw.disconnect(publish))
	if node.is_inside_tree():
		on.call()


## A trunk material for one tree LOD layer: looks like `src` (albedo texture * colour, roughness)
## and hides each instance outside [near_cut, far_cut] from the eye, like its crown
## (shaders/tree_bark.gdshader).
static func bark_material(src: StandardMaterial3D, near_cut: float, far_cut: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = BARK_SHADER
	m.set_shader_parameter("bark_tex", src.albedo_texture)
	m.set_shader_parameter("albedo", src.albedo_color)
	m.set_shader_parameter("roughness", src.roughness)
	m.set_shader_parameter("near_cut", near_cut)
	m.set_shader_parameter("far_cut", far_cut)
	return m


## Builds the impostor from the "foliage" surface of `lod` (vertex heights and radii sampled in
## bands; the crown's horizontal centre follows the foliage, birches lean).
static func from_lod(lod: Mesh, near_cut := 0.0, far_cut := 0.0) -> ArrayMesh:
	var verts := PackedVector3Array()
	var shade := 0.9
	for i in lod.get_surface_count():
		if lod.surface_get_name(i) != "foliage" and lod.get_surface_count() > 1:
			continue
		var a := lod.surface_get_arrays(i)
		verts = a[Mesh.ARRAY_VERTEX]
		var cols: Variant = a[Mesh.ARRAY_COLOR]
		if cols is PackedColorArray and (cols as PackedColorArray).size() > 0:
			var s := 0.0
			for c: Color in cols:
				s += c.r
			shade = s / (cols as PackedColorArray).size()
		break
	var ys := PackedFloat32Array()
	var centre := Vector2.ZERO
	for p in verts:
		ys.append(p.y)
		centre += Vector2(p.x, p.z)
	centre /= maxf(verts.size(), 1)
	ys.sort()
	var y0: float = ys[int(ys.size() * 0.06)]
	var y1: float = ys[int(ys.size() * 0.98)]
	var h := maxf(y1 - y0, 1.0)
	# ring heights (fraction of the crown) and their radius: 80th percentile of the
	# horizontal spread of the vertices in a band around that height, a bit shrunk
	# (the cards' alpha leaves the outer third mostly empty)
	var fr := [0.0, 0.3, 0.66]
	var rings: Array[float] = []
	for f: float in fr:
		var y := y0 + h * f
		var rs := PackedFloat32Array()
		for p in verts:
			if absf(p.y - y) < h * 0.18:
				rs.append(Vector2(p.x, p.z).distance_to(centre))
		rs.sort()
		rings.append((rs[int(rs.size() * 0.8)] if rs.size() > 0 else h * 0.2) * 0.82)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring_shade := [0.72, 0.92, 1.04]
	var ring_pts: Array = []
	for r in fr.size():
		var pts := PackedVector3Array()
		for k in SIDES:
			var ang := TAU * (k + 0.5 * r) / SIDES
			pts.append(Vector3(centre.x + cos(ang) * rings[r], y0 + h * fr[r], centre.y + sin(ang) * rings[r]))
		ring_pts.append(pts)
	var apex := Vector3(centre.x, y1, centre.y)
	var bottom := Vector3(centre.x, y0 - h * 0.04, centre.y)
	var axis := Vector3(centre.x, 0.0, centre.y)
	var vert := func(p: Vector3, up: float, s: float) -> void:
		var n := (p - axis)
		n.y = 0.0
		n = (n.normalized() * (1.0 - absf(up)) + Vector3(0, up, 0)).normalized()
		st.set_normal(n)
		st.set_color(Color(s * shade, s * shade, s * shade))
		st.add_vertex(p)
	# Godot front faces are clockwise seen from outside (verified in tools: every face normal
	# computed from the winding points away from the axis).
	for k in SIDES:
		var k2 := (k + 1) % SIDES
		vert.call(bottom, -1.0, ring_shade[0] * 0.8)
		vert.call(ring_pts[0][k2], -0.5, ring_shade[0])
		vert.call(ring_pts[0][k], -0.5, ring_shade[0])
	for r in fr.size() - 1:
		var lo: PackedVector3Array = ring_pts[r]
		var hi: PackedVector3Array = ring_pts[r + 1]
		for k in SIDES:
			var k2 := (k + 1) % SIDES
			vert.call(lo[k], 0.15, ring_shade[r])
			vert.call(lo[k2], 0.15, ring_shade[r])
			vert.call(hi[k], 0.35, ring_shade[r + 1])
			vert.call(lo[k2], 0.15, ring_shade[r])
			vert.call(hi[k2], 0.35, ring_shade[r + 1])
			vert.call(hi[k], 0.35, ring_shade[r + 1])
	var top: PackedVector3Array = ring_pts[fr.size() - 1]
	for k in SIDES:
		var k2 := (k + 1) % SIDES
		vert.call(top[k], 0.45, ring_shade[2])
		vert.call(top[k2], 0.45, ring_shade[2])
		vert.call(apex, 1.0, ring_shade[2] * 1.05)
	st.index()
	var mesh := st.commit()
	mesh.surface_set_material(0, material(near_cut, far_cut))
	return mesh
