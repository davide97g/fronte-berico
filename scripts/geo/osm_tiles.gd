extends RefCounted
## Streaming real places (docs/osm-map-format.md "Tiled worlds"): the map's local metric
## frame (same equirectangular projection around `center` as a v1 map) is cut into fixed
## SIZE x SIZE squares keyed by integer (tx, tz). Tile (0, 0) is centred on the origin:
## it covers x in [-SIZE/2, SIZE/2), z likewise. Keys travel as "tx_tz" strings.
##
## Content is split by the converter (osm_convert.gd) so every tile owns exactly what lies
## inside its rect: roads and land-use areas are clipped at the rect (the cut points are
## computed identically from both sides, so pieces meet bit-exact), buildings and POIs go to
## the tile holding their centroid / position. No ids are shared between tiles' pieces
## except roads split at a border (same OSM id, one piece per tile).

const SIZE := 400.0
## Overpass bbox margin (m): long segments / buildings across the border are still returned.
const QUERY_MARGIN := 120.0
const KY := 110540.0


static func key_str(k: Vector2i) -> String:
	return "%d_%d" % [k.x, k.y]


static func parse_key(s: String) -> Vector2i:
	var parts := s.split("_")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return Vector2i(1 << 30, 1 << 30)
	return Vector2i(int(parts[0]), int(parts[1]))


static func valid_key(s: String) -> bool:
	var k := parse_key(s)
	return absi(k.x) < 4000 and absi(k.y) < 4000 and key_str(k) == s


static func key_at(x: float, z: float, size := SIZE) -> Vector2i:
	return Vector2i(floori(x / size + 0.5), floori(z / size + 0.5))


static func rect_of(k: Vector2i, size := SIZE) -> Rect2:
	return Rect2((k.x - 0.5) * size, (k.y - 0.5) * size, size, size)


## Distance from p to the rect (0 inside).
static func rect_dist(r: Rect2, p: Vector2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, 0.0), p.x - r.end.x)
	var dz := maxf(maxf(r.position.y - p.y, 0.0), p.y - r.end.y)
	return sqrt(dx * dx + dz * dz)


## Tiles whose rect is within `d` metres of p.
static func keys_near(p: Vector2, d: float, size := SIZE) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var lo := key_at(p.x - d, p.y - d, size)
	var hi := key_at(p.x + d, p.y + d, size)
	for tz in range(lo.y, hi.y + 1):
		for tx in range(lo.x, hi.x + 1):
			var k := Vector2i(tx, tz)
			if rect_dist(rect_of(k, size), p) <= d:
				out.append(k)
	return out


## Overpass bbox "(south,west,north,east)" of a local rect (grown by `margin`) around lat0/lon0.
static func bbox(r: Rect2, lat0: float, lon0: float, margin := QUERY_MARGIN) -> String:
	var kx := 111320.0 * cos(deg_to_rad(lat0))
	var g := r.grow(margin)
	# x = (lon - lon0) * kx ; z = -(lat - lat0) * ky  (z south)
	var west := lon0 + g.position.x / kx
	var east := lon0 + g.end.x / kx
	var north := lat0 - g.position.y / KY
	var south := lat0 - g.end.y / KY
	return "(%.6f,%.6f,%.6f,%.6f)" % [south, west, north, east]


static func overpass_bbox_query(bb: String) -> String:
	return "\n".join(PackedStringArray([
		"[out:json][timeout:30][maxsize:67108864];", "(",  # small slots get scheduled sooner
		"  way[\"building\"]%s;" % bb,
		"  way[\"highway\"]%s;" % bb,
		"  way[\"landuse\"]%s;" % bb,
		"  way[\"leisure\"~\"park|garden|pitch|playground\"]%s;" % bb,
		"  way[\"natural\"~\"water|wood|grassland|scrub|sand\"]%s;" % bb,
		"  way[\"waterway\"~\"river|canal|stream\"]%s;" % bb,
		"  way[\"amenity\"=\"parking\"]%s;" % bb,
		"  way[\"place\"=\"square\"]%s;" % bb,
		"  node[\"natural\"=\"tree\"]%s;" % bb,
		"  node[\"highway\"~\"traffic_signals|stop|give_way|crossing|street_lamp\"]%s;" % bb,
		"  node[\"amenity\"~\"bench|fountain|cafe|bar|restaurant|pharmacy|bank|fuel\"]%s;" % bb,
		");", "out body; >; out skel qt;"]))


## Bounding rect (local metres) of a set of keys.
static func keys_rect(keys: Array, size := SIZE) -> Rect2:
	var r := Rect2()
	var first := true
	for k: Vector2i in keys:
		var kr := rect_of(k, size)
		r = kr if first else r.merge(kr)
		first = false
	return r


# --- Clipping (deterministic: both neighbours compute the same border points) ----------

static func _cross(a: Vector2, b: Vector2, axis: int, v: float) -> Vector2:
	# Point of segment a-b on the line {axis} = v. The free coordinate is computed from the
	# segment in its own (way) order, so two tiles sharing the border get identical values.
	var t := (v - a[axis]) / (b[axis] - a[axis])
	var p := a.lerp(b, t)
	p[axis] = v
	return Vector2(snappedf(p.x, 0.01), snappedf(p.y, 0.01))


## Clip a segment to r (closed). Returns [] or [p0, p1, entered_inside_a, ends_inside_b].
static func _clip_seg(a: Vector2, b: Vector2, r: Rect2) -> Array:
	var t0 := 0.0
	var t1 := 1.0
	var d := b - a
	var lim := [[0, r.position.x, -1.0], [0, r.end.x, 1.0], [1, r.position.y, -1.0], [1, r.end.y, 1.0]]
	var e0 := [-1, 0.0]  # axis/value that set t0
	var e1 := [-1, 0.0]
	for l: Array in lim:
		var axis: int = l[0]
		var v: float = l[1]
		var sgn: float = l[2]
		var p: float = d[axis] * sgn
		var q: float = (v - a[axis]) * sgn
		if absf(p) < 1e-12:
			if q < 0.0:
				return []
			continue
		var t := q / p
		if p < 0.0:
			if t > t0:
				t0 = t
				e0 = [axis, v]
		else:
			if t < t1:
				t1 = t
				e1 = [axis, v]
		if t0 > t1:
			return []
	var p0 := a if e0[0] < 0 else _cross(a, b, e0[0], e0[1])
	var p1 := b if e1[0] < 0 else _cross(a, b, e1[0], e1[1])
	return [p0, p1, e0[0] < 0, e1[0] < 0]


## Polyline ([[x, z], ...]) -> pieces inside r: [{pts: [[x, z], ...], s0: arclength of the
## piece start along the whole polyline}].
static func clip_line(pts: Array, r: Rect2) -> Array:
	var out := []
	var cur := []
	var s0 := 0.0
	var acc := 0.0  # arclength at the start of the current segment
	for i in range(1, pts.size()):
		var a := Vector2(pts[i - 1][0], pts[i - 1][1])
		var b := Vector2(pts[i][0], pts[i][1])
		var c := _clip_seg(a, b, r)
		var seg := a.distance_to(b)
		if c.is_empty():
			_flush(out, cur, s0)
			cur = []
			acc += seg
			continue
		var p0: Vector2 = c[0]
		var p1: Vector2 = c[1]
		if cur.is_empty() or not c[2]:
			_flush(out, cur, s0)
			cur = [[p0.x, p0.y]]
			s0 = snappedf(acc + a.distance_to(p0), 0.01)
		cur.append([p1.x, p1.y])
		if not c[3]:
			_flush(out, cur, s0)
			cur = []
		acc += seg
	_flush(out, cur, s0)
	return out


static func _flush(out: Array, piece: Array, s0: float) -> void:
	# Drop degenerate pieces (a corner touch).
	if piece.size() > 2 or piece.size() == 2 and Vector2(piece[0][0], piece[0][1]).distance_to(Vector2(piece[1][0], piece[1][1])) > 0.05:
		out.append({"pts": piece, "s0": s0})


## Polygon ([[x, z], ...], not closed) -> pieces inside r (arrays of [x, z]).
static func clip_poly(pts: Array, r: Rect2) -> Array:
	var poly := PackedVector2Array()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p: Array in pts:
		var v := Vector2(p[0], p[1])
		poly.append(v)
		lo = lo.min(v)
		hi = hi.max(v)
	if lo.x >= r.position.x and lo.y >= r.position.y and hi.x <= r.end.x and hi.y <= r.end.y:
		return [pts]
	if hi.x < r.position.x or hi.y < r.position.y or lo.x > r.end.x or lo.y > r.end.y:
		return []
	var rect := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	var out := []
	var src_cw := Geometry2D.is_polygon_clockwise(poly)
	var pieces: Array = Geometry2D.intersect_polygons(poly, rect)
	for piece: PackedVector2Array in pieces:
		if pieces.size() > 1 and Geometry2D.is_polygon_clockwise(piece) != src_cw:
			continue  # hole
		var arr := []
		for v in piece:
			arr.append([snappedf(v.x, 0.01), snappedf(v.y, 0.01)])
		if arr.size() >= 3:
			out.append(arr)
	return out


## Split converted content (roads/buildings/areas/pois in local metres) into tile docs.
## `keys` = the tiles this batch owns; content outside them is dropped (a neighbour batch
## owns it). Returns {key_str: {buildings, roads, areas, pois, rect}}.
static func split(content: Dictionary, keys: Array, size := SIZE) -> Dictionary:
	var out := {}
	var rects := {}
	for k: Vector2i in keys:
		var r := rect_of(k, size)
		rects[k] = r
		out[key_str(k)] = {"tile": key_str(k), "rect": [r.position.x, r.position.y, size],
			"buildings": [], "roads": [], "areas": [], "pois": []}
	for b: Dictionary in content.get("buildings", []):
		var c := Vector2.ZERO
		var pts: Array = b.pts
		for p: Array in pts:
			c += Vector2(p[0], p[1])
		c /= maxf(pts.size(), 1.0)
		var k := key_at(c.x, c.y, size)
		if rects.has(k):
			out[key_str(k)].buildings.append(b)
	for poi: Dictionary in content.get("pois", []):
		var k := key_at(float(poi.x), float(poi.z), size)
		if rects.has(k):
			out[key_str(k)].pois.append(poi)
	for rd: Dictionary in content.get("roads", []):
		var bb := _aabb(rd.pts)
		for k: Vector2i in keys:
			var r: Rect2 = rects[k]
			if not r.intersects(bb, true):
				continue
			for piece: Dictionary in clip_line(rd.pts, r):
				var copy := rd.duplicate()
				copy.pts = piece.pts
				if piece.s0 > 0.0:
					copy["s0"] = piece.s0
				out[key_str(k)].roads.append(copy)
	for a: Dictionary in content.get("areas", []):
		var bb := _aabb(a.pts)
		for k: Vector2i in keys:
			var r: Rect2 = rects[k]
			if not r.intersects(bb, true):
				continue
			for piece: Array in clip_poly(a.pts, r):
				var copy := a.duplicate()
				copy.pts = piece
				out[key_str(k)].areas.append(copy)
	return out


static func _aabb(pts: Array) -> Rect2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p: Array in pts:
		lo = lo.min(Vector2(p[0], p[1]))
		hi = hi.max(Vector2(p[0], p[1]))
	return Rect2(lo, hi - lo)
