extends Node3D
## Custom models of the real landmarks along the routes (Basilica Palladiana, Torre Bissara,
## Loggia del Capitaniato, the columns of Piazza dei Signori, the Duomo, Monte Berico, the
## Montecchio castles, city gates, churches…), placed on their OSM footprints.
##
## Data: data/map/landmarks.json, baked by tools/landmarks/extract.py from the curated
## tools/landmarks/spec.json (visibility from the routes checked with visibility.py).
## The generic extrusions of those OSM buildings are skipped (world.skip_buildings).
##
## Each landmark is one MeshInstance3D (vertex colours, flat normals, one shared material) in
## its own frame: origin on the footprint's oriented box centre at ground height, +X along
## the long side, +Z across. Built procedurally from a few primitives (block, column, arch
## openings, gable, dome, merlons), so they are cheap and visible from far away.

const DATA := "res://data/map/landmarks.json"
const RANGE := 3200.0            ## built when this close to the race route

# palette
const STONE := Color(0.9, 0.88, 0.82)        ## Istrian stone / white marble
const STONE_D := Color(0.78, 0.76, 0.7)
const BRICK := Color(0.5, 0.25, 0.17)
const BRICK_D := Color(0.4, 0.2, 0.14)
const STUCCO := Color(0.9, 0.82, 0.66)
const PINK := Color(0.88, 0.72, 0.68)
const COPPER := Color(0.27, 0.47, 0.4)       ## verdigris (Basilica roof)
const LEAD := Color(0.55, 0.58, 0.58)
const TILE := Color(0.66, 0.33, 0.22)
const DARK := Color(0.07, 0.065, 0.06)       ## openings, loggia shade
const SHADE := Color(0.32, 0.3, 0.27)
const CASTLE := Color(0.74, 0.68, 0.56)

var world: Node3D
var built: Array[String] = []
var _st: SurfaceTool
var _solid: StaticBody3D
var _mat: StandardMaterial3D
var _xf := Transform3D()         ## current landmark frame (for colliders)
var _ground := Callable()        ## local (x, z) -> local y of the terrain (castles on hills)


## route_pts: the race route (Vector3), only landmarks within RANGE of it are built.
## Returns the OSM building ids the generic builder must skip (all of them, so a landmark
## streamed in later never doubles up).
static func skip_ids() -> Dictionary:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var out := {}
	for i in d.get("skip", []):
		out[int(i)] = true
	return out


func build(w: Node3D, route_pts: PackedVector3Array) -> void:
	world = w
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = 0.85
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED   # hand-built faces: winding not guaranteed
	_solid = StaticBody3D.new()
	_solid.name = "LandmarkColliders"
	add_child(_solid)
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var t0 := Time.get_ticks_msec()
	for l: Dictionary in d.landmarks:
		var c := _centre(l)
		var near := false
		for i in range(0, route_pts.size(), 8):
			if Vector2(route_pts[i].x - c.x, route_pts[i].z - c.y).length() < RANGE:
				near = true
				break
		if near:
			_build_one(l)
			built.append(str(l.key))
	print("landmarks: %d built (%s) in %d ms" % [built.size(), ", ".join(built), Time.get_ticks_msec() - t0])


func _centre(l: Dictionary) -> Vector2:
	if l.has("obb"):
		return Vector2(l.obb.c[0], l.obb.c[1])
	return Vector2(l.c[0], l.c[1])


func _h(x: float, z: float) -> float:
	return float(world.elev.height(x, z))


func _build_one(l: Dictionary) -> void:
	_st = SurfaceTool.new()
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var kind := str(l.kind)
	var p: Dictionary = l.get("p", {})
	var c := _centre(l)
	var ang := float(l.obb.ang) if l.has("obb") else atan2(float(l.axis[1]), float(l.axis[0]))
	var L := float(l.obb.len) if l.has("obb") else 0.0
	var W := float(l.obb.wid) if l.has("obb") else 0.0
	# Ground: the lowest terrain point under the footprint (walls go a bit below it).
	var y0 := _h(c.x, c.y)
	if l.has("pts"):
		for q: Array in l.pts:
			y0 = minf(y0, _h(q[0], q[1]))
	_xf = Transform3D(Basis(Vector3.UP, -ang), Vector3(c.x, y0, c.y))
	var inv := _xf.affine_inverse()
	_ground = func(x: float, z: float) -> float:
		var wp := _xf * Vector3(x, 0, z)
		return _h(wp.x, wp.z) - y0
	# Which local side the front looks to: +X / -X (an end) or +Z / -Z (a long side).
	var face := Vector3.ZERO
	if l.has("face") and l.face != null:
		face = inv.basis * Vector3(l.face[0], 0, l.face[1])
	var back := Vector3.ZERO
	if l.has("back") and l.back != null:
		back = inv.basis * Vector3(l.back[0], 0, l.back[1])
	match kind:
		"basilica":
			_basilica(L, W, signf(face.z) if face.z != 0.0 else -1.0)
		"tower":
			_tower(minf(L, W), float(p.get("h", 30)), str(p.get("style", "merlons")))
		"capitaniato":
			_capitaniato(L, W, face)
		"columns":
			_columns(float(l.across))
		"cathedral":
			_cathedral(L, W, signf(face.x) if face.x != 0.0 else 1.0)
		"berico":
			_berico(L, W, face)
		"church":
			_church(L, W, signf(face.x) if face.x != 0.0 else 1.0, signf(face.z), p)
		"gate":
			_gate(L, W, float(p.get("h", 12)), face)
		"arch":
			_arch(L, W, float(p.get("h", 11)))
		"castle":
			var local: Array[Vector2] = []
			for q: Array in l.pts:
				var lp := inv * Vector3(q[0], 0, q[1])
				local.append(Vector2(lp.x, lp.z))
			_castle(local, float(p.get("wall", 9)), float(p.get("keep", 24)))
	_st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "Landmark_" + str(l.key)
	mi.mesh = _st.commit()
	mi.material_override = _mat
	mi.transform = _xf
	mi.visibility_range_end = 3000.0
	add_child(mi)


# --------------------------------------------------------------------------------------
# Primitives (local frame; flat shaded: no shared vertices)
# --------------------------------------------------------------------------------------

func _tri(a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	_st.set_color(col)
	_st.add_vertex(a)
	_st.add_vertex(b)
	_st.add_vertex(c)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	_tri(a, b, c, col)
	_tri(a, c, d, col)


## Axis-aligned box from min corner to max corner (optionally rotated by yaw about its centre).
func _box(mn: Vector3, mx: Vector3, col: Color, yaw := 0.0, top := Color(0, 0, 0, 0)) -> void:
	var c := (mn + mx) * 0.5
	var e := (mx - mn) * 0.5
	var b := Basis(Vector3.UP, yaw)
	var v := []
	for k in 8:
		var s := Vector3(-1 if k & 1 == 0 else 1, -1 if k & 2 == 0 else 1, -1 if k & 4 == 0 else 1)
		v.append(c + b * (e * s))
	var tc := col if top.a == 0.0 else top
	# faces wound counter-clockwise seen from outside
	_quad(v[0], v[1], v[3], v[2], col.darkened(0.35))   # bottom (y-)
	_quad(v[4], v[6], v[7], v[5], tc)                    # top (y+)
	_quad(v[0], v[4], v[5], v[1], col)                   # z-
	_quad(v[2], v[3], v[7], v[6], col)                   # z+
	_quad(v[0], v[2], v[6], v[4], col)                   # x-
	_quad(v[1], v[5], v[7], v[3], col)                   # x+


## Collider box in the current landmark frame.
func _collide(mn: Vector3, mx: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = mx - mn
	cs.shape = bs
	cs.transform = _xf * Transform3D(Basis(), (mn + mx) * 0.5)
	_solid.add_child(cs)


func _cyl(base: Vector3, r: float, h: float, col: Color, sides := 10, r_top := -1.0) -> void:
	var rt := r if r_top < 0.0 else r_top
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var p0 := Vector3(cos(a0), 0, sin(a0))
		var p1 := Vector3(cos(a1), 0, sin(a1))
		_quad(base + p0 * r, base + p0 * rt + Vector3.UP * h, base + p1 * rt + Vector3.UP * h, base + p1 * r, col)
		if rt > 0.0:
			_tri(base + Vector3.UP * h, base + p1 * rt + Vector3.UP * h, base + p0 * rt + Vector3.UP * h, col)


## Dome (half ellipsoid) of radius r and height h on base, with `ribs` darker meridians.
func _dome(base: Vector3, r: float, h: float, col: Color, sides := 16, rings := 6, ribs := 0) -> void:
	for j in rings:
		var t0 := PI * 0.5 * j / rings
		var t1 := PI * 0.5 * (j + 1) / rings
		for i in sides:
			var a0 := TAU * i / sides
			var a1 := TAU * (i + 1) / sides
			var c := col if ribs == 0 or i % maxi(sides / ribs, 1) != 0 else col.darkened(0.25)
			var q := func(a: float, t: float) -> Vector3:
				return base + Vector3(cos(a) * cos(t) * r, sin(t) * h, sin(a) * cos(t) * r)
			_quad(q.call(a0, t0), q.call(a0, t1), q.call(a1, t1), q.call(a1, t0), c)


## Pyramid / cone roof.
func _spire(base: Vector3, r: float, h: float, col: Color, sides := 4, rot := PI / 4.0) -> void:
	var tip := base + Vector3.UP * h
	for i in sides:
		var a0 := TAU * i / sides + rot
		var a1 := TAU * (i + 1) / sides + rot
		_tri(base + Vector3(cos(a0), 0, sin(a0)) * r, tip, base + Vector3(cos(a1), 0, sin(a1)) * r, col)


## Gabled roof over the box [x0..x1] x [z0..z1] at eave height y, ridge along X.
func _gable(x0: float, x1: float, z0: float, z1: float, y: float, rise: float, col: Color, end_col := Color(0, 0, 0, 0)) -> void:
	var zm := (z0 + z1) * 0.5
	var r0 := Vector3(x0, y + rise, zm)
	var r1 := Vector3(x1, y + rise, zm)
	_quad(Vector3(x0, y, z0), r0, r1, Vector3(x1, y, z0), col)
	_quad(Vector3(x1, y, z1), r1, r0, Vector3(x0, y, z1), col)
	var ec := end_col if end_col.a > 0.0 else col.darkened(0.1)
	_tri(Vector3(x0, y, z1), r0, Vector3(x0, y, z0), ec)
	_tri(Vector3(x1, y, z0), r1, Vector3(x1, y, z1), ec)


## A wall panel with an arched opening, in the plane x = const facing +X (s = +1) or -X;
## spans z0..z1, y0..y1; the opening is centred, width ow, springs at ys (round top).
## Solid parts in `col`, the opening is a dark recess `depth` behind the face.
func _arched_panel_x(x: float, s: float, z0: float, z1: float, y0: float, y1: float, ow: float, ys: float, col: Color, depth := 1.2) -> void:
	var zc := (z0 + z1) * 0.5
	var r := ow * 0.5
	var t := 0.5    # panel thickness
	var xb := x - s * t
	# side piers
	_box(Vector3(minf(x, xb), y0, z0), Vector3(maxf(x, xb), y1, zc - r), col)
	_box(Vector3(minf(x, xb), y0, zc + r), Vector3(maxf(x, xb), y1, z1), col)
	# above the arch: stepped spandrels approximating the semicircle
	var n := 6
	for k in n:
		var za := zc - r + ow * k / n
		var zb := zc - r + ow * (k + 1) / n
		var zm := (za + zb) * 0.5 - zc
		var yt := ys + sqrt(maxf(r * r - zm * zm, 0.0))
		_box(Vector3(minf(x, xb), yt, za), Vector3(maxf(x, xb), y1, zb), col)
	# dark recess behind the opening
	var xr := x - s * depth
	_quad(Vector3(xr, y0, zc - r), Vector3(xr, y0, zc + r), Vector3(xr, ys + r, zc + r), Vector3(xr, ys + r, zc - r), DARK)


## Same, in the plane z = const facing +Z (s = +1) or -Z; spans x0..x1.
func _arched_panel_z(z: float, s: float, x0: float, x1: float, y0: float, y1: float, ow: float, ys: float, col: Color, depth := 1.2) -> void:
	var xc := (x0 + x1) * 0.5
	var r := ow * 0.5
	var t := 0.5
	var zb := z - s * t
	_box(Vector3(x0, y0, minf(z, zb)), Vector3(xc - r, y1, maxf(z, zb)), col)
	_box(Vector3(xc + r, y0, minf(z, zb)), Vector3(x1, y1, maxf(z, zb)), col)
	var n := 6
	for k in n:
		var xa := xc - r + ow * k / n
		var xb2 := xc - r + ow * (k + 1) / n
		var xm := (xa + xb2) * 0.5 - xc
		var yt := ys + sqrt(maxf(r * r - xm * xm, 0.0))
		_box(Vector3(xa, yt, minf(z, zb)), Vector3(xb2, y1, maxf(z, zb)), col)
	var zr := z - s * depth
	if s > 0.0:
		_quad(Vector3(xc + r, y0, zr), Vector3(xc - r, y0, zr), Vector3(xc - r, ys + r, zr), Vector3(xc + r, ys + r, zr), DARK)
	else:
		_quad(Vector3(xc - r, y0, zr), Vector3(xc + r, y0, zr), Vector3(xc + r, ys + r, zr), Vector3(xc - r, ys + r, zr), DARK)


## Dark window (flat, slightly in front of a wall plane z = const facing s).
func _window_z(z: float, s: float, x: float, y: float, w: float, h: float, frame := Color(0, 0, 0, 0)) -> void:
	var zz := z + s * 0.03
	if frame.a > 0.0:
		var zf := z + s * 0.02
		var fw := 0.25
		if s > 0.0:
			_quad(Vector3(x - w * 0.5 - fw, y - fw, zf), Vector3(x + w * 0.5 + fw, y - fw, zf), Vector3(x + w * 0.5 + fw, y + h + fw, zf), Vector3(x - w * 0.5 - fw, y + h + fw, zf), frame)
		else:
			_quad(Vector3(x + w * 0.5 + fw, y - fw, zf), Vector3(x - w * 0.5 - fw, y - fw, zf), Vector3(x - w * 0.5 - fw, y + h + fw, zf), Vector3(x + w * 0.5 + fw, y + h + fw, zf), frame)
	if s > 0.0:
		_quad(Vector3(x - w * 0.5, y, zz), Vector3(x + w * 0.5, y, zz), Vector3(x + w * 0.5, y + h, zz), Vector3(x - w * 0.5, y + h, zz), DARK)
	else:
		_quad(Vector3(x + w * 0.5, y, zz), Vector3(x - w * 0.5, y, zz), Vector3(x - w * 0.5, y + h, zz), Vector3(x + w * 0.5, y + h, zz), DARK)


func _window_x(x: float, s: float, z: float, y: float, w: float, h: float) -> void:
	var xx := x + s * 0.03
	if s > 0.0:
		_quad(Vector3(xx, y, z + w * 0.5), Vector3(xx, y, z - w * 0.5), Vector3(xx, y + h, z - w * 0.5), Vector3(xx, y + h, z + w * 0.5), DARK)
	else:
		_quad(Vector3(xx, y, z - w * 0.5), Vector3(xx, y, z + w * 0.5), Vector3(xx, y + h, z + w * 0.5), Vector3(xx, y + h, z - w * 0.5), DARK)


## Merlons along a segment a-b (local, at height y): Ghibelline swallowtails approximated by
## two prongs each.
func _merlons(a: Vector3, b: Vector3, y: float, col: Color, size := 0.9, swallow := true) -> void:
	var d := Vector3(b.x - a.x, 0, b.z - a.z)
	var L := d.length()
	if L < 0.5:
		return
	var dir := d / L
	var yaw := atan2(-dir.z, dir.x)
	var n := int(L / (size * 2.0))
	for k in n:
		var c := a + dir * (size * (2.0 * k + 1.0))
		c.y = y
		if swallow:
			for side: float in [-1.0, 1.0]:
				var pc := c + dir * side * size * 0.28
				_box(pc - Vector3(size * 0.22, 0, 0.35), pc + Vector3(size * 0.22, size * 1.25, 0.35), col, yaw)
			_box(c - Vector3(size * 0.5, 0, 0.35), c + Vector3(size * 0.5, size * 0.75, 0.35), col, yaw)
		else:
			_box(c - Vector3(size * 0.5, 0, 0.35), c + Vector3(size * 0.5, size, 0.35), col, yaw)


func _statue(base: Vector3, h: float, col := STONE_D) -> void:
	_box(base + Vector3(-0.3, 0, -0.3), base + Vector3(0.3, h * 0.12, 0.3), col)
	_cyl(base + Vector3.UP * h * 0.12, 0.22, h * 0.62, col, 6, 0.18)
	_dome(base + Vector3.UP * h * 0.74, 0.17, h * 0.26, col, 6, 2)


# --------------------------------------------------------------------------------------
# Basilica Palladiana: two tiers of serliane (Doric below, Ionic above) wrapping the old
# Palazzo della Ragione on the piazza and the two ends, balustrade with statues, and the
# green copper keel roof (an upturned ship's hull).
# --------------------------------------------------------------------------------------

func _basilica(L: float, W: float, fs: float) -> void:
	var d := 5.6                     # loggia depth
	var T1 := [0.0, 10.4]            # Doric order
	var E1 := 1.6                    # entablature
	var T2 := [12.0, 21.0]           # Ionic order
	var E2 := 1.5
	var BAL := 22.5                  # balustrade base
	var top := 23.7
	var hall_top := 26.0
	var hx := L * 0.5
	var hz := W * 0.5
	# Core hall (old palace, pinkish) and its dark faces behind the loggia.
	_box(Vector3(-hx + d, -2.0, -hz + d), Vector3(hx - d, hall_top, hz - d), PINK)
	_collide(Vector3(-hx, 0, -hz), Vector3(hx, hall_top, hz))
	# Loggia floors and ceilings (shade).
	for y: float in [T1[1], T2[1]]:
		_box(Vector3(-hx, y - 0.2, -hz), Vector3(hx, y + E1 * 0.4, hz), SHADE)
	# Sides with the loggia: the piazza side (fs), both ends. The back gets plain walls.
	var sides := [["z", fs], ["x", 1.0], ["x", -1.0]]
	for sd: Array in sides:
		var axis: String = sd[0]
		var s: float = sd[1]
		var span := L if axis == "z" else W
		var n := 9 if axis == "z" else 5
		var bw := span / n
		for tier in 2:
			var y0: float = [T1[0], T2[0]][tier]
			var y1: float = [T1[1], T2[1]][tier]
			var ow := bw * 0.5
			var ys := y0 + (y1 - y0) * 0.55
			for k in n:
				var a0 := -span * 0.5 + bw * k
				var a1 := a0 + bw
				# serliana: big arch in the middle, two small square openings on its sides
				var pier := bw * 0.12
				var side_w := (bw - 2.0 * pier - ow) * 0.5
				if axis == "z":
					var z := s * hz
					_arched_panel_z(z, s, a0 + pier + side_w, a1 - pier - side_w, y0, y1, ow, ys, STONE, d - 0.4)
					for e in 2:   # side openings: lintel above, recess behind, little columns
						var xa := a0 + pier if e == 0 else a1 - pier - side_w
						_box(Vector3(xa, ys, minf(z, z - s * 0.5)), Vector3(xa + side_w, y1, maxf(z, z - s * 0.5)), STONE)
						_cyl(Vector3(xa + (side_w if e == 0 else 0.0), y0, z - s * 0.35), 0.22, ys - y0, STONE_D, 8)
					_box(Vector3(a0, y0, minf(z, z - s * 0.6)), Vector3(a0 + pier, y1, maxf(z, z - s * 0.6)), STONE)
					_box(Vector3(a1 - pier, y0, minf(z, z - s * 0.6)), Vector3(a1, y1, maxf(z, z - s * 0.6)), STONE)
					# engaged column on the bay edge
					_cyl(Vector3(a0, y0, z + s * 0.15), 0.62, y1 - y0, STONE, 10)
					if k == n - 1:
						_cyl(Vector3(a1, y0, z + s * 0.15), 0.62, y1 - y0, STONE, 10)
				else:
					var x := s * hx
					_arched_panel_x(x, s, a0 + pier + side_w, a1 - pier - side_w, y0, y1, ow, ys, STONE, d - 0.4)
					for e in 2:
						var za := a0 + pier if e == 0 else a1 - pier - side_w
						_box(Vector3(minf(x, x - s * 0.5), ys, za), Vector3(maxf(x, x - s * 0.5), y1, za + side_w), STONE)
						_cyl(Vector3(x - s * 0.35, y0, za + (side_w if e == 0 else 0.0)), 0.22, ys - y0, STONE_D, 8)
					_box(Vector3(minf(x, x - s * 0.6), y0, a0), Vector3(maxf(x, x - s * 0.6), y1, a0 + pier), STONE)
					_box(Vector3(minf(x, x - s * 0.6), y0, a1 - pier), Vector3(maxf(x, x - s * 0.6), y1, a1), STONE)
					_cyl(Vector3(x + s * 0.15, y0, a0), 0.62, y1 - y0, STONE, 10)
					if k == n - 1:
						_cyl(Vector3(x + s * 0.15, y0, a1), 0.62, y1 - y0, STONE, 10)
	# Entablatures, balustrade and statues all round (the back too: it is one block).
	for band: Array in [[T1[1], T1[1] + E1], [T2[1], T2[1] + E2], [BAL, top]]:
		_box(Vector3(-hx - 0.4, band[0], -hz - 0.4), Vector3(hx + 0.4, band[1], hz + 0.4), STONE_D if band[0] == BAL else STONE)
	_box(Vector3(-hx, T2[1] + E2, -hz), Vector3(hx, BAL, hz), STONE)
	for k in 10:
		var x := -hx + L * k / 9.0
		_statue(Vector3(x, top, fs * (hz + 0.1)), 2.4)
	for k in 6:
		var z := -hz + W * k / 5.0
		_statue(Vector3(hx + 0.1, top, z), 2.4)
		_statue(Vector3(-hx - 0.1, top, z), 2.4)
	# Back (Piazza delle Erbe): the old palace wall down to the ground, shop arches.
	var zb := -fs * hz
	_box(Vector3(-hx, -2.0, minf(zb, zb + fs * d)), Vector3(hx, T2[1] + E2, maxf(zb, zb + fs * d)), PINK.darkened(0.05))
	for k in 12:
		var x := -hx + L * (k + 0.5) / 12.0
		_window_z(zb, -fs, x, 0.0, 3.2, 4.2)
		_window_z(zb, -fs, x, 13.5, 1.6, 4.0, STONE)
	# Keel roof: a pointed-elliptic barrel over the hall, rounded (hipped) at both ends.
	var rx := hx - d + 0.6
	var rz := hz - d + 0.6
	var H := 17.0
	var nu := 14
	var nv := 24
	var cap := rz * 0.9
	var prof := func(i: int, j: int) -> Vector3:
		var t := float(i) / nu                       # across 0..1
		var a := PI * t
		var xf := lerpf(-rx, rx, float(j) / nv)
		var e := clampf((absf(xf) - (rx - cap)) / cap, 0.0, 1.0)
		var k := sqrt(maxf(1.0 - e * e, 0.0))      # rounded ends
		var y := hall_top + H * pow(sin(a), 0.8) * k
		var z := -cos(a) * rz * (0.25 + 0.75 * k)
		return Vector3(xf, y, z)
	for j in nv:
		for i in nu:
			var c := COPPER if (j % 2) != 0 else COPPER.darkened(0.22)   # copper seams
			_quad(prof.call(i, j), prof.call(i + 1, j), prof.call(i + 1, j + 1), prof.call(i, j + 1), c)
	# end closures of the roof down to the hall top
	for j: int in [0, nv]:
		var c0 := Vector3(lerpf(-rx, rx, float(j) / nv), hall_top, 0)
		for i in nu:
			if j == 0:
				_tri(c0, prof.call(i + 1, j), prof.call(i, j), COPPER.darkened(0.15))
			else:
				_tri(c0, prof.call(i, j), prof.call(i + 1, j), COPPER.darkened(0.15))


# --------------------------------------------------------------------------------------
# Towers
# --------------------------------------------------------------------------------------

func _tower(w: float, h: float, style: String) -> void:
	var r := w * 0.5
	var col := BRICK
	match style:
		"bissara":
			# Torre Bissara (82 m): brick shaft, white stone belfry with three arches a side,
			# a smaller white stage, a little dome and a lantern.
			var shaft := h * 0.72
			_box(Vector3(-r, -2, -r), Vector3(r, shaft, r), BRICK)
			_collide(Vector3(-r, 0, -r), Vector3(r, shaft, r))
			for y: float in [shaft * 0.35, shaft * 0.7]:   # string courses
				_box(Vector3(-r - 0.12, y, -r - 0.12), Vector3(r + 0.12, y + 0.35, r + 0.12), BRICK_D)
			# clock faces
			for s: float in [-1.0, 1.0]:
				_box(Vector3(-1.6, shaft - 9.0, s * (r + 0.05) - 0.05), Vector3(1.6, shaft - 5.8, s * (r + 0.05) + 0.05), STONE)
				_box(Vector3(s * (r + 0.05) - 0.05, shaft - 9.0, -1.6), Vector3(s * (r + 0.05) + 0.05, shaft - 5.8, 1.6), STONE)
			_box(Vector3(-r - 0.4, shaft, -r - 0.4), Vector3(r + 0.4, shaft + 0.8, r + 0.4), STONE)
			var b0 := shaft + 0.8
			var b1 := b0 + h * 0.12
			for s: float in [-1.0, 1.0]:
				_arched_panel_z(s * r, s, -r, r, b0, b1, w * 0.42, b0 + (b1 - b0) * 0.45, STONE, 1.0)
				_arched_panel_x(s * r, s, -r, r, b0, b1, w * 0.42, b0 + (b1 - b0) * 0.45, STONE, 1.0)
			_box(Vector3(-r - 0.4, b1, -r - 0.4), Vector3(r + 0.4, b1 + 0.9, r + 0.4), STONE)
			_merlons(Vector3(-r, 0, -r), Vector3(r, 0, -r), b1 + 0.9, STONE, 0.6, false)
			_merlons(Vector3(r, 0, r), Vector3(-r, 0, r), b1 + 0.9, STONE, 0.6, false)
			var u0 := b1 + 0.9
			var u1 := u0 + h * 0.07
			_box(Vector3(-r * 0.62, u0, -r * 0.62), Vector3(r * 0.62, u1, r * 0.62), STONE)
			for s: float in [-1.0, 1.0]:
				_window_z(s * r * 0.62, s, 0.0, u0 + 1.0, w * 0.25, (u1 - u0) * 0.6)
				_window_x(s * r * 0.62, s, 0.0, u0 + 1.0, w * 0.25, (u1 - u0) * 0.6)
			_dome(Vector3(0, u1, 0), r * 0.62, h - u1 - 2.5, LEAD, 8, 4)
			_cyl(Vector3(0, h - 2.6, 0), 0.35, 1.6, STONE, 6)
			_statue(Vector3(0, h - 1.0, 0), 1.6, STONE)
		"scaliger":
			# Torre di Porta Castello: tall brick tower, corbelled top, Ghibelline merlons.
			_box(Vector3(-r, -2, -r), Vector3(r, h - 4.0, r), BRICK)
			_collide(Vector3(-r, 0, -r), Vector3(r, h, r))
			for k in 4:
				_window_z(r, 1.0, 0.0, 6.0 + k * 7.0, 0.6, 1.6)
				_window_z(-r, -1.0, 0.0, 9.0 + k * 7.0, 0.6, 1.6)
			_box(Vector3(-r - 0.6, h - 4.0, -r - 0.6), Vector3(r + 0.6, h - 2.4, r + 0.6), BRICK_D)
			var rr := r + 0.4
			for s: float in [-1.0, 1.0]:
				_merlons(Vector3(-rr, 0, s * rr), Vector3(rr, 0, s * rr), h - 2.4, BRICK, 0.95)
				_merlons(Vector3(s * rr, 0, -rr), Vector3(s * rr, 0, rr), h - 2.4, BRICK, 0.95)
		_:
			# plain medieval tower with merlons (Torre del Girone)
			_box(Vector3(-r, -2, -r), Vector3(r, h, r), col)
			_collide(Vector3(-r, 0, -r), Vector3(r, h, r))
			for k in 3:
				_window_z(r, 1.0, 0.0, 5.0 + k * 8.0, 0.7, 1.8)
				_window_x(-r, -1.0, 0.0, 7.0 + k * 8.0, 0.7, 1.8)
			_box(Vector3(-r - 0.3, h, -r - 0.3), Vector3(r + 0.3, h + 0.6, r + 0.3), BRICK_D)
			for s: float in [-1.0, 1.0]:
				_merlons(Vector3(-r, 0, s * r), Vector3(r, 0, s * r), h + 0.6, col, 0.85)
				_merlons(Vector3(s * r, 0, -r), Vector3(s * r, 0, r), h + 0.6, col, 0.85)


# --------------------------------------------------------------------------------------
# Loggia del Capitaniato: three bays (Palladio left it unfinished), giant engaged columns
# through two floors, red brick with white stucco, ground arches, balcony, attic.
# --------------------------------------------------------------------------------------

func _capitaniato(L: float, W: float, face: Vector3) -> void:
	# Put the facade on the side that faces the Basilica.
	var along_x := absf(face.z) >= absf(face.x)
	var fl := L if along_x else W        # facade length
	var dp := W if along_x else L        # depth
	var s := signf(face.z if along_x else face.x)
	if s == 0.0:
		s = 1.0
	var yaw := 0.0 if along_x else -PI * 0.5
	var b := Basis(Vector3.UP, yaw)
	var H := 21.5
	var hx := fl * 0.5
	var hz := dp * 0.5
	var P := func(x: float, y: float, z: float) -> Vector3:
		return b * Vector3(x, y, z * s)
	# block
	var c0: Vector3 = P.call(-hx, -2.0, -hz)
	var c1: Vector3 = P.call(hx, H, hz)
	_box(c0.min(c1), c0.max(c1), BRICK)
	_collide(c0.min(c1), c0.max(c1))
	var bw := fl / 3.0
	# ground floor arches (open loggia) on the facade
	for k in 3:
		var x0 := -hx + bw * k + 1.0
		var x1 := x0 + bw - 2.0
		var xc := (x0 + x1) * 0.5
		var r := (x1 - x0) * 0.32
		var zf := hz + 0.02
		var p0: Vector3 = P.call(xc - r, 0.0, zf)
		var p1: Vector3 = P.call(xc + r, 0.0, zf)
		var p2: Vector3 = P.call(xc + r, 7.0, zf)
		var p3: Vector3 = P.call(xc - r, 7.0, zf)
		_quad(p0, p1, p2, p3, DARK)
		# arch top as a dark fan
		var cc: Vector3 = P.call(xc, 7.0, zf)
		for i in 6:
			var a0 := PI * i / 6.0
			var a1 := PI * (i + 1) / 6.0
			var q0: Vector3 = P.call(xc + cos(a0) * r, 7.0 + sin(a0) * r, zf)
			var q1: Vector3 = P.call(xc + cos(a1) * r, 7.0 + sin(a1) * r, zf)
			_tri(cc, q1, q0, DARK)
		# upper windows with white frames (first and second floor)
		for y: float in [10.0, 15.2]:
			var w0: Vector3 = P.call(xc - 1.0, y, zf + 0.03)
			var w1: Vector3 = P.call(xc + 1.0, y, zf + 0.03)
			var w2: Vector3 = P.call(xc + 1.0, y + 3.0, zf + 0.03)
			var w3: Vector3 = P.call(xc - 1.0, y + 3.0, zf + 0.03)
			var f0: Vector3 = P.call(xc - 1.4, y - 0.4, zf + 0.02)
			var f1: Vector3 = P.call(xc + 1.4, y - 0.4, zf + 0.02)
			var f2: Vector3 = P.call(xc + 1.4, y + 3.6, zf + 0.02)
			var f3: Vector3 = P.call(xc - 1.4, y + 3.6, zf + 0.02)
			if s * (1.0 if along_x else -1.0) > 0.0:
				_quad(f0, f1, f2, f3, STUCCO.lightened(0.3))
				_quad(w0, w1, w2, w3, DARK)
			else:
				_quad(f1, f0, f3, f2, STUCCO.lightened(0.3))
				_quad(w1, w0, w3, w2, DARK)
	# four giant engaged Composite columns (white) on tall plinths
	for k in 4:
		var x := -hx + bw * k
		x = clampf(x, -hx + 0.9, hx - 0.9)
		var base: Vector3 = P.call(x, 0.0, hz + 0.5)
		_box(base + Vector3(-1.0, 0, -1.0), base + Vector3(1.0, 1.8, 1.0), STONE)
		_cyl(base + Vector3.UP * 1.8, 0.85, 14.8, STONE, 12, 0.75)
		_box(base + Vector3(-1.05, 16.6, -1.05), base + Vector3(1.05, 17.6, 1.05), STONE)
	# balcony between the columns at the first floor
	var bl0: Vector3 = P.call(-hx + 1.0, 8.6, hz)
	var bl1: Vector3 = P.call(hx - 1.0, 9.6, hz + 1.4)
	_box(bl0.min(bl1), bl0.max(bl1), STONE)
	var bb0: Vector3 = P.call(-hx + 1.0, 9.6, hz + 1.2)
	var bb1: Vector3 = P.call(hx - 1.0, 10.6, hz + 1.4)
	_box(bb0.min(bb1), bb0.max(bb1), STONE_D)
	# entablature + attic balustrade
	var e0: Vector3 = P.call(-hx - 0.3, 17.6, -hz - 0.3)
	var e1: Vector3 = P.call(hx + 0.3, 19.0, hz + 0.6)
	_box(e0.min(e1), e0.max(e1), STONE)
	var a0: Vector3 = P.call(-hx, H, -hz)
	var a1: Vector3 = P.call(hx, H + 1.0, hz + 0.2)
	_box(a0.min(a1), a0.max(a1), STONE_D)
	var r0: Vector3 = P.call(-hx + 0.5, H, -hz + 0.5)
	var r1: Vector3 = P.call(hx - 0.5, H + 0.4, hz - 0.5)
	_box(r0.min(r1), r0.max(r1), TILE)


# --------------------------------------------------------------------------------------
# The two columns at the east end of Piazza dei Signori: the Lion of Saint Mark and the
# Redeemer (Colonne di Piazza dei Signori).
# --------------------------------------------------------------------------------------

func _columns(across: float) -> void:
	var gap := clampf(across * 0.22, 6.0, 11.0)
	for k in 2:
		var z := (-0.5 + k) * gap
		var base := Vector3(0, 0, z)
		_box(base + Vector3(-1.3, -1.0, -1.3), base + Vector3(1.3, 0.6, 1.3), STONE_D)
		_box(base + Vector3(-1.0, 0.6, -1.0), base + Vector3(1.0, 2.6, 1.0), STONE)
		_cyl(base + Vector3.UP * 2.6, 0.48, 9.0, STONE, 12, 0.42)
		_box(base + Vector3(-0.75, 11.6, -0.75), base + Vector3(0.75, 12.3, 0.75), STONE)
		_collide(base + Vector3(-1.3, 0, -1.3), base + Vector3(1.3, 3.0, 1.3))
		var top := base + Vector3.UP * 12.3
		if k == 0:
			# winged lion: body, head, wings, tail
			_box(top + Vector3(-0.9, 0.0, -0.32), top + Vector3(0.9, 0.75, 0.32), STONE_D)
			_box(top + Vector3(0.55, 0.55, -0.28), top + Vector3(1.1, 1.25, 0.28), STONE_D)
			for s: float in [-1.0, 1.0]:
				_box(top + Vector3(-0.6, 0.6, s * 0.3), top + Vector3(0.35, 1.6, s * 0.38), STONE_D, 0.0)
			_box(top + Vector3(-1.2, 0.5, -0.08), top + Vector3(-0.85, 0.65, 0.08), STONE_D)
		else:
			_statue(top, 2.6, STONE_D)


# --------------------------------------------------------------------------------------
# Cattedrale di Vicenza: one wide Gothic nave with side chapels, the white and pink marble
# facade, and Palladio's dome over the apse.
# --------------------------------------------------------------------------------------

func _cathedral(L: float, W: float, fx: float) -> void:
	var hx := L * 0.5
	var hz := W * 0.5
	var nw := W * 0.42
	var nh := 22.0
	# chapels (lower, both sides) and the nave
	_box(Vector3(-hx + 4.0, -2, -hz), Vector3(hx - 2.0, 12.0, hz), STUCCO.darkened(0.08))
	_gable(-hx + 4.0, hx - 2.0, -hz, -nw * 0.5, 12.0, 0.0, TILE)
	_box(Vector3(-hx + 4.0, 12.0, -hz), Vector3(hx - 2.0, 12.6, hz), TILE)
	_box(Vector3(-hx, -2, -nw * 0.5), Vector3(hx, nh, nw * 0.5), STUCCO)
	_gable(-hx, hx, -nw * 0.5 - 0.5, nw * 0.5 + 0.5, nh, 6.0, TILE)
	_collide(Vector3(-hx, 0, -hz), Vector3(hx, nh, hz))
	# facade at the fx end: horizontal bands of white and pink marble, pointed gable, pinnacles
	var xf := fx * (hx + 0.4)
	var x0 := minf(xf, xf - fx * 1.2)
	var x1 := maxf(xf, xf - fx * 1.2)
	var bands := 10
	for k in bands:
		var y0 := nh * k / bands
		_box(Vector3(x0, y0 - (2.0 if k == 0 else 0.0), -nw * 0.5 - 1.5), Vector3(x1, y0 + nh / bands, nw * 0.5 + 1.5), STONE if k % 2 == 0 else PINK)
	for i in 4:   # gable steps
		var z := (nw * 0.5 + 1.5) * (1.0 - (i + 1) / 4.5)
		_box(Vector3(x0, nh + i * 1.6, -z), Vector3(x1, nh + (i + 1) * 1.6, z), STONE if i % 2 == 0 else PINK)
	for z: float in [-nw * 0.5 - 1.5, -nw * 0.17, nw * 0.17, nw * 0.5 + 1.5]:
		_cyl(Vector3(xf, 0, z), 0.5, nh + 2.0, STONE, 6)
		_spire(Vector3(xf, nh + 2.0, z), 0.6, 3.5, STONE, 4)
	_window_x(xf, fx, 0.0, 0.0, 3.4, 6.5)
	_window_x(xf, fx, 0.0, 12.0, 2.2, 5.5)
	# Palladio's dome over the apse at the other end: octagonal drum, ribbed dome, lantern
	var dx := -fx * (hx - nw * 0.55)
	var dr := nw * 0.55
	_cyl(Vector3(dx, nh - 2.0, 0), dr, 7.0, STUCCO, 8)
	_dome(Vector3(dx, nh + 5.0, 0), dr, 12.0, LEAD, 16, 6, 8)
	_cyl(Vector3(dx, nh + 17.0, 0), 1.4, 3.0, STONE, 8)
	_spire(Vector3(dx, nh + 20.0, 0), 1.6, 2.5, LEAD, 8, 0.0)


# --------------------------------------------------------------------------------------
# Santuario di Monte Berico: white Baroque church on the hill, Palladian pediments with
# giant columns and statues, central dome with lantern, and the tall campanile.
# --------------------------------------------------------------------------------------

func _berico(L: float, W: float, face: Vector3) -> void:
	var hx := L * 0.5
	var hz := W * 0.5
	var H := 19.0
	_box(Vector3(-hx, -3, -hz), Vector3(hx, H, hz), STONE)
	_collide(Vector3(-hx, 0, -hz), Vector3(hx, H, hz))
	_box(Vector3(-hx - 0.4, H, -hz - 0.4), Vector3(hx + 0.4, H + 1.0, hz + 0.4), STONE_D)
	# pedimented fronts on the long sides and the face end
	for s: float in [-1.0, 1.0]:
		var z := s * (hz + 0.6)
		for k in 4:
			var x := lerpf(-hx * 0.45, hx * 0.45, k / 3.0)
			_cyl(Vector3(x, 0, z), 0.9, H, STONE, 10)
		_box(Vector3(-hx * 0.55, H, minf(z, z - s * 1.5)), Vector3(hx * 0.55, H + 1.2, maxf(z, z - s * 1.5)), STONE)
		# triangular pediment
		var y := H + 1.2
		var a := Vector3(-hx * 0.55, y, z)
		var b := Vector3(hx * 0.55, y, z)
		var tp := Vector3(0, y + 5.0, z)
		_tri(a, tp, b, STONE)
		_gable(-hx * 0.55, hx * 0.55, minf(z, z - s * 6.0), maxf(z, z - s * 6.0), y, 0.0, STONE)
		_quad(a, b, b + Vector3(0, 0, -s * 6.0), a + Vector3(0, 0, -s * 6.0), STONE)
		_gable_slab(a, b, tp, -s * 6.0)
		for x: float in [-hx * 0.55, 0.0, hx * 0.55]:
			_statue(Vector3(x, y + (5.0 if x == 0.0 else 0.0), z), 2.6)
		_window_z(z, s, 0.0, 0.0, 3.2, 7.0)
	# dome on a drum
	var r := minf(hx, hz) * 0.62
	_cyl(Vector3(0, H + 1.0, 0), r, 6.0, STONE, 16)
	_dome(Vector3(0, H + 7.0, 0), r, r * 0.95, LEAD, 20, 7, 10)
	_cyl(Vector3(0, H + 7.0 + r * 0.95, 0), 1.6, 4.0, STONE, 8)
	_dome(Vector3(0, H + 11.0 + r * 0.95, 0), 1.8, 1.8, LEAD, 8, 3)
	_statue(Vector3(0, H + 12.8 + r * 0.95, 0), 2.2)
	# campanile at the back corner (away from the face)
	var bx := -signf(face.x if face.x != 0.0 else 1.0) * (hx + 4.0)
	var bz := hz - 3.0
	_box(Vector3(bx - 3.0, -3, bz - 3.0), Vector3(bx + 3.0, 44.0, bz + 3.0), STONE)
	_collide(Vector3(bx - 3.0, 0, bz - 3.0), Vector3(bx + 3.0, 44.0, bz + 3.0))
	for s: float in [-1.0, 1.0]:
		_arched_panel_z(bz + s * 3.0, s, bx - 3.0, bx + 3.0, 44.0, 51.0, 2.6, 46.5, STONE, 1.0)
		_arched_panel_x(bx + s * 3.0, s, bz - 3.0, bz + 3.0, 44.0, 51.0, 2.6, 46.5, STONE, 1.0)
	_box(Vector3(bx - 3.4, 51.0, bz - 3.4), Vector3(bx + 3.4, 52.0, bz + 3.4), STONE_D)
	_dome(Vector3(bx, 52.0, bz), 2.6, 4.5, LEAD, 8, 4)
	_spire(Vector3(bx, 56.5, bz), 0.5, 4.0, LEAD, 6, 0.0)


## Roof slab behind a pediment (two sloped quads from its edges back by `depth`).
func _gable_slab(a: Vector3, b: Vector3, tp: Vector3, depth: float) -> void:
	var o := Vector3(0, 0, depth)
	_quad(a, tp, tp + o, a + o, LEAD)
	_quad(tp, b, b + o, tp + o, LEAD)


# --------------------------------------------------------------------------------------
# Churches: nave with a gabled roof, the facade on the street end in the church's style,
# campanile at the back corner away from the street.
# --------------------------------------------------------------------------------------

func _church(L: float, W: float, fx: float, fz: float, p: Dictionary) -> void:
	var style := str(p.get("style", "plain"))
	var hx := L * 0.5
	var hz := W * 0.5
	var nh := clampf(L * 0.32, 9.0, 21.0)
	var wall := BRICK if style in ["romanesque", "gothic"] else STUCCO
	_box(Vector3(-hx, -2, -hz), Vector3(hx, nh, hz), wall)
	_gable(-hx - 0.3, hx + 0.3, -hz - 0.5, hz + 0.5, nh, minf(W * 0.3, 7.0), TILE)
	_collide(Vector3(-hx, 0, -hz), Vector3(hx, nh, hz))
	for k in int(L / 6.0):   # side windows
		var x := -hx + 3.0 + k * 6.0
		for s: float in [-1.0, 1.0]:
			_window_z(s * hz, s, x, nh * 0.45, 1.1, nh * 0.35)
	# facade
	var xf := fx * hx
	var gh := minf(W * 0.3, 7.0)
	var fcol := wall if style in ["romanesque", "gothic"] else STONE
	var x0 := minf(xf, xf + fx * 0.8)
	var x1 := maxf(xf, xf + fx * 0.8)
	_box(Vector3(x0, -2, -hz - 0.3), Vector3(x1, nh, hz + 0.3), fcol)
	# facade gable
	var ga := Vector3(xf + fx * 0.8, nh, -hz - 0.3)
	var gb := Vector3(xf + fx * 0.8, nh, hz + 0.3)
	var gt := Vector3(xf + fx * 0.8, nh + gh + 0.6, 0)
	_tri(ga, gt, gb, fcol)
	match style:
		"neoclassic":
			# portico of four columns under a pediment
			for k in 4:
				var z := lerpf(-hz * 0.7, hz * 0.7, k / 3.0)
				_cyl(Vector3(xf + fx * 2.6, 0, z), 0.7, nh * 0.82, STONE, 10)
			_box(Vector3(minf(xf, xf + fx * 3.6), nh * 0.82, -hz * 0.85), Vector3(maxf(xf, xf + fx * 3.6), nh * 0.82 + 1.2, hz * 0.85), STONE)
			var pa := Vector3(xf + fx * 3.6, nh * 0.82 + 1.2, -hz * 0.85)
			var pb := Vector3(xf + fx * 3.6, nh * 0.82 + 1.2, hz * 0.85)
			var pt := Vector3(xf + fx * 3.6, nh * 0.82 + 1.2 + hz * 0.45, 0)
			_tri(pa, pt, pb, STONE)
			_gable(minf(xf, xf + fx * 3.6), maxf(xf, xf + fx * 3.6), -hz * 0.85, hz * 0.85, nh * 0.82 + 1.2, hz * 0.45, TILE)
			_box(Vector3(minf(xf, xf + fx * 4.4), -1.0, -hz * 0.9), Vector3(maxf(xf, xf + fx * 4.4), 0.5, hz * 0.9), STONE_D)
		"romanesque", "gothic":
			# rose window and portal, pinnacles on the corners for the Gothic one
			_box(Vector3(minf(xf + fx * 0.8, xf + fx * 0.85), nh * 0.55, -1.7), Vector3(maxf(xf + fx * 0.8, xf + fx * 0.85), nh * 0.55 + 3.4, 1.7), STONE)
			_window_x(xf + fx * 0.85, fx, 0.0, nh * 0.55 + 0.6, 2.2, 2.2)
			_window_x(xf + fx * 0.8, fx, 0.0, 0.0, 2.6, 4.8)
			if style == "gothic":
				for z: float in [-hz - 0.3, hz + 0.3]:
					_spire(Vector3(xf, nh, z), 0.6, 3.0, STONE, 4)
		_:
			# stucco facade with pilasters and a cornice
			for z: float in [-hz * 0.8, -hz * 0.3, hz * 0.3, hz * 0.8]:
				_box(Vector3(minf(xf + fx * 0.8, xf + fx * 1.1), 0, z - 0.4), Vector3(maxf(xf + fx * 0.8, xf + fx * 1.1), nh, z + 0.4), STONE)
			_box(Vector3(minf(xf + fx * 0.8, xf + fx * 1.2), nh - 0.8, -hz - 0.3), Vector3(maxf(xf + fx * 0.8, xf + fx * 1.2), nh, hz + 0.3), STONE)
			_window_x(xf + fx * 0.8, fx, 0.0, 0.0, 2.2, 4.2)
			_window_x(xf + fx * 0.8, fx, 0.0, nh * 0.6, 1.6, 2.0)
	# dome over the crossing (Duomo di Montecchio)
	if p.get("dome", false):
		var dx := -fx * hx * 0.45
		var r := hz * 0.62
		_cyl(Vector3(dx, nh + 1.0, 0), r, 5.0, STUCCO, 12)
		_dome(Vector3(dx, nh + 6.0, 0), r, r * 0.9, LEAD, 16, 6, 8)
		_cyl(Vector3(dx, nh + 6.0 + r * 0.9, 0), 1.0, 2.6, STONE, 8)
		_spire(Vector3(dx, nh + 8.6 + r * 0.9, 0), 1.1, 2.0, LEAD, 8, 0.0)
	# campanile at the back corner on the far side from the street
	var ch := float(p.get("campanile", 0))
	if ch > 0.0:
		var cw := clampf(ch * 0.11, 3.6, 6.5)
		var cr := cw * 0.5
		var side := -fz if fz != 0.0 else 1.0
		var cx := -fx * (hx - cr)
		var cz := side * (hz + cr + 0.2)
		var ccol := BRICK if style != "neoclassic" else STUCCO
		var b0 := ch * 0.74
		_box(Vector3(cx - cr, -2, cz - cr), Vector3(cx + cr, b0, cz + cr), ccol)
		_collide(Vector3(cx - cr, 0, cz - cr), Vector3(cx + cr, b0, cz + cr))
		_box(Vector3(cx - cr - 0.25, b0, cz - cr - 0.25), Vector3(cx + cr + 0.25, b0 + 0.5, cz + cr + 0.25), STONE)
		var b1 := b0 + ch * 0.12
		for s: float in [-1.0, 1.0]:
			_arched_panel_z(cz + s * cr, s, cx - cr, cx + cr, b0 + 0.5, b1, cw * 0.45, b0 + 0.5 + (b1 - b0) * 0.4, ccol, 0.8)
			_arched_panel_x(cx + s * cr, s, cz - cr, cz + cr, b0 + 0.5, b1, cw * 0.45, b0 + 0.5 + (b1 - b0) * 0.4, ccol, 0.8)
		_box(Vector3(cx - cr - 0.25, b1, cz - cr - 0.25), Vector3(cx + cr + 0.25, b1 + 0.6, cz + cr + 0.25), STONE)
		if style == "neoclassic":
			_dome(Vector3(cx, b1 + 0.6, cz), cr * 0.9, ch - b1 - 0.6, LEAD, 8, 4)
		else:
			_spire(Vector3(cx, b1 + 0.6, cz), cr * 1.05, ch - b1 - 0.6, TILE if style != "gothic" else BRICK_D, 4 if style != "gothic" else 8)


# --------------------------------------------------------------------------------------
# City gates and the Arco delle Scalette
# --------------------------------------------------------------------------------------

func _gate(L: float, W: float, h: float, face: Vector3) -> void:
	# passage runs along the face direction (the road goes through it)
	var through_x := absf(face.x) >= absf(face.z)
	var a := L if through_x else W     # depth along the passage
	var b := W if through_x else L     # width across
	var yaw := 0.0 if through_x else PI * 0.5
	var bs := Basis(Vector3.UP, yaw)
	var pw := clampf(b * 0.45, 3.2, 5.5)
	var ha := a * 0.5
	var hb := b * 0.5
	var P := func(x: float, y: float, z: float) -> Vector3:
		return bs * Vector3(x, y, z)
	for s: float in [-1.0, 1.0]:   # side blocks
		var p0: Vector3 = P.call(-ha, -2.0, s * pw * 0.5)
		var p1: Vector3 = P.call(ha, h, s * hb)
		_box(p0.min(p1), p0.max(p1), BRICK)
	var t0: Vector3 = P.call(-ha, h * 0.62, -pw * 0.5)
	var t1: Vector3 = P.call(ha, h, pw * 0.5)
	_box(t0.min(t1), t0.max(t1), BRICK)
	# arch soffit (dark) and stone archivolts on both faces
	var s0: Vector3 = P.call(-ha, h * 0.62 - 0.05, -pw * 0.5)
	var s1: Vector3 = P.call(ha, h * 0.62, pw * 0.5)
	_box(s0.min(s1), s0.max(s1), SHADE)
	for s: float in [-1.0, 1.0]:
		var q0: Vector3 = P.call(s * ha - 0.3, h * 0.62, -pw * 0.5 - 0.5)
		var q1: Vector3 = P.call(s * ha + 0.3, h * 0.62 + 0.8, pw * 0.5 + 0.5)
		_box(q0.min(q1), q0.max(q1), STONE)
	var m0: Vector3 = P.call(-ha, 0, -hb)
	var m1: Vector3 = P.call(ha, 0, -hb)
	var m2: Vector3 = P.call(ha, 0, hb)
	var m3: Vector3 = P.call(-ha, 0, hb)
	_merlons(m0, m1, h, BRICK, 0.8)
	_merlons(m2, m3, h, BRICK, 0.8)
	_merlons(m1, m2, h, BRICK, 0.8)
	_merlons(m3, m0, h, BRICK, 0.8)


func _arch(L: float, W: float, h: float) -> void:
	var hx := L * 0.5
	var hz := maxf(W, 2.6) * 0.5
	var pw := L * 0.42
	_box(Vector3(-hx, -1, -hz), Vector3(-pw * 0.5, h * 0.72, hz), STONE)
	_box(Vector3(pw * 0.5, -1, -hz), Vector3(hx, h * 0.72, hz), STONE)
	var n := 6
	var r := pw * 0.5
	var ys := h * 0.42
	for k in n:
		var xa := -r + pw * k / n
		var xb := -r + pw * (k + 1) / n
		var xm := (xa + xb) * 0.5
		var yt := ys + sqrt(maxf(r * r - xm * xm, 0.0))
		_box(Vector3(xa, yt, -hz), Vector3(xb, h * 0.72, hz), STONE)
	for s: float in [-1.0, 1.0]:
		for x: float in [-hx + 0.6, hx - 0.6]:
			_cyl(Vector3(x, 0, s * (hz + 0.3)), 0.4, h * 0.66, STONE_D, 8)
	_box(Vector3(-hx - 0.3, h * 0.72, -hz - 0.4), Vector3(hx + 0.3, h * 0.8, hz + 0.4), STONE_D)
	_box(Vector3(-hx, h * 0.8, -hz), Vector3(hx, h, hz), STONE)
	_statue(Vector3(0, h, 0), 2.4)


# --------------------------------------------------------------------------------------
# Castles (Montecchio): crenellated curtain walls following the footprint and the hill,
# corner towers, and the keep.
# --------------------------------------------------------------------------------------

func _castle(pts: Array[Vector2], wall_h: float, keep_h: float) -> void:
	var n := pts.size()
	var cen := Vector2.ZERO
	for q in pts:
		cen += q
	cen /= n
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		var ga: float = _ground.call(a.x, a.y)
		var gb: float = _ground.call(b.x, b.y)
		var top := maxf(ga, gb) + wall_h
		var d := (b - a)
		var L := d.length()
		if L < 0.5:
			continue
		var yaw := atan2(-d.y, d.x)
		var mid := (a + b) * 0.5
		var lo := minf(ga, gb) - 4.0
		_box(Vector3(mid.x - L * 0.5 - 0.6, lo, mid.y - 0.8), Vector3(mid.x + L * 0.5 + 0.6, top, mid.y + 0.8), CASTLE, yaw)
		_merlons(Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y), top, CASTLE, 0.95)
		# corner towers on sharp corners
		var c := pts[(i + 2) % n]
		var turn := absf((b - a).normalized().angle_to((c - b).normalized()))
		if turn > 0.6 and i % 2 == 0:
			var gt: float = _ground.call(b.x, b.y)
			_box(Vector3(b.x - 2.8, gt - 4.0, b.y - 2.8), Vector3(b.x + 2.8, gt + wall_h + 4.0, b.y + 2.8), CASTLE.darkened(0.05))
			for s: float in [-1.0, 1.0]:
				_merlons(Vector3(b.x - 2.8, 0, b.y + s * 2.8), Vector3(b.x + 2.8, 0, b.y + s * 2.8), gt + wall_h + 4.0, CASTLE, 0.8)
				_merlons(Vector3(b.x + s * 2.8, 0, b.y - 2.8), Vector3(b.x + s * 2.8, 0, b.y + 2.8), gt + wall_h + 4.0, CASTLE, 0.8)
	# keep (mastio): square tower inside, near the highest ground of the enclosure
	var best := cen
	var bh: float = _ground.call(cen.x, cen.y)
	for q in pts:
		var c2 := cen.lerp(q, 0.45)
		var gh: float = _ground.call(c2.x, c2.y)
		if gh > bh:
			bh = gh
			best = c2
	var kr := 4.5
	_box(Vector3(best.x - kr, bh - 4.0, best.y - kr), Vector3(best.x + kr, bh + keep_h, best.y + kr), CASTLE)
	for k in 3:
		_window_z(best.y + kr, 1.0, best.x, bh + 6.0 + k * 6.0, 0.6, 1.4)
		_window_x(best.x - kr, -1.0, best.y, bh + 8.0 + k * 6.0, 0.6, 1.4)
	_box(Vector3(best.x - kr - 0.5, bh + keep_h, best.y - kr - 0.5), Vector3(best.x + kr + 0.5, bh + keep_h + 0.8, best.y + kr + 0.5), CASTLE.darkened(0.08))
	for s: float in [-1.0, 1.0]:
		_merlons(Vector3(best.x - kr, 0, best.y + s * kr), Vector3(best.x + kr, 0, best.y + s * kr), bh + keep_h + 0.8, CASTLE, 0.9)
		_merlons(Vector3(best.x + s * kr, 0, best.y - kr), Vector3(best.x + s * kr, 0, best.y + kr), bh + keep_h + 0.8, CASTLE, 0.9)
	# a residential palace along the longest wall, inside
	var li := 0
	var ll := 0.0
	for i in n:
		var l2 := pts[i].distance_to(pts[(i + 1) % n])
		if l2 > ll:
			ll = l2
			li = i
	var pa := pts[li]
	var pb := pts[(li + 1) % n]
	var inward := (cen - (pa + pb) * 0.5).normalized()
	var pm := (pa + pb) * 0.5 + inward * 5.0
	var gp: float = _ground.call(pm.x, pm.y)
	var dir := (pb - pa).normalized()
	var yawp := atan2(-dir.y, dir.x)
	_box(Vector3(pm.x - ll * 0.3, gp - 3.0, pm.y - 3.5), Vector3(pm.x + ll * 0.3, gp + wall_h - 1.0, pm.y + 3.5), CASTLE.lightened(0.05), yawp)
