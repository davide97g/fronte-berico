extends Node3D
## Cover and street life for the fight: the squares (found by measuring open space with
## raycasts, so Piazza dei Signori, Piazza delle Erbe, Piazza Duomo… come out by themselves)
## get clusters of sandbags, jersey barriers, burnt-out cars, café dehors, planters, market
## stalls and crates; the streets get wrecked/parked cars and bins along the kerb.
## Everything solid is on collision layer 1, so it stops bullets, blocks sight lines and is
## respected by the bots' walk graph (built after this, nav.gd shortcut rays).

const CARS := ["res://assets/traffic/hatch/hatch.glb", "res://assets/traffic/minivan/minivan.glb", "res://assets/traffic/taxi/taxi.glb"]
const GRID := 5.0
const OPEN := 9.0              ## clearance (m) that makes a spot part of a square
const SQUARE_GAP := 11.0
const STREET_GAP := 26.0

var world: Node3D
var stats := {}
var _rng := RandomNumberGenerator.new()
var _space: PhysicsDirectSpaceState3D
var _body: StaticBody3D
var _mats := {}
var _cars := {}
var _placed: Array[Vector2] = []
var _segs := {}                  ## Vector2i (10 m cell) -> Array of [a, b]: every walkable line


func build(w: Node3D, arena: Rect2, space: PhysicsDirectSpaceState3D, seed_: int) -> void:
	world = w
	_space = space
	_rng.seed = seed_
	_body = StaticBody3D.new()
	_body.name = "CoverBody"
	add_child(_body)
	_index_paths(arena.grow(20))
	# 1. squares
	var spots: Array[Vector2] = []
	var x := arena.position.x + GRID
	while x < arena.end.x - GRID:
		var z := arena.position.y + GRID
		while z < arena.end.y - GRID:
			var p := Vector2(x + _rng.randf_range(-1.5, 1.5), z + _rng.randf_range(-1.5, 1.5))
			if _clearance(p) >= OPEN:
				spots.append(p)
			z += GRID
		x += GRID
	for i in range(spots.size() - 1, 0, -1):     # seeded shuffle: same cover on server and clients
		var j := _rng.randi_range(0, i)
		var tmp := spots[i]
		spots[i] = spots[j]
		spots[j] = tmp
	for p in spots:
		if _far_from_placed(p, SQUARE_GAP) and _rng.randf() < 0.75:
			_square_prop(p)
	# 2. streets
	for r in world.roads:
		if r.dead or r.water or r.bridge or r.pts.size() < 2:
			continue
		if r.kind in ["footway", "steps", "path", "cycleway"]:
			continue
		var acc := _rng.randf() * STREET_GAP
		for i in r.pts.size() - 1:
			var a: Vector2 = r.pts[i]
			var b: Vector2 = r.pts[i + 1]
			var seg := a.distance_to(b)
			var t := acc
			while t < seg:
				var p := a.lerp(b, t / seg)
				var dir := (b - a) / seg
				if arena.grow(-4).has_point(p):
					_street_prop(p, dir, float(r.width))
				t += STREET_GAP * _rng.randf_range(0.7, 1.4)
			acc = t - seg
	print("cover: %s" % [stats])


# --------------------------------------------------------------------------------------
# Space tests
# --------------------------------------------------------------------------------------

func _gy(p: Vector2) -> float:
	return world.height_at(p.x, p.y)


func _clearance(p: Vector2, max_d := 14.0) -> float:
	var o := Vector3(p.x, _gy(p) + 1.2, p.y)
	var best := max_d
	for i in 8:
		var a := TAU * i / 8.0
		var q := PhysicsRayQueryParameters3D.create(o, o + Vector3(cos(a), 0, sin(a)) * max_d, 1)
		q.hit_from_inside = true
		var hit := _space.intersect_ray(q)
		if not hit.is_empty():
			best = minf(best, o.distance_to(hit.position))
	return best


func _far_from_placed(p: Vector2, gap: float) -> bool:
	for q in _placed:
		if q.distance_to(p) < gap:
			return false
	return true


## Every road / footway line (what nav.gd walks on), hashed in 10 m cells.
func _index_paths(area: Rect2) -> void:
	for r in world.roads:
		if r.dead or r.water or r.tunnel or r.pts.size() < 2:
			continue
		for i in r.pts.size() - 1:
			var a: Vector2 = r.pts[i]
			var b: Vector2 = r.pts[i + 1]
			if not area.has_point(a) and not area.has_point(b):
				continue
			var lo := Vector2i(floori(minf(a.x, b.x) / 10.0), floori(minf(a.y, b.y) / 10.0))
			var hi := Vector2i(floori(maxf(a.x, b.x) / 10.0), floori(maxf(a.y, b.y) / 10.0))
			for cz in range(lo.y, hi.y + 1):
				for cx in range(lo.x, hi.x + 1):
					var k := Vector2i(cx, cz)
					if not _segs.has(k):
						_segs[k] = []
					_segs[k].append([a, b])


## Exact distance to the nearest walkable line (soldiers walk the centre lines).
func _path_dist(p: Vector2) -> float:
	var c := Vector2i(floori(p.x / 10.0), floori(p.y / 10.0))
	var best := 99.0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for s: Array in _segs.get(c + Vector2i(dx, dz), []):
				var q := Geometry2D.get_closest_point_to_segment(p, s[0], s[1])
				best = minf(best, q.distance_to(p))
	return best


## Keep the walk graph's lines free: a soldier (r 0.36) passes beside the prop.
func _off_paths(p: Vector2, d: float) -> bool:
	return _path_dist(p) > d


## Would a box (half extents, yaw) at p overlap a building / landmark / other prop?
func _free(p: Vector2, half: Vector3, yaw: float) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var bs := BoxShape3D.new()
	bs.size = half * 2.0
	q.shape = bs
	q.collision_mask = 1
	q.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, _gy(p) + half.y + 0.35, p.y))
	return _space.intersect_shape(q, 1).is_empty()


# --------------------------------------------------------------------------------------
# Placement
# --------------------------------------------------------------------------------------

func _square_prop(p: Vector2) -> void:
	var r := _rng.randf()
	var yaw := _rng.randf() * TAU
	var kind := "sandbags" if r < 0.2 else ("jersey" if r < 0.34 else ("wreck" if r < 0.5 else ("dehors" if r < 0.64 \
		else ("planter" if r < 0.74 else ("stall" if r < 0.86 else "crates")))))
	var half: Vector3 = {"sandbags": Vector3(1.6, 0.5, 0.5), "jersey": Vector3(3.2, 0.45, 0.4), "wreck": Vector3(1.0, 0.8, 2.2),
		"dehors": Vector3(2.2, 0.5, 2.2), "planter": Vector3(0.8, 0.5, 0.8), "stall": Vector3(1.5, 0.6, 1.0),
		"crates": Vector3(1.0, 0.6, 1.0)}[kind]
	if not _free(p, half, yaw) or not _off_paths(p, maxf(half.x, half.z) + 0.8):
		return
	_placed.append(p)
	call("_make_" + kind, p, yaw)
	stats[kind] = int(stats.get(kind, 0)) + 1


func _street_prop(p: Vector2, dir: Vector2, width: float) -> void:
	var side := 1.0 if _rng.randf() < 0.5 else -1.0
	var nrm := Vector2(-dir.y, dir.x) * side
	var off := width * 0.5 - 1.0
	if off < 1.2:
		return  # too narrow (contrà): keep it walkable
	var q := p + nrm * off
	var yaw := atan2(-dir.x, -dir.y)
	var r := _rng.randf()
	var kind := "car" if r < 0.55 else ("bins" if r < 0.85 else "crates")
	var half := Vector3(0.95, 0.8, 2.2) if kind == "car" else (Vector3(0.9, 0.7, 0.6) if kind == "bins" else Vector3(0.7, 0.6, 0.7))
	if kind == "car":
		q = p + nrm * maxf(off - 0.2, 1.2)
	if not _far_from_placed(q, 6.0) or not _free(q, half, yaw if kind == "car" else yaw + PI * 0.5) or not _off_paths(q, (half.x + 0.7) if kind == "car" else (maxf(half.x, half.z) + 0.75)):
		return
	_placed.append(q)
	match kind:
		"car":
			_make_car(q, yaw + (PI if _rng.randf() < 0.5 else 0.0) + _rng.randf_range(-0.06, 0.06), _rng.randf() < 0.55)
		"bins":
			_make_bins(q, yaw)
		"crates":
			_make_crates(q, yaw)
	stats["street_" + kind] = int(stats.get("street_" + kind, 0)) + 1


# --------------------------------------------------------------------------------------
# Builders
# --------------------------------------------------------------------------------------

func _mat(name: String, col: Color, rough := 0.9, metal := 0.0) -> StandardMaterial3D:
	if _mats.has(name):
		return _mats[name]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	_mats[name] = m
	return m


func _mesh(parent: Node3D, mesh: Mesh, m: Material, xf: Transform3D, shadow := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	mi.transform = xf
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 260.0
	parent.add_child(mi)
	return mi


func _bx(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


func _root(p: Vector2, yaw: float) -> Node3D:
	var n := Node3D.new()
	add_child(n)
	n.global_transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, _gy(p), p.y))
	return n


func _solid(root: Node3D, size: Vector3, local: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	_body.add_child(cs)
	cs.global_transform = Transform3D(root.global_basis, root.global_transform * local)


func _make_sandbags(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var m := _mat("burlap", Color(0.5, 0.45, 0.33), 1.0)
	var bag := CapsuleMesh.new()
	bag.radius = 0.15
	bag.height = 0.62
	bag.radial_segments = 10
	bag.rings = 2
	for row in 3:
		var n := 5 - (row % 2)
		for i in n:
			var x := (i - (n - 1) * 0.5) * 0.6 + _rng.randf_range(-0.03, 0.03)
			var xf := Transform3D(Basis(Vector3.FORWARD, PI * 0.5).scaled(Vector3(1, 1, 1.6)).rotated(Vector3.UP, _rng.randf_range(-0.08, 0.08)),
				Vector3(x, 0.15 + row * 0.27, _rng.randf_range(-0.03, 0.03)))
			_mesh(root, bag, m, xf, row == 2)
	_solid(root, Vector3(3.0, 0.95, 0.55), Vector3(0, 0.47, 0))


func _make_jersey(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var m := _mat("concrete", Color(0.66, 0.65, 0.62), 0.95)
	var mesh := _jersey_mesh()
	for i in 2:
		_mesh(root, mesh, m, Transform3D(Basis(), Vector3((i - 0.5) * 3.05, 0, 0)))
	_solid(root, Vector3(6.1, 0.85, 0.6), Vector3(0, 0.42, 0))


var _jersey: ArrayMesh
func _jersey_mesh() -> ArrayMesh:
	if _jersey:
		return _jersey
	var prof := [Vector2(-0.3, 0), Vector2(-0.3, 0.08), Vector2(-0.22, 0.25), Vector2(-0.08, 0.82),
		Vector2(0.08, 0.82), Vector2(0.22, 0.25), Vector2(0.3, 0.08), Vector2(0.3, 0)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var L := 1.48
	for i in prof.size() - 1:
		var a: Vector2 = prof[i]
		var b: Vector2 = prof[i + 1]
		var v := [Vector3(-L, a.y, a.x), Vector3(L, a.y, a.x), Vector3(L, b.y, b.x), Vector3(-L, b.y, b.x)]
		st.add_vertex(v[0]); st.add_vertex(v[2]); st.add_vertex(v[1])
		st.add_vertex(v[0]); st.add_vertex(v[3]); st.add_vertex(v[2])
	for sx in [-L, L]:
		for i in range(1, prof.size() - 1):
			var a: Vector2 = prof[0]
			var b: Vector2 = prof[i]
			var c: Vector2 = prof[i + 1]
			if sx > 0:
				st.add_vertex(Vector3(sx, a.y, a.x)); st.add_vertex(Vector3(sx, b.y, b.x)); st.add_vertex(Vector3(sx, c.y, c.x))
			else:
				st.add_vertex(Vector3(sx, a.y, a.x)); st.add_vertex(Vector3(sx, c.y, c.x)); st.add_vertex(Vector3(sx, b.y, b.x))
	st.generate_normals()
	_jersey = st.commit()
	return _jersey


func _make_wreck(p: Vector2, yaw: float) -> void:
	_make_car(p, yaw, true)


func _make_car(p: Vector2, yaw: float, burnt: bool) -> void:
	var path: String = CARS[_rng.randi() % CARS.size()]
	if not _cars.has(path):
		_cars[path] = load(path)
	var root := _root(p, yaw)
	var car: Node3D = (_cars[path] as PackedScene).instantiate()
	root.add_child(car)
	if burnt:
		car.rotation = Vector3(_rng.randf_range(-0.05, 0.05), 0, _rng.randf_range(-0.07, 0.07))
		car.position.y = -0.12
		var charred := _mat("charred", Color(0.07, 0.065, 0.06), 0.95, 0.3)
		var rust := _mat("rust", Color(0.28, 0.14, 0.08), 0.95, 0.2)
		var i := 0
		for mi: MeshInstance3D in car.find_children("*", "MeshInstance3D", true, false):
			mi.material_override = charred if i % 3 != 1 else rust
			i += 1
		if _rng.randf() < 0.45:
			_smoke(root)
	var aabb := _aabb(car)
	_solid(root, Vector3(aabb.size.x, aabb.size.y * 0.85, aabb.size.z), aabb.get_center() - Vector3(0, aabb.size.y * 0.07, 0))


func _aabb(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		var bb: AABB = (n.global_transform.affine_inverse() * mi.global_transform) * mi.get_aabb()
		out = bb if first else out.merge(bb)
		first = false
	if first:
		return AABB(Vector3(-0.9, 0, -2.1), Vector3(1.8, 1.4, 4.2))
	return out


func _smoke(root: Node3D) -> void:
	var p := GPUParticles3D.new()
	p.amount = 24
	p.lifetime = 7.0
	p.position = Vector3(0, 1.1, 0.6)
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 12.0
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 1.6
	pm.gravity = Vector3(0.35, 0.25, 0.1)
	pm.scale_min = 1.0
	pm.scale_max = 2.2
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.4))
	sc.add_point(Vector2(1, 2.5))
	var ct := CurveTexture.new()
	ct.curve = sc
	pm.scale_curve = ct
	var grad := Gradient.new()
	grad.set_color(0, Color(0.16, 0.15, 0.14, 0.55))
	grad.set_color(1, Color(0.3, 0.3, 0.3, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1.6, 1.6)
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			var d := Vector2(x - 15.5, y - 15.5).length() / 16.0
			img.set_pixel(x, y, Color(1, 1, 1, pow(clampf(1.0 - d, 0, 1), 1.6)))
	m.albedo_texture = ImageTexture.create_from_image(img)
	q.material = m
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-10, -2, -10), Vector3(20, 40, 20))
	root.add_child(p)


func _make_dehors(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var metal := _mat("alu", Color(0.7, 0.71, 0.72), 0.4, 0.8)
	var top := CylinderMesh.new()
	top.top_radius = 0.38
	top.bottom_radius = 0.38
	top.height = 0.03
	var leg := CylinderMesh.new()
	leg.top_radius = 0.03
	leg.bottom_radius = 0.03
	leg.height = 0.72
	var seat := _bx(Vector3(0.42, 0.04, 0.42))
	var back := _bx(Vector3(0.42, 0.42, 0.04))
	var cream := _mat("canvas", Color(0.9, 0.86, 0.76), 0.95)
	var chair_m := _mat("rattan", Color(0.42, 0.3, 0.18), 0.9)
	for ti in 2:
		var c := Vector3((ti - 0.5) * 2.2, 0, _rng.randf_range(-0.4, 0.4))
		_mesh(root, leg, metal, Transform3D(Basis(), c + Vector3(0, 0.36, 0)), false)
		_mesh(root, top, metal, Transform3D(Basis(), c + Vector3(0, 0.735, 0)))
		for k in 4:
			if _rng.randf() < 0.2:
				continue
			var a := k * PI * 0.5 + _rng.randf_range(-0.3, 0.3)
			var cp := c + Vector3(cos(a), 0, sin(a)) * 0.62
			var cb := Basis(Vector3.UP, -a + PI * 0.5)
			_mesh(root, seat, chair_m, Transform3D(cb, cp + Vector3(0, 0.45, 0)), false)
			_mesh(root, back, chair_m, Transform3D(cb, cp + cb * Vector3(0, 0.68, 0.2)), false)
		_solid(root, Vector3(0.8, 0.76, 0.8), c + Vector3(0, 0.38, 0))
	# umbrella
	var pole := CylinderMesh.new()
	pole.top_radius = 0.03
	pole.bottom_radius = 0.03
	pole.height = 2.4
	_mesh(root, pole, metal, Transform3D(Basis(), Vector3(0, 1.2, 0)), false)
	var canopy := CylinderMesh.new()
	canopy.top_radius = 0.05
	canopy.bottom_radius = 1.9
	canopy.height = 0.45
	canopy.radial_segments = 8
	canopy.cap_bottom = false
	var cm := cream.duplicate() as StandardMaterial3D
	cm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mesh(root, canopy, cm, Transform3D(Basis(), Vector3(0, 2.3, 0)))


func _make_planter(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	_mesh(root, _bx(Vector3(1.5, 0.85, 1.5)), _mat("stone", Color(0.82, 0.79, 0.72), 0.9), Transform3D(Basis(), Vector3(0, 0.425, 0)))
	var bush := SphereMesh.new()
	bush.radius = 0.75
	bush.height = 1.2
	_mesh(root, bush, _mat("leaf", Color(0.2, 0.32, 0.14), 0.95), Transform3D(Basis(), Vector3(0, 1.2, 0)))
	_solid(root, Vector3(1.5, 0.85, 1.5), Vector3(0, 0.425, 0))


func _make_stall(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var wood := _mat("wood", Color(0.45, 0.32, 0.2), 0.9)
	_mesh(root, _bx(Vector3(2.6, 0.08, 1.2)), wood, Transform3D(Basis(), Vector3(0, 0.9, 0)))
	_mesh(root, _bx(Vector3(2.6, 0.85, 0.05)), wood, Transform3D(Basis(), Vector3(0, 0.45, 0.58)))
	for sx in [-1.25, 1.25]:
		for sz in [-0.55, 0.55]:
			_mesh(root, _bx(Vector3(0.06, 2.3, 0.06)), wood, Transform3D(Basis(), Vector3(sx, 1.15, sz)), false)
	var red := _rng.randf() < 0.5
	var cm := _mat("canvas_r" if red else "canvas_w", Color(0.6, 0.18, 0.14) if red else Color(0.88, 0.85, 0.76), 0.95)
	_mesh(root, _bx(Vector3(2.9, 0.04, 1.6)), cm, Transform3D(Basis(Vector3.RIGHT, 0.12), Vector3(0, 2.3, 0)))
	var fruit := [Color(0.85, 0.45, 0.1), Color(0.75, 0.12, 0.1), Color(0.5, 0.65, 0.18)]
	for i in 4:
		_mesh(root, _bx(Vector3(0.5, 0.22, 0.38)), _mat("crate_%d" % (i % 3), fruit[i % 3], 0.8), Transform3D(Basis(), Vector3(-0.9 + i * 0.6, 1.05, -0.2)), false)
	_solid(root, Vector3(2.6, 0.95, 1.2), Vector3(0, 0.47, 0))


func _make_crates(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var wood := _mat("crate", Color(0.52, 0.4, 0.26), 0.9)
	var n := _rng.randi_range(2, 5)
	for i in n:
		var s := _rng.randf_range(0.6, 0.9)
		var pos := Vector3(_rng.randf_range(-0.6, 0.6), s * 0.5, _rng.randf_range(-0.6, 0.6))
		if i >= 3:
			pos.y += 0.75
		var b := Basis(Vector3.UP, _rng.randf_range(-0.4, 0.4))
		_mesh(root, _bx(Vector3(s, s, s)), wood, Transform3D(b, pos))
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(s, s, s)
		cs.shape = bs
		_body.add_child(cs)
		cs.global_transform = root.global_transform * Transform3D(b, pos)


func _make_bins(p: Vector2, yaw: float) -> void:
	var root := _root(p, yaw)
	var cols := [Color(0.18, 0.35, 0.2), Color(0.35, 0.36, 0.38), Color(0.6, 0.5, 0.15), Color(0.2, 0.3, 0.55)]
	var n := _rng.randi_range(1, 3)
	for i in n:
		var x := (i - (n - 1) * 0.5) * 1.75
		var m := _mat("bin_%d" % (i % 4), cols[(i + _rng.randi()) % 4], 0.6)
		_mesh(root, _bx(Vector3(1.6, 1.25, 1.05)), m, Transform3D(Basis(), Vector3(x, 0.72, 0)))
		_mesh(root, _bx(Vector3(1.66, 0.1, 1.1)), m, Transform3D(Basis(Vector3.RIGHT, -0.06), Vector3(x, 1.4, 0)))
	_solid(root, Vector3(1.75 * n, 1.4, 1.1), Vector3(0, 0.7, 0))
