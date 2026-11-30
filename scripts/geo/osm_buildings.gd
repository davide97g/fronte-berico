extends Node3D
## Extruded OSM buildings in 10 archetypes (doc type 0..9) plus church bell
## towers. Two shared materials (walls: building.gdshader with procedural
## facades; roofs: building_roof.gdshader), all data per vertex, batched into
## CHUNK tiles (one MeshInstance3D with 2 surfaces + one trimesh collider each).
##
## Wall vertex data: COLOR = (wall sRGB, type / 15); UV = (u in window cells,
## v metres above ground); UV2 = (cells on this wall + seed, eave + 1000 * round(10 * floor_h)).
## Roof vertex data: COLOR = (roof sRGB, style / 15: 0 flat gravel, 1 tiles, 2 metal);
## UV = (metres along eave, metres up the slope).
##
## Roofs: small rectangular footprints get gabled/hipped tile roofs with
## eaves; other Italian-ish archetypes get a sloped tiled band (an inset
## "pseudo-hip") when the footprint allows it; offices/industrial/complex
## shapes get flat roofs with a parapet.

const OsmWorld := preload("res://scripts/geo/osm_world.gd")
const Mesh3 := preload("res://scripts/geo/osm_mesh.gd")
const WALL_SHADER := preload("res://shaders/geo/building.gdshader")
const ROOF_SHADER := preload("res://shaders/geo/building_roof.gdshader")

const T_TOWER := 10
## Window cell width (m) per archetype; must match spacing() in building.gdshader.
const SPACING := [3.2, 3.0, 3.6, 2.0, 6.0, 5.0, 3.6, 3.0, 3.4, 3.2, 1.0]
## Default storey height per archetype (0 = single tall storey).
const FLOOR_H := [3.0, 3.0, 3.6, 3.5, 0.0, 0.0, 3.8, 0.0, 3.8, 3.1]

const PALETTE := [
	["#e8c48a", "#efdcb8", "#e9b08a", "#e6bfae", "#f0d27a", "#d9a77a", "#f2e6cf"],
	["#e3b77f", "#e8d2ad", "#d98f6a", "#cf7d5c", "#e7c9a0", "#d8b48c", "#c9a98a", "#efe0c4", "#e6c27a"],
	["#ead9bd", "#e2c49c", "#d6b48e", "#f0e4cc", "#d9c3a5"],
	["#a9b8bf", "#bcc4c4", "#97a8b0", "#c9c4b8"],
	["#a9b0aa", "#9aa7b0", "#b9b3a4", "#c2b49a", "#8f9c94"],
	["#e6dcc4", "#dccbaa", "#d2bc96"],
	["#e5bd6c", "#e0a37a", "#e8d4a8", "#d9b382"],
	["#b9a690", "#a58c74", "#c8bba6", "#9c8f80"],
	["#b56a4c", "#a85d42", "#c9b28a", "#bfa47c"],
	["#e6cfa6", "#dcb98e", "#e9d9bd", "#d4a984", "#e2c08a", "#cfc2ae", "#e8b893", "#d99a73"],
]
const TILES := ["#b5583b", "#a94f36", "#c06a45", "#9e4a35", "#b8613f", "#a85a40"]
const METAL := ["#8e979b", "#a4a9a6", "#7f8a8f", "#9aa39a"]
const GRAVEL := ["#a49d92", "#b2aa9c", "#8f8a84", "#9b958a"]
const PITCH := 0.5          ## tile roof pitch (rad, ~29°)
const OVERHANG := 0.45

var world: OsmWorld
var wall_mat: ShaderMaterial
var roof_mat: ShaderMaterial
var _chunks := {}
var stats := {"built": 0, "skipped": 0, "pitched": 0, "band": 0, "flat": 0, "towers": 0}
## Footprints by archetype, for props (name signs, shop signs): [{pts, type, name, centre}]
var footprints: Array = []
var _rng := RandomNumberGenerator.new()
static var _wall_mat_shared: ShaderMaterial
static var _roof_mat_shared: ShaderMaterial


static func clear_shared() -> void:
	_wall_mat_shared = null
	_roof_mat_shared = null


func build(w: OsmWorld, src: OsmWorld.Src) -> void:
	world = w
	if _wall_mat_shared == null:
		_wall_mat_shared = ShaderMaterial.new()
		_wall_mat_shared.shader = WALL_SHADER
		_roof_mat_shared = ShaderMaterial.new()
		_roof_mat_shared.shader = ROOF_SHADER
	wall_mat = _wall_mat_shared
	roof_mat = _roof_mat_shared
	# Single maps: keep inside the boundary ring; tiles own buildings by centroid already.
	var lim: float = world.radius + world.WALL_MARGIN - 5.0 if not src.tiled else INF
	var n := 0
	for b: Dictionary in src.doc.get("buildings", []):
		if world.skip_buildings.has(int(b.get("id", 0))):   # replaced by a custom landmark model
			continue
		if world.keepout.is_valid() and _in_keepout(b):
			continue   # Vicenza Underground: nothing built inside the race course
		_building(b, lim)
		n += 1
		if n % 20 == 0:
			await world.slice()
	await _commit()
	if not src.tiled:
		print("osm_buildings: %s" % [stats])


func _in_keepout(b: Dictionary) -> bool:
	var pts: Array = b.get("pts", [])
	var c := Vector2.ZERO
	for p: Array in pts:
		var v := Vector2(p[0], p[1])
		if world.keepout.call(v):
			return true
		c += v
	return pts.size() > 0 and world.keepout.call(c / pts.size())


func _chunk(p: Vector2) -> Dictionary:
	var k := Vector2i(floori(p.x / world.CHUNK), floori(p.y / world.CHUNK))
	if not _chunks.has(k):
		_chunks[k] = {"walls": Mesh3.new(), "roofs": Mesh3.new(), "faces": PackedVector3Array()}
	return _chunks[k]


static func signed_area(p: PackedVector2Array) -> float:
	var a := 0.0
	for i in p.size():
		var q := p[(i + 1) % p.size()]
		a += p[i].x * q.y - q.x * p[i].y
	return a * 0.5


static func clean(raw: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Array in raw:
		var v := Vector2(float(p[0]), float(p[1]))
		if out.is_empty() or out[out.size() - 1].distance_to(v) > 0.15:
			out.append(v)
	if out.size() > 1 and out[0].distance_to(out[out.size() - 1]) < 0.15:
		out.remove_at(out.size() - 1)
	# Drop collinear points (keeps walls/roofs simple).
	var i := 0
	while out.size() > 3 and i < out.size():
		var a := out[(i - 1 + out.size()) % out.size()]
		var b := out[i]
		var c := out[(i + 1) % out.size()]
		if absf((b - a).normalized().cross((c - b).normalized())) < 0.02 and (b - a).dot(c - b) > 0.0:
			out.remove_at(i)
		else:
			i += 1
	return out


func _hash(id: int) -> float:
	return fposmod(sin(float(id % 100003) * 12.9898) * 43758.5453, 1.0)


func _pick(arr: Array, f: float) -> Color:
	return Color(arr[mini(int(f * arr.size()), arr.size() - 1)])


func _building(b: Dictionary, lim: float) -> void:
	var pts := clean(b.get("pts", []))
	if pts.size() < 3:
		stats.skipped += 1
		return
	var area := signed_area(pts)
	if absf(area) < 4.0:
		stats.skipped += 1
		return
	if area < 0.0:
		pts.reverse()
		area = -area
	var centre := Vector2.ZERO
	for p in pts:
		centre += p
	centre /= pts.size()
	if centre.length() > lim:
		stats.skipped += 1
		return
	var tris := Geometry2D.triangulate_polygon(pts)
	if tris.is_empty():
		stats.skipped += 1  # self-intersecting
		return
	var t := clampi(int(b.get("type", 9)), 0, 9)
	var id := int(b.get("id", 0))
	var seed := _hash(id)
	var seed2 := _hash(id * 7 + 3)
	var h := clampf(float(b.get("height", 6.0)) if b.get("height") != null else 6.0, 2.5, 120.0)
	var levels := int(b.get("levels")) if b.get("levels") != null else 0
	var fh: float = FLOOR_H[t]
	if levels <= 0:
		levels = 1 if fh <= 0.0 else maxi(1, roundi(h / fh))
	fh = h / levels
	var wall := _pick(PALETTE[t], seed)
	if b.get("color") != null and Color.html_is_valid(str(b.get("color"))):
		wall = Color.html(str(b.get("color"))).lerp(wall, 0.35)
	var ch := _chunk(centre)
	var nw: int = (ch["walls"] as Mesh3).verts.size()
	var nr: int = (ch["roofs"] as Mesh3).verts.size()
	var nf: int = (ch["faces"] as PackedVector3Array).size()
	_rng.seed = id
	_last_wall = Color(wall.r, wall.g, wall.b, t / 15.0)

	# Roof decision.
	var roof_top := h
	var roof_done := false
	var tag := str(b.get("roof")) if b.get("roof") != null else ""
	var italian := t in [0, 1, 2, 5, 6, 8, 9]
	if pts.size() == 4 and t != 3 and tag != "flat" and _is_rectish(pts) and _short_side(pts) <= 24.0:
		var gable := tag.begins_with("gabled") or t in [4, 7] or (tag == "" and seed2 < 0.35)
		_pitched_quad(ch, pts, h, t, gable, seed2)
		roof_done = true
		stats.pitched += 1
	elif italian and tag != "flat" and pts.size() <= 48 and area < 4000.0:
		roof_done = _band_roof(ch, pts, h, seed2)
		if roof_done:
			stats.band += 1
	var parapet := 0.0
	if not roof_done:
		parapet = 0.8 if t != 7 else 0.3
		_flat_roof(ch, pts, h, parapet, t, wall, seed2)
		roof_top = h + parapet
		stats.flat += 1

	# Walls.
	var col := Color(wall.r, wall.g, wall.b, t / 15.0)
	var spc: float = SPACING[t]
	var packed := h + 1000.0 * roundf(fh * 10.0)
	var walls: Mesh3 = ch["walls"]
	var faces: PackedVector3Array = ch["faces"]
	for i in pts.size():
		var a := pts[i]
		var c := pts[(i + 1) % pts.size()]
		var len := a.distance_to(c)
		if len < 0.05:
			continue
		var cells := floori((len - 0.5) / spc) if len >= spc * 0.85 else 0
		var off := (len - cells * spc) * 0.5
		var u0 := -off / spc
		var u1 := (len - off) / spc
		var d := (c - a) / len
		var n := Vector3(d.y, 0.0, -d.x)  # outward for CCW (x east, z south)
		var uv2 := Vector2(cells + seed * 0.9, packed)
		walls.quad(Vector3(a.x, 0, a.y), Vector3(c.x, 0, c.y), Vector3(c.x, roof_top, c.y), Vector3(a.x, roof_top, a.y), n, col,
			Vector2(u0, 0), Vector2(u1, 0), Vector2(u1, roof_top), Vector2(u0, roof_top), uv2, uv2, uv2, uv2)
		faces.append_array([Vector3(a.x, 0, a.y), Vector3(c.x, 0, c.y), Vector3(c.x, roof_top, c.y),
			Vector3(a.x, 0, a.y), Vector3(c.x, roof_top, c.y), Vector3(a.x, roof_top, a.y)])
	ch["faces"] = faces

	if t == 5 and area > 120.0:
		_bell_tower(ch, pts, h, wall)
	# Relief: the whole building sits at the lowest ground under its footprint (the uphill
	# side of the walls runs into the slope), so roofs stay level.
	var base := 0.0
	if world.elev.active:
		base = INF
		for p in pts:
			base = minf(base, world.elev.height(p.x, p.y))
		base -= 0.3
		(ch["walls"] as Mesh3).offset_y(nw, base)
		(ch["roofs"] as Mesh3).offset_y(nr, base)
		var fc: PackedVector3Array = ch["faces"]
		for i in range(nf, fc.size()):
			fc[i].y += base
		ch["faces"] = fc
	footprints.append({"base": base, "pts": pts, "type": t, "name": str(b.get("name")) if b.get("name") != null else "",
		"centre": centre, "height": h, "id": id, "seed": seed, "fh": fh, "top": roof_top, "flat": not roof_done})
	stats.built += 1


# --- Shape tests -----------------------------------------------------------------

static func _is_rectish(p: PackedVector2Array) -> bool:
	for i in 4:
		var a := (p[(i + 3) % 4] - p[i]).normalized()
		var b := (p[(i + 1) % 4] - p[i]).normalized()
		if absf(a.dot(b)) > 0.34:  # corner within ~20° of square
			return false
	return true


static func _short_side(p: PackedVector2Array) -> float:
	return minf(p[0].distance_to(p[1]) + p[2].distance_to(p[3]), p[1].distance_to(p[2]) + p[3].distance_to(p[0])) * 0.5


## Ring from offset_polygon re-ordered to correspond vertex-by-vertex with base, or [].
static func ring_match(base: PackedVector2Array, ring: PackedVector2Array, max_d: float) -> PackedVector2Array:
	var n := base.size()
	if ring.size() != n:
		return PackedVector2Array()
	for dir: int in [1, -1]:
		for k in n:
			var ok := true
			for i in n:
				if base[i].distance_to(ring[posmod(k + i * dir, n)]) > max_d:
					ok = false
					break
			if ok:
				var out := PackedVector2Array()
				for i in n:
					out.append(ring[posmod(k + i * dir, n)])
				return out
	return PackedVector2Array()


static func _offset(pts: PackedVector2Array, d: float) -> PackedVector2Array:
	var res: Array = Geometry2D.offset_polygon(pts, d, Geometry2D.JOIN_MITER)
	if res.size() != 1:
		return PackedVector2Array()
	return ring_match(pts, res[0], absf(d) * 2.6 + 0.05)


# --- Roofs -----------------------------------------------------------------------

func _roof_face(m: Mesh3, ps: Array, eave_a: Vector3, eave_b: Vector3, col: Color) -> void:
	# ps: 3 or 4 Vector3 (planar). UV: along eave (m), up-slope (m).
	var p0: Vector3 = ps[0]
	var p1: Vector3 = ps[1]
	var p2: Vector3 = ps[2]
	var n := (p1 - p0).cross(p2 - p0).normalized()
	if n.y < 0.0:
		n = -n
	var ed := eave_b - eave_a
	ed.y = 0.0
	ed = ed.normalized()
	var across := Vector3(-ed.z, 0, ed.x)
	var cosp := maxf(n.y, 0.2)
	var uvs := []
	for p: Vector3 in ps:
		var rel := p - eave_a
		uvs.append(Vector2(rel.dot(ed), absf(rel.dot(across)) / cosp))
	if ps.size() == 3:
		m.tri(ps[0], ps[1], ps[2], n, col, uvs[0], uvs[1], uvs[2])
	else:
		m.quad(ps[0], ps[1], ps[2], ps[3], n, col, uvs[0], uvs[1], uvs[2], uvs[3])


func _pitched_quad(ch: Dictionary, p: PackedVector2Array, h: float, t: int, gable: bool, seed2: float) -> void:
	# Make p[0]-p[1] a long side.
	if p[0].distance_to(p[1]) + p[2].distance_to(p[3]) < p[1].distance_to(p[2]) + p[3].distance_to(p[0]):
		p = PackedVector2Array([p[1], p[2], p[3], p[0]])
	var a := p[0]
	var b := p[1]
	var c := p[2]
	var d := p[3]
	var metal := t == 4
	var pitch := 0.22 if metal else PITCH
	var col := _pick(METAL, seed2) if metal else _pick(TILES, seed2)
	col.a = (2.0 if metal else 1.0) / 15.0
	var depth := (b.distance_to(c) + d.distance_to(a)) * 0.5
	var rise := depth * 0.5 * tan(pitch)
	var ov := OVERHANG
	var ye := h - ov * tan(pitch)
	var m_da := (d + a) * 0.5
	var m_bc := (b + c) * 0.5
	var axis := (m_bc - m_da).normalized()
	var roofs: Mesh3 = ch["roofs"]
	var walls: Mesh3 = ch["walls"]
	var ring: PackedVector2Array
	var r1: Vector2
	var r2: Vector2
	if gable:
		var n_ab := Vector2((b - a).normalized().y, -(b - a).normalized().x)
		var n_cd := Vector2((d - c).normalized().y, -(d - c).normalized().x)
		ring = PackedVector2Array([a + n_ab * ov, b + n_ab * ov, c + n_cd * ov, d + n_cd * ov])
		r1 = m_da - axis * ov * 0.0
		r2 = m_bc
	else:
		ring = _offset(p, ov)
		if ring.is_empty():
			ring = p
			ye = h
		var inset := minf(depth * 0.5, a.distance_to(b) * 0.45)
		r1 = m_da + axis * inset
		r2 = m_bc - axis * inset
	var A := Vector3(ring[0].x, ye, ring[0].y)
	var B := Vector3(ring[1].x, ye, ring[1].y)
	var C := Vector3(ring[2].x, ye, ring[2].y)
	var D := Vector3(ring[3].x, ye, ring[3].y)
	var R1 := Vector3(r1.x, h + rise, r1.y)
	var R2 := Vector3(r2.x, h + rise, r2.y)
	if gable:
		# extend the ridge over the gable ends by the overhang
		R1 -= Vector3(axis.x, 0, axis.y) * ov * 0.6
		R2 += Vector3(axis.x, 0, axis.y) * ov * 0.6
		A -= Vector3(axis.x, 0, axis.y) * ov * 0.6
		D -= Vector3(axis.x, 0, axis.y) * ov * 0.6
		B += Vector3(axis.x, 0, axis.y) * ov * 0.6
		C += Vector3(axis.x, 0, axis.y) * ov * 0.6
	_roof_face(roofs, [A, B, R2, R1], A, B, col)
	_roof_face(roofs, [C, D, R1, R2], C, D, col)
	if not gable:
		_roof_face(roofs, [B, C, R2], B, C, col)
		_roof_face(roofs, [D, A, R1], D, A, col)
	else:
		# gable wall triangles (wall material, blank: no windows up there)
		var wc := _wall_col_of(ch)
		for e: Array in [[d, a, m_da], [b, c, m_bc]]:
			var e0: Vector2 = e[0]
			var e1: Vector2 = e[1]
			var mid: Vector2 = e[2]
			var dd := (e1 - e0).normalized()
			var n := Vector3(dd.y, 0, -dd.x)
			var uv2 := Vector2(0.0, h + rise + 1.0 + 1000.0 * 30.0)
			walls.tri(Vector3(e0.x, h, e0.y), Vector3(e1.x, h, e1.y), Vector3(mid.x, h + rise, mid.y), n, wc,
				Vector2(0, h), Vector2(1, h), Vector2(0.5, h + rise), uv2, uv2, uv2)
	# Soffit (underside of the eaves).
	_soffit(roofs, p, ring if not gable else PackedVector2Array([Vector2(A.x, A.z), Vector2(B.x, B.z), Vector2(C.x, C.z), Vector2(D.x, D.z)]), h, ye)


var _last_wall := Color.WHITE
func _wall_col_of(_ch: Dictionary) -> Color:
	return _last_wall


func _soffit(m: Mesh3, base: PackedVector2Array, ring: PackedVector2Array, h: float, ye: float) -> void:
	if ring.size() != base.size():
		return
	var col := Color("#6e5444")
	col.a = 0.0
	for i in base.size():
		var j := (i + 1) % base.size()
		m.quad(Vector3(base[i].x, h, base[i].y), Vector3(base[j].x, h, base[j].y),
			Vector3(ring[j].x, ye, ring[j].y), Vector3(ring[i].x, ye, ring[i].y), Vector3.DOWN, col)


## Sloped tile band around an inset flat top: reads as a hipped roof from the street.
func _band_roof(ch: Dictionary, pts: PackedVector2Array, h: float, seed2: float) -> bool:
	var inner := PackedVector2Array()
	var inset := 0.0
	for d: float in [9.0, 7.0, 5.5, 4.2, 3.2, 2.4, 1.6]:
		inner = _offset(pts, -d)
		if not inner.is_empty() and signed_area(inner) > 0.0:
			inset = d
			break
	if inner.is_empty():
		return false
	var outer := _offset(pts, OVERHANG)
	var ye := h - OVERHANG * tan(PITCH)
	if outer.is_empty():
		outer = pts
		ye = h
	var top := h + inset * tan(PITCH)
	var col := _pick(TILES, seed2)
	col.a = 1.0 / 15.0
	var roofs: Mesh3 = ch["roofs"]
	var n := pts.size()
	for i in n:
		var j := (i + 1) % n
		var e0 := Vector3(outer[i].x, ye, outer[i].y)
		var e1 := Vector3(outer[j].x, ye, outer[j].y)
		_roof_face(roofs, [e0, e1, Vector3(inner[j].x, top, inner[j].y), Vector3(inner[i].x, top, inner[i].y)], e0, e1, col)
	var idx := Geometry2D.triangulate_polygon(inner)
	var top_col := col
	if signed_area(inner) > 160.0:
		top_col = _pick(GRAVEL, seed2)
		top_col.a = 0.0
	for k in range(0, idx.size(), 3):
		var a := inner[idx[k]]
		var b := inner[idx[k + 1]]
		var c := inner[idx[k + 2]]
		roofs.tri(Vector3(a.x, top, a.y), Vector3(b.x, top, b.y), Vector3(c.x, top, c.y), Vector3.UP, top_col,
			a, b, c)
	_soffit(roofs, pts, outer, h, ye)
	return true


func _flat_roof(ch: Dictionary, pts: PackedVector2Array, h: float, parapet: float, t: int, wall: Color, seed2: float) -> void:
	var roofs: Mesh3 = ch["roofs"]
	var walls: Mesh3 = ch["walls"]
	var col := _pick(METAL, seed2) if t == 4 else _pick(GRAVEL, seed2)
	col.a = (2.0 if t == 4 else 0.0) / 15.0
	var inner := _offset(pts, -0.3)
	var y := h if not inner.is_empty() else h + parapet
	var idx := Geometry2D.triangulate_polygon(pts)
	for k in range(0, idx.size(), 3):
		var a := pts[idx[k]]
		var b := pts[idx[k + 1]]
		var c := pts[idx[k + 2]]
		roofs.tri(Vector3(a.x, y, a.y), Vector3(b.x, y, b.y), Vector3(c.x, y, c.y), Vector3.UP, col, a, b, c)
	if inner.is_empty():
		return
	var top := h + parapet
	var wc := Color(wall.r * 0.9, wall.g * 0.9, wall.b * 0.9, t / 15.0)
	var uv2 := Vector2(0.0, h + 1000.0 * 30.0)
	for i in inner.size():
		var j := (i + 1) % inner.size()
		var a := inner[i]
		var c := inner[j]
		var d := (c - a).normalized()
		var n := -Vector3(d.y, 0.0, -d.x)  # faces inward
		walls.quad(Vector3(a.x, h, a.y), Vector3(c.x, h, c.y), Vector3(c.x, top, c.y), Vector3(a.x, top, a.y), n, wc,
			Vector2(0, h + 5), Vector2(1, h + 5), Vector2(1, h + 5), Vector2(0, h + 5), uv2, uv2, uv2, uv2)
		# coping on top of the parapet
		var o0 := pts[i]
		var o1 := pts[j]
		walls.quad(Vector3(o0.x, top, o0.y), Vector3(o1.x, top, o1.y), Vector3(c.x, top, c.y), Vector3(a.x, top, a.y), Vector3.UP,
			Color(0.82, 0.8, 0.76, t / 15.0), Vector2(0, h + 5), Vector2(1, h + 5), Vector2(1, h + 5), Vector2(0, h + 5), uv2, uv2, uv2, uv2)


# --- Church bell tower -------------------------------------------------------------

## Oriented bounding box: [centre, axis_long, half_long, half_short].
static func obb(pts: PackedVector2Array) -> Array:
	var best := []
	var best_a := INF
	for i in pts.size():
		var e := (pts[(i + 1) % pts.size()] - pts[i])
		if e.length() < 0.5:
			continue
		var u := e.normalized()
		var v := Vector2(-u.y, u.x)
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in pts:
			var q := Vector2(p.dot(u), p.dot(v))
			lo = lo.min(q)
			hi = hi.max(q)
		var area := (hi.x - lo.x) * (hi.y - lo.y)
		if area < best_a:
			best_a = area
			var c := (lo + hi) * 0.5
			var hx := (hi.x - lo.x) * 0.5
			var hy := (hi.y - lo.y) * 0.5
			if hx >= hy:
				best = [u * c.x + v * c.y, u, hx, hy]
			else:
				best = [u * c.x + v * c.y, v, hy, hx]
	return best


func _bell_tower(ch: Dictionary, pts: PackedVector2Array, h: float, wall: Color) -> void:
	var o := obb(pts)
	if o.is_empty():
		return
	var c: Vector2 = o[0]
	var ax: Vector2 = o[1]
	var side := Vector2(-ax.y, ax.x)
	var hl: float = o[2]
	var hs: float = o[3]
	var ts := clampf(hs * 0.7, 4.5, 7.0)
	var p := c + ax * (hl - ts * 0.5) + side * (hs - ts * 0.5)
	var th := maxf(h + 13.0, 26.0)
	var sq := PackedVector2Array()
	for k: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		sq.append(p + ax * k.x * ts * 0.5 + side * k.y * ts * 0.5)
	if signed_area(sq) < 0.0:
		sq.reverse()
	var col := Color(wall.r, wall.g, wall.b, T_TOWER / 15.0)
	var walls: Mesh3 = ch["walls"]
	var faces: PackedVector3Array = ch["faces"]
	var uv2 := Vector2(1.0 + 0.5, th + 1000.0 * roundf(th * 10.0))
	for i in 4:
		var a := sq[i]
		var b := sq[(i + 1) % 4]
		var d := (b - a).normalized()
		var n := Vector3(d.y, 0, -d.x)
		walls.quad(Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y), Vector3(b.x, th, b.y), Vector3(a.x, th, a.y), n, col,
			Vector2(0, 0), Vector2(1, 0), Vector2(1, th), Vector2(0, th), uv2, uv2, uv2, uv2)
		faces.append_array([Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y), Vector3(b.x, th, b.y),
			Vector3(a.x, 0, a.y), Vector3(b.x, th, b.y), Vector3(a.x, th, a.y)])
	ch["faces"] = faces
	# pyramid roof
	var roof := _pick(TILES, 0.3)
	roof.a = 1.0 / 15.0
	var ring := _offset(sq, 0.35)
	if ring.is_empty():
		ring = sq
	var apex := Vector3(p.x, th + ts * 0.9, p.y)
	var roofs: Mesh3 = ch["roofs"]
	for i in 4:
		var a := Vector3(ring[i].x, th - 0.2, ring[i].y)
		var b := Vector3(ring[(i + 1) % 4].x, th - 0.2, ring[(i + 1) % 4].y)
		_roof_face(roofs, [a, b, apex], a, b, roof)
	_soffit(roofs, sq, ring, th, th - 0.2)
	stats.towers += 1


# --- Commit ----------------------------------------------------------------------

func _commit() -> void:
	for k: Vector2i in _chunks:
		await world.slice()
		var ch: Dictionary = _chunks[k]
		var mesh := ArrayMesh.new()
		(ch["walls"] as Mesh3).commit(mesh, wall_mat)
		(ch["roofs"] as Mesh3).commit(mesh, roof_mat)
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Buildings_%d_%d" % [k.x, k.y]
		mi.mesh = mesh
		mi.visibility_range_end = 700.0
		add_child(mi)
		var faces: PackedVector3Array = ch["faces"]
		# Roofs collide too (the truck can land on them, never sink through): the roof
		# mesh is a plain triangle list already in its final place (relief base applied).
		faces.append_array((ch["roofs"] as Mesh3).verts)
		if not faces.is_empty():
			var body := StaticBody3D.new()
			body.name = "BuildingBody_%d_%d" % [k.x, k.y]
			body.add_to_group("obstacles")
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(faces)
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			add_child(body)
	_chunks.clear()
