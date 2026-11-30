extends Node3D
## Batches many instances into MultiMeshes.
##   add(model_path, xf)            imported model (all its mesh parts)
##   add_mesh(mesh, xf, color)      a Mesh with a per-instance colour (tint, multiplied into COLOR)
## then build(). With chunk_size > 0 instances are split into square tiles, one
## MultiMeshInstance3D each, so frustum culling and visibility_end work per tile.

var cast_shadows := true
var chunk_size := 0.0
## Hide tiles farther than this from the camera (0 = never). Measured to the
## tile's AABB, so add about half a tile of slack to any shader fade distance.
var visibility_end := 0.0
var visibility_begin := 0.0
## Per-instance LOD layers (trees): the meshes' shaders hide each instance outside
## [visibility_begin, visibility_end] from the camera (foliage / bark / impostor near_cut, far_cut).
## The renderer measures visibility ranges to the centre of a tile's AABB, up to half its diagonal
## away from a given instance, so the tile ranges are widened by that much: they only cull tiles
## with nothing to draw and never hide an instance its shader still shows. Without it a tree can be
## inside its layer's distance window while its tile is still (or already) out of range: the tree
## vanishes on approach and comes back a few dozen metres later.
var range_slack := false

## Debug (--census, scripts/debug/perf_log.gd): keep each MultiMeshInstance3D's instance origins
## in meta "origins", since the headless renderer cannot read MultiMesh data back.
static var debug_keep_origins := OS.get_cmdline_user_args().has("--census") \
		or OS.get_cmdline_user_args().has("--tree-handover")   # set this early: the forest builds before perf_log

var _groups := {}  # key (path or Mesh) -> {chunk Vector2i: [Array[Transform3D], PackedColorArray]}
var instance_total := 0


func add(path: String, xf: Transform3D) -> void:
	_push(path, xf, Color(1, 1, 1, 1))


func add_mesh(mesh: Mesh, xf: Transform3D, custom := Color(1, 1, 1, 0)) -> void:
	_push(mesh, xf, custom)


func _push(key: Variant, xf: Transform3D, custom: Color) -> void:
	var ck := Vector2i.ZERO
	if chunk_size > 0.0:
		ck = Vector2i(floori(xf.origin.x / chunk_size), floori(xf.origin.z / chunk_size))
	if not _groups.has(key):
		_groups[key] = {}
	var chunks: Dictionary = _groups[key]
	if not chunks.has(ck):
		chunks[ck] = [[], PackedColorArray()]
	chunks[ck][0].append(xf)
	chunks[ck][1].append(custom)
	instance_total += 1


func build() -> void:
	for key in _groups:
		var is_model := key is String
		var parts: Array = mesh_parts(key) if is_model else [[key, Transform3D()]]
		var chunks: Dictionary = _groups[key]
		for ck in chunks:
			var xforms: Array = chunks[ck][0]
			var customs: PackedColorArray = chunks[ck][1]
			for part in parts:
				var mmi := MultiMeshInstance3D.new()
				var nm: String = (key.get_file().get_basename() if is_model else String((key as Mesh).resource_path.get_file().get_basename()))
				mmi.name = nm if not nm.is_empty() else "Mesh"  # procedural meshes have no resource path
				mmi.multimesh = _make_multimesh(part[0], part[1], xforms, customs, not is_model)
				if not cast_shadows:
					mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				var slack := _half_diagonal(mmi.multimesh, xforms, part[1]) + 1.0 if range_slack else 0.0
				if visibility_end > 0.0:
					mmi.visibility_range_end = visibility_end + slack
				if visibility_begin - slack > 0.0:
					mmi.visibility_range_begin = visibility_begin - slack
				if debug_keep_origins:
					var o := PackedVector3Array()
					for x: Transform3D in xforms:
						o.append(x.origin)
					mmi.set_meta("origins", o)
					mmi.set_meta("xforms", xforms.map(func(x: Transform3D) -> Transform3D: return x * part[1]))
				add_child(mmi)
	_groups.clear()


## Half the diagonal of a tile's AABB (what the renderer measures visibility ranges to the centre of).
static func _half_diagonal(mm: MultiMesh, xforms: Array, local: Transform3D) -> float:
	var box := mm.get_aabb()   # computed by the renderer (empty in headless runs)
	if box.size == Vector3.ZERO and not xforms.is_empty():
		var mb := mm.mesh.get_aabb()
		box = (xforms[0] as Transform3D) * local * mb
		for x: Transform3D in xforms:
			box = box.merge(x * local * mb)
	return box.size.length() * 0.5


static func _make_multimesh(mesh: Mesh, local: Transform3D, xforms: Array, customs: PackedColorArray,
		use_custom: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = use_custom
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k] * local)
		if use_custom:
			mm.set_instance_color(k, customs[k])
	return mm


## Returns [[Mesh, Transform3D relative to model root], ...] for a model file.
static func mesh_parts(path: String) -> Array:
	var root: Node = load(path).instantiate()
	var out := []
	var stack := [[root, Transform3D()]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node = item[0]
		var xf: Transform3D = item[1]
		if node is Node3D and node != root:
			xf = xf * (node as Node3D).transform
		if node is MeshInstance3D and (node as MeshInstance3D).mesh:
			out.append([(node as MeshInstance3D).mesh, xf])
		for child in node.get_children():
			stack.append([child, xf])
	root.free()
	return out
