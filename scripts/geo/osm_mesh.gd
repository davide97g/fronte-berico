extends RefCounted
## Growable triangle buffer (non-indexed) with normal, colour, UV and UV2 per
## vertex. Front faces are fixed automatically from the intended normal, so
## callers never think about Godot's winding (clockwise seen from the front).

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var uvs := PackedVector2Array()
var uv2s := PackedVector2Array()


func size() -> int:
	return verts.size()


func is_empty() -> bool:
	return verts.is_empty()


## One triangle; `n` is the face normal it should show to the viewer.
func tri(a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color,
		ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO,
		u2a := Vector2.ZERO, u2b := Vector2.ZERO, u2c := Vector2.ZERO) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		# Counter-clockwise from the front: swap to clockwise.
		_v(a, n, col, ua, u2a)
		_v(c, n, col, uc, u2c)
		_v(b, n, col, ub, u2b)
	else:
		_v(a, n, col, ua, u2a)
		_v(b, n, col, ub, u2b)
		_v(c, n, col, uc, u2c)


## Quad a-b-c-d (in order around the edge).
func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color,
		ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO, ud := Vector2.ZERO,
		u2a := Vector2.ZERO, u2b := Vector2.ZERO, u2c := Vector2.ZERO, u2d := Vector2.ZERO) -> void:
	tri(a, b, c, n, col, ua, ub, uc, u2a, u2b, u2c)
	tri(a, c, d, n, col, ua, uc, ud, u2a, u2c, u2d)


func _v(p: Vector3, n: Vector3, col: Color, uv: Vector2, uv2: Vector2) -> void:
	verts.append(p)
	normals.append(n)
	colors.append(col)
	uvs.append(uv)
	uv2s.append(uv2)


## Box (axis-aligned in its own basis) — handy for props.
func box(xf: Transform3D, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var c := [Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z),
		Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)]
	var p := []
	for v: Vector3 in c:
		p.append(xf * v)
	var b := xf.basis.orthonormalized()
	quad(p[0], p[1], p[2], p[3], -b.z, col)
	quad(p[5], p[4], p[7], p[6], b.z, col)
	quad(p[4], p[0], p[3], p[7], -b.x, col)
	quad(p[1], p[5], p[6], p[2], b.x, col)
	quad(p[3], p[2], p[6], p[7], b.y, col)
	quad(p[4], p[5], p[1], p[0], -b.y, col)


## Cylinder along local +Y from y=0 to y=height.
func cylinder(xf: Transform3D, r0: float, r1: float, height: float, seg: int, col: Color, caps := true) -> void:
	var b := xf.basis.orthonormalized()
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var n := b * ((d0 + d1) * 0.5).normalized()
		quad(xf * (d0 * r0), xf * (d1 * r0), xf * (d1 * r1 + Vector3.UP * height), xf * (d0 * r1 + Vector3.UP * height), n, col)
		if caps:
			tri(xf * (Vector3.UP * height), xf * (d0 * r1 + Vector3.UP * height), xf * (d1 * r1 + Vector3.UP * height), b.y, col)


## Move vertices [from, end) up by dy (relief: a building onto its ground).
func offset_y(from: int, dy: float) -> void:
	for i in range(from, verts.size()):
		verts[i].y += dy


func commit(mesh: ArrayMesh = null, material: Material = null) -> ArrayMesh:
	if mesh == null:
		mesh = ArrayMesh.new()
	if verts.is_empty():
		return mesh
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if material:
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
	return mesh
