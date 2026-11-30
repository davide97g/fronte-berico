extends Node3D
## Procedural terrain (smooth-shaded, painted by shaders/terrain.gdshader): rolling hills, a dirt trail loop with a spur to
## a flat test meadow in the middle, and mountains that bound the play area.
## Exposes height/trail queries so other systems can place things on it.

const SIZE := 400.0
const RES := 200
const CELL := SIZE / RES
const HALF := SIZE * 0.5
const TRAIL_HALF_WIDTH := 2.8
const TRAIL_BLEND := 6.0
const TRAIL_STEP := 1.0
const MEADOW_RADIUS := 28.0
const MEADOW_BLEND := 16.0

const GRASS_A := Color("#7a9e4c")
const GRASS_B := Color("#557f36")
const GRASS_DRY := Color("#a9a058")
const DIRT := Color("#a9805a")
const DIRT_DARK := Color("#8c6544")
const ROCK := Color("#8d867b")

var heights := PackedFloat32Array()
var trail_dist := PackedFloat32Array()
var trail_loop := PackedVector3Array()
var trail_spur := PackedVector3Array()
var meadow_height := 0.0
## Viewpoints on the trail's high points (scripts/world/viewpoints.gd reads `landmarks`, same
## shape as a scene document's {"type": "viewpoint", ...} landmarks).
var landmarks: Array = []
## Shown altitude = height + this (the forest has no real datum: a gentle hill country).
var altitude_base := 380.0

var _trail_y := PackedFloat32Array()
var _trail_off := PackedVector2Array()  # vertex -> nearest centreline point (visual only)
var _hills := FastNoiseLite.new()
var _detail := FastNoiseLite.new()
var _tint := FastNoiseLite.new()  # kept for API compatibility; colour now lives in the shader


func _init(seed_value: int = 7) -> void:
	_hills.seed = seed_value
	_hills.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_hills.frequency = 0.0055
	_hills.fractal_octaves = 3
	_detail.seed = seed_value + 11
	_detail.frequency = 0.05
	_tint.seed = seed_value + 23
	_tint.frequency = 0.018


func generate() -> void:
	add_to_group("world_query")  # HUD compass / street name lookup (scripts/ui/compass.gd)
	meadow_height = _raw_height(0.0, 0.0)
	trail_loop = _make_loop()
	trail_spur = _make_spur()
	_init_grid()
	_carve(trail_loop)
	_carve(trail_spur)
	_apply_trail()
	_build_mesh_and_collision()
	_build_walls()
	landmarks = _pick_viewpoints()


# --- Queries ---------------------------------------------------------------

## Exact height of the rendered/collision surface at world (x, z).
func height_at(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / CELL, 0.0, RES - 0.001)
	var fz := clampf((z + HALF) / CELL, 0.0, RES - 0.001)
	var i := int(fx)
	var j := int(fz)
	fx -= i
	fz -= j
	var ha := heights[_idx(i, j)]
	var hb := heights[_idx(i + 1, j)]
	var hc := heights[_idx(i, j + 1)]
	var hd := heights[_idx(i + 1, j + 1)]
	if fx + fz <= 1.0:
		return ha + (hb - ha) * fx + (hc - ha) * fz
	return hd + (hc - hd) * (1.0 - fx) + (hb - hd) * (1.0 - fz)


## Approximate distance from (x, z) to the nearest trail centreline.
func trail_distance_at(x: float, z: float) -> float:
	var i := clampi(roundi((x + HALF) / CELL), 0, RES)
	var j := clampi(roundi((z + HALF) / CELL), 0, RES)
	return trail_dist[_idx(i, j)]


## No streets in the procedural world (same API as scripts/geo/osm_world.gd).
func street_name_at(_x: float, _z: float) -> String:
	return ""


func normal_at(x: float, z: float) -> Vector3:
	var e := 0.5
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


func spawn_transform() -> Transform3D:
	var k := 30
	var p := trail_loop[k]
	var ahead := trail_loop[(k + 4) % trail_loop.size()]
	var dir := ahead - p
	dir.y = 0.0
	var basis := Basis.looking_at(dir.normalized(), Vector3.UP, true)
	return Transform3D(basis, Vector3(p.x, height_at(p.x, p.z) + 1.2, p.z))


# --- Generation ------------------------------------------------------------

## Two viewpoints on the drivable trail: the highest trail point, then the highest one at least
## 120 m away. Each faces the most open direction (lowest terrain 40–140 m out).
func _pick_viewpoints() -> Array:
	var names := ["Belvedere del Colle", "Poggio dei Pini"]
	var pts: Array[Vector3] = []
	for p in trail_loop:
		pts.append(p)
	for p in trail_spur:
		pts.append(p)
	pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return height_at(a.x, a.z) > height_at(b.x, b.z))
	var out: Array = []
	for p in pts:
		if out.size() >= names.size():
			break
		if Vector2(p.x, p.z).length() < MEADOW_RADIUS + 20.0:
			continue
		var far_enough := true
		for o: Dictionary in out:
			if Vector2(p.x - float(o.x), p.z - float(o.z)).length() < 120.0:
				far_enough = false
		if not far_enough:
			continue
		var best := 0.0
		var best_h := INF
		for k in 24:
			var a := TAU * k / 24.0
			var sum := 0.0
			for d: float in [40.0, 70.0, 100.0, 140.0]:
				var q := Vector2(p.x, p.z) + Vector2(sin(a), cos(a)) * d
				sum += height_at(clampf(q.x, -HALF, HALF), clampf(q.y, -HALF, HALF))
			if sum < best_h:
				best_h = sum
				best = a
		out.append({"type": "viewpoint", "name": names[out.size()], "x": snappedf(p.x, 0.1), "z": snappedf(p.z, 0.1),
			"facing": snappedf(best, 0.001), "radius": 12.0, "orbit_radius": 58.0, "orbit_height": 32.0})
	return out


func _idx(i: int, j: int) -> int:
	return j * (RES + 1) + i


func _raw_height(x: float, z: float) -> float:
	var h := _hills.get_noise_2d(x, z) * 22.0 + _detail.get_noise_2d(x, z) * 0.9
	var edge := smoothstep(150.0, 196.0, maxf(absf(x), absf(z)))
	return h + edge * 38.0


func _shape_height(x: float, z: float) -> float:
	var m := 1.0 - smoothstep(MEADOW_RADIUS, MEADOW_RADIUS + MEADOW_BLEND, Vector2(x, z).length())
	return lerpf(_raw_height(x, z), meadow_height, m)


func _loop_radius(theta: float) -> float:
	return 100.0 + 26.0 * sin(2.0 * theta + 0.5) + 13.0 * sin(5.0 * theta + 1.3)


func _make_loop() -> PackedVector3Array:
	var dense := PackedVector2Array()
	for k in 4000:
		var t := TAU * k / 4000.0
		dense.append(Vector2(cos(t), sin(t)) * _loop_radius(t))
	dense.append(dense[0])
	var pts := _resample(dense)
	pts.remove_at(pts.size() - 1)
	var ys := PackedFloat32Array()
	for p in pts:
		ys.append(_shape_height(p.x, p.y))
	ys = _smooth_closed(ys, 16, 4)
	var out := PackedVector3Array()
	for k in pts.size():
		out.append(Vector3(pts[k].x, ys[k], pts[k].y))
	return out


func _make_spur() -> PackedVector3Array:
	var start := trail_loop[0]
	var end := Vector2(MEADOW_RADIUS - 6.0, 0.0)
	var dense := PackedVector2Array()
	for k in 401:
		var t := k / 400.0
		var p := Vector2(start.x, start.z).lerp(end, t)
		p.y += sin(t * PI) * 9.0
		dense.append(p)
	var pts := _resample(dense)
	var out := PackedVector3Array()
	for k in pts.size():
		var t := smoothstep(0.0, 1.0, float(k) / maxf(1.0, pts.size() - 1))
		out.append(Vector3(pts[k].x, lerpf(start.y, meadow_height, t), pts[k].y))
	return out


func _resample(dense: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array([dense[0]])
	var carry := 0.0
	for k in range(1, dense.size()):
		var a := dense[k - 1]
		var b := dense[k]
		var seg := a.distance_to(b)
		var d := TRAIL_STEP - carry
		while d <= seg:
			out.append(a.lerp(b, d / seg))
			d += TRAIL_STEP
		carry = seg - (d - TRAIL_STEP)
	return out


func _smooth_closed(v: PackedFloat32Array, window: int, passes: int) -> PackedFloat32Array:
	var n := v.size()
	for _p in passes:
		var out := PackedFloat32Array()
		out.resize(n)
		for k in n:
			var s := 0.0
			for o in range(-window, window + 1):
				s += v[(k + o + n) % n]
			out[k] = s / (2 * window + 1)
		v = out
	return v


func _init_grid() -> void:
	var count := (RES + 1) * (RES + 1)
	heights.resize(count)
	trail_dist.resize(count)
	_trail_y.resize(count)
	_trail_off.resize(count)
	for j in RES + 1:
		for i in RES + 1:
			var k := _idx(i, j)
			heights[k] = _shape_height(-HALF + i * CELL, -HALF + j * CELL)
			trail_dist[k] = 1.0e6


func _carve(points: PackedVector3Array) -> void:
	var rad := ceili((TRAIL_HALF_WIDTH + TRAIL_BLEND) / CELL)
	for p in points:
		var ci := roundi((p.x + HALF) / CELL)
		var cj := roundi((p.z + HALF) / CELL)
		for j in range(maxi(cj - rad, 0), mini(cj + rad, RES) + 1):
			for i in range(maxi(ci - rad, 0), mini(ci + rad, RES) + 1):
				var k := _idx(i, j)
				var d := Vector2(-HALF + i * CELL - p.x, -HALF + j * CELL - p.z).length()
				if d < trail_dist[k]:
					trail_dist[k] = d
					_trail_y[k] = p.y
					_trail_off[k] = Vector2(-HALF + i * CELL - p.x, -HALF + j * CELL - p.z)


func _apply_trail() -> void:
	for k in heights.size():
		var d := trail_dist[k]
		if d < TRAIL_HALF_WIDTH + TRAIL_BLEND:
			var t := 1.0 - smoothstep(TRAIL_HALF_WIDTH, TRAIL_HALF_WIDTH + TRAIL_BLEND, d)
			heights[k] = lerpf(heights[k], _trail_y[k] - 0.08, t)


func _vertex(i: int, j: int) -> Vector3:
	return Vector3(-HALF + i * CELL, heights[_idx(i, j)], -HALF + j * CELL)


func _build_mesh_and_collision() -> void:
	# Visual mesh: indexed grid with smoothed per-vertex normals (same triangles
	# as the collision mesh, so height_at() still matches what you see).
	var vcount := (RES + 1) * (RES + 1)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(vcount)
	normals.resize(vcount)
	uvs.resize(vcount)
	for j in RES + 1:
		for i in RES + 1:
			var k := _idx(i, j)
			verts[k] = _vertex(i, j)
			var hl := heights[_idx(maxi(i - 1, 0), j)]
			var hr := heights[_idx(mini(i + 1, RES), j)]
			var hd := heights[_idx(i, maxi(j - 1, 0))]
			var hu := heights[_idx(i, mini(j + 1, RES))]
			normals[k] = Vector3(hl - hr, 2.0 * CELL, hd - hu).normalized()
			# UV = offset to the nearest trail centreline point. Offsets interpolate
			# exactly across triangles (unlike distances), so the shader gets crisp
			# trail edges and ruts even on the coarse grid.
			uvs[k] = _trail_off[k] if trail_dist[k] < 1.0e5 else Vector2(60.0, 0.0)
	var indices := PackedInt32Array()
	indices.resize(RES * RES * 6)
	var faces := PackedVector3Array()
	faces.resize(RES * RES * 6)
	var w := 0
	for j in RES:
		for i in RES:
			# Godot front faces are clockwise seen from the front (here: from above).
			var quad := [_idx(i, j), _idx(i + 1, j), _idx(i, j + 1),
				_idx(i + 1, j), _idx(i + 1, j + 1), _idx(i, j + 1)]
			for q in quad:
				indices[w] = q
				faces[w] = verts[q]
				w += 1

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/geo/terrain.gdshader")
	mat.set_shader_parameter("trail_half_width", TRAIL_HALF_WIDTH)
	mesh.surface_set_material(0, mat)

	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = mesh
	add_child(mi)

	var body := StaticBody3D.new()
	body.name = "GroundBody"
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


func _build_walls() -> void:
	var body := StaticBody3D.new()
	body.name = "Bounds"
	for side in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var box := BoxShape3D.new()
		box.size = Vector3(SIZE, 200.0, 4.0) if side.x == 0 else Vector3(4.0, 200.0, SIZE)
		var cs := CollisionShape3D.new()
		cs.shape = box
		cs.position = side * (HALF - 6.0)
		body.add_child(cs)
	add_child(body)
