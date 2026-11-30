extends Node3D
## Road network meshes for the OSM town: mitred ribbons with round end caps
## (no gaps at joins), one shared road.gdshader painting asphalt/paving/dirt and
## the lane markings, which fade out across junctions (zebra crossings at urban
## ones). Raised sidewalks with curbs along urban streets (cut at junctions),
## bridge parapets, water ribbons for streams/canals. Everything is batched into
## CHUNK-sized tiles; overlapping ribbons are ordered with a view-ray depth bias
## (COLOR.a = layer) instead of height offsets, so the drivable surface is the
## flat y = 0 ground collider. Sidewalks and parapets get trimesh/box colliders.
## With relief (osm_elev.gd) roads are draped, except bridges: straight decks between their
## abutments with their own trimesh collider, and waterways, laid at their downhill level.

const OsmWorld := preload("res://scripts/geo/osm_world.gd")
const Mesh3 := preload("res://scripts/geo/osm_mesh.gd")
const ROAD_SHADER := preload("res://shaders/geo/road.gdshader")

const F_ONEWAY := 1
const F_ZEBRA := 2
const F_EDGE := 4
const F_CENTRE := 8
const F_BRIDGE := 16

const ZEBRA_LEN := 3.0

var world: OsmWorld
var road_mat: ShaderMaterial
var _chunks := {}  # Vector2i -> {"road": Mesh3, "water": Mesh3, "faces": PackedVector3Array}
var _parapets: StaticBody3D
var _ground: Node
static var _road_mat_shared: ShaderMaterial


static func clear_shared() -> void:
	_road_mat_shared = null


func build(w: OsmWorld, src: OsmWorld.Src) -> void:
	world = w
	if _road_mat_shared == null:
		_road_mat_shared = ShaderMaterial.new()
		_road_mat_shared.shader = ROAD_SHADER
	road_mat = _road_mat_shared
	_parapets = StaticBody3D.new()
	_parapets.name = "Parapets"
	add_child(_parapets)
	_ground = src.node.get_node_or_null("Ground")
	var count := 0
	for r in src.roads:
		if r.water:
			if _ground and _ground.has_method("in_water") and _mostly_in(_ground, r.pts):
				continue
			_water_ribbon(r)
		else:
			_road(r)
		count += 1
		if count % 25 == 0:
			await world.slice()
	await _commit()


func _chunk(p: Vector2) -> Dictionary:
	var k := Vector2i(floori(p.x / world.CHUNK), floori(p.y / world.CHUNK))
	if not _chunks.has(k):
		_chunks[k] = {"road": Mesh3.new(), "water": Mesh3.new(), "faces": PackedVector3Array(),
			"deck": Mesh3.new(), "deck_faces": PackedVector3Array(), "level": Mesh3.new()}
	return _chunks[k]


static func _mostly_in(ground: Node, pts: PackedVector2Array) -> bool:
	var inside := 0
	for p in pts:
		if ground.in_water(p):
			inside += 1
	return inside * 2 > pts.size()


# --- Geometry helpers ------------------------------------------------------------

## Per-point offset direction (to the right of travel), scaled for mitred joins.
static func miters(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size()
	for i in n:
		var d1 := (pts[i] - pts[maxi(i - 1, 0)]).normalized()
		var d2 := (pts[mini(i + 1, n - 1)] - pts[i]).normalized()
		if i == 0:
			d1 = d2
		if i == n - 1:
			d2 = d1
		var n1 := Vector2(-d1.y, d1.x)
		var n2 := Vector2(-d2.y, d2.x)
		var m := n1 + n2
		if m.length() < 1e-3:
			out.append(n1)
			continue
		m = m.normalized()
		out.append(m / maxf(m.dot(n1), 0.45))
	return out


## Inserts points at the given arclengths (sorted or not); returns [pts, s].
static func densify(pts: PackedVector2Array, s: PackedFloat32Array, cuts: Array) -> Array:
	cuts.sort()
	var out_p := PackedVector2Array()
	var out_s := PackedFloat32Array()
	var c := 0
	for i in pts.size():
		if i > 0:
			while c < cuts.size() and cuts[c] < s[i] - 0.05:
				if cuts[c] > s[i - 1] + 0.05:
					var t: float = (cuts[c] - s[i - 1]) / (s[i] - s[i - 1])
					out_p.append(pts[i - 1].lerp(pts[i], t))
					out_s.append(cuts[c])
				c += 1
		out_p.append(pts[i])
		out_s.append(s[i])
		while c < cuts.size() and cuts[c] <= s[i] + 0.05:
			c += 1
	return [out_p, out_s]


## Junction cut marks along a road: [[s, mark_cut, sidewalk_cut], ...]
func _junction_marks(r) -> Array:
	var marks := []
	for i in r.pts.size():
		var key: Vector2i = world._key(r.pts[i])
		if not world.junctions.has(key):
			continue
		var jm := 0.0
		var js := 0.0
		for occ: Array in world.nodes[key]:
			if occ[0] == r.idx and occ[1] == i:
				continue
			var o = world.roads[occ[0]]
			if o.water:
				continue
			if o.rank >= 2 or o.kind == "pedestrian":
				jm = maxf(jm, o.width * 0.5 + 0.6)
			if o.drivable or o.kind == "pedestrian":
				js = maxf(js, o.width * 0.5 + world.SIDEWALK_W + 0.4)
		if jm > 0.0 or js > 0.0:
			marks.append([r.s[i], jm, js])
	return marks


# --- Roads -------------------------------------------------------------------------

func _road(r) -> void:
	var hw: float = r.width * 0.5
	var marks := _junction_marks(r)
	var zebra: bool = r.sidewalks and r.rank >= 3
	var cuts := []
	var length: float = r.s[r.s.size() - 1]
	# Relief: a bridge is a straight deck between its abutments, not draped on the valley.
	var on_deck: bool = r.bridge and world.elev.active
	if on_deck:
		var c := 5.0
		while c < length - 1.0:
			cuts.append(c)
			c += 5.0
	for m: Array in marks:
		for d: float in [m[1], m[1] + ZEBRA_LEN + 0.6, m[2]]:
			if d <= 0.0:
				continue
			for sg: float in [-1.0, 1.0]:
				var c: float = m[0] + sg * d
				if c > 0.0 and c < length:
					cuts.append(c)
	var dn := densify(r.pts, r.s, cuts)
	var pts: PackedVector2Array = dn[0]
	var s: PackedFloat32Array = dn[1]
	var dm := PackedFloat32Array()
	var ds := PackedFloat32Array()
	for i in pts.size():
		var a := 999.0
		var b := 999.0
		for m: Array in marks:
			var d := absf(s[i] - m[0])
			if m[1] > 0.0:
				a = minf(a, d - m[1])
			if m[2] > 0.0:
				b = minf(b, d - m[2])
		dm.append(clampf(a, -50.0, 200.0))
		ds.append(b)

	var flags := 0
	if r.oneway:
		flags |= F_ONEWAY
	if zebra:
		flags |= F_ZEBRA
	if r.rank >= 3:
		flags |= F_EDGE
	if r.rank >= 2 and not r.oneway and r.width >= 5.5 and r.lanes != 1:
		flags |= F_CENTRE
	if r.oneway and r.lanes >= 2:
		flags |= F_CENTRE
	if r.bridge:
		flags |= F_BRIDGE
	var lanes: int = maxi(r.lanes, 0)
	var col := Color(r.style / 255.0, lanes / 255.0, flags / 255.0, r.layer / 255.0)
	var mit := miters(pts)
	var ys := _deck_heights(r, pts, s) if on_deck else PackedFloat32Array()
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		if a.distance_to(b) < 0.01:
			continue
		var ch := _chunk((a + b) * 0.5)
		var m: Mesh3 = ch["deck"] if on_deck else ch["road"]
		var ya := ys[i - 1] if on_deck else 0.0
		var yb := ys[i] if on_deck else 0.0
		var al := a - mit[i - 1] * hw
		var ar := a + mit[i - 1] * hw
		var bl := b - mit[i] * hw
		var br := b + mit[i] * hw
		if on_deck:
			var df: PackedVector3Array = ch["deck_faces"]
			df.append_array([_v3(al, ya), _v3(ar, ya), _v3(br, yb), _v3(al, ya), _v3(br, yb), _v3(bl, yb)])
			ch["deck_faces"] = df
		# r.s0: arclength of a tile piece's start along the whole way (dashes stay in phase).
		m.quad(_v3(al, ya), _v3(ar, ya), _v3(br, yb), _v3(bl, yb), Vector3.UP, col,
			Vector2(-hw, s[i - 1] + r.s0), Vector2(hw, s[i - 1] + r.s0), Vector2(hw, s[i] + r.s0), Vector2(-hw, s[i] + r.s0),
			Vector2(dm[i - 1], hw), Vector2(dm[i - 1], hw), Vector2(dm[i], hw), Vector2(dm[i], hw))
	# Round caps close the wedge gaps where ways meet at an angle.
	# A piece cut at a tile border continues in the neighbour tile: no cap, no curb end there.
	var open0: bool = world.on_tile_border(pts[0])
	var open1: bool = world.on_tile_border(pts[pts.size() - 1])
	if r.kind != "steps":
		if not open0:
			_cap(r, pts[0], (pts[0] - pts[1]).normalized(), hw, s[0], col, ys[0] if on_deck else NAN)
		if not open1:
			_cap(r, pts[pts.size() - 1], (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized(), hw, s[s.size() - 1], col,
				ys[ys.size() - 1] if on_deck else NAN)

	if r.sidewalks and not r.bridge:
		for side: float in [-1.0, 1.0]:
			_sidewalk(pts, s, mit, ds, hw, side, open0, open1)
	if r.bridge and length > 8.0:
		for side: float in [-1.0, 1.0]:
			_parapet(pts, mit, hw, side, ys)


func _cap(_r, c: Vector2, out_dir: Vector2, hw: float, s0: float, col: Color, y := NAN) -> void:
	var on_deck := not is_nan(y)
	var m: Mesh3 = _chunk(c)["deck" if on_deck else "road"]
	if not on_deck:
		y = 0.0
	var right := Vector2(-out_dir.y, out_dir.x)
	var seg := 8
	var uv2 := Vector2(-10.0, hw)
	for k in seg:
		var a0 := PI * k / seg
		var a1 := PI * (k + 1) / seg
		var p0 := c + right * cos(a0) * hw + out_dir * sin(a0) * hw
		var p1 := c + right * cos(a1) * hw + out_dir * sin(a1) * hw
		m.tri(_v3(c, y), _v3(p0, y), _v3(p1, y), Vector3.UP, col,
			Vector2(0, s0), Vector2(cos(a0) * hw, s0), Vector2(cos(a1) * hw, s0), uv2, uv2, uv2)


static func _v3(p: Vector2, y := 0.0) -> Vector3:
	return Vector3(p.x, y, p.y)


func _sidewalk(pts: PackedVector2Array, s: PackedFloat32Array, mit: PackedVector2Array, ds: PackedFloat32Array,
		hw: float, side: float, open0 := false, open1 := false) -> void:
	var h: float = world.SIDEWALK_H
	var sw: float = world.SIDEWALK_W
	var top := Color(12 / 255.0, 0, 0, 0)
	var curb := Color(13 / 255.0, 0, 0, 0)
	var run_open := false
	for i in range(1, pts.size()):
		var ok := ds[i - 1] >= -0.01 and ds[i] >= -0.01 and pts[i - 1].distance_to(pts[i]) > 0.01
		var a_in := pts[i - 1] + mit[i - 1] * hw * side
		var a_out := pts[i - 1] + mit[i - 1] * (hw + sw) * side
		var b_in := pts[i] + mit[i] * hw * side
		var b_out := pts[i] + mit[i] * (hw + sw) * side
		var d := (pts[i] - pts[i - 1]).normalized()
		var n_road := Vector2(-d.y, d.x) * -side  # curb faces the road
		if not ok:
			if run_open:
				_end_face(a_in, a_out, d, h, curb)
			run_open = false
			continue
		var ch := _chunk((pts[i - 1] + pts[i]) * 0.5)
		var m: Mesh3 = ch["road"]
		var faces: PackedVector3Array = ch["faces"]
		var uv2 := Vector2(50.0, sw)
		m.quad(_v3(a_in, h), _v3(a_out, h), _v3(b_out, h), _v3(b_in, h), Vector3.UP, top,
			Vector2(0, s[i - 1]), Vector2(sw, s[i - 1]), Vector2(sw, s[i]), Vector2(0, s[i]), uv2, uv2, uv2, uv2)
		m.quad(_v3(a_in, 0.0), _v3(b_in, 0.0), _v3(b_in, h), _v3(a_in, h), _v3(n_road), curb,
			Vector2(0, s[i - 1]), Vector2(0, s[i]), Vector2(h, s[i]), Vector2(h, s[i - 1]), uv2, uv2, uv2, uv2)
		m.quad(_v3(a_out, 0.0), _v3(b_out, 0.0), _v3(b_out, h), _v3(a_out, h), -_v3(n_road), curb,
			Vector2(0, s[i - 1]), Vector2(0, s[i]), Vector2(h, s[i]), Vector2(h, s[i - 1]), uv2, uv2, uv2, uv2)
		faces.append_array([_v3(a_in, h), _v3(a_out, h), _v3(b_out, h), _v3(a_in, h), _v3(b_out, h), _v3(b_in, h),
			_v3(a_in, 0.0), _v3(b_in, 0.0), _v3(b_in, h), _v3(a_in, 0.0), _v3(b_in, h), _v3(a_in, h)])
		ch["faces"] = faces
		if not run_open and not (i == 1 and open0):
			_end_face(a_in, a_out, -d, h, curb)
		run_open = true
		world.add_sidewalk_segment((a_in + a_out) * 0.5, (b_in + b_out) * 0.5)
	if run_open and pts.size() >= 2 and not open1:
		var i := pts.size() - 1
		var d := (pts[i] - pts[i - 1]).normalized()
		_end_face(pts[i] + mit[i] * hw * side, pts[i] + mit[i] * (hw + world.SIDEWALK_W) * side, d, h, curb)


func _end_face(a: Vector2, b: Vector2, out_dir: Vector2, h: float, col: Color) -> void:
	var m: Mesh3 = _chunk(a)["road"]
	var uv2 := Vector2(50.0, 1.0)
	m.quad(_v3(a), _v3(b), _v3(b, h), _v3(a, h), _v3(out_dir), col,
		Vector2.ZERO, Vector2(1, 0), Vector2(1, h), Vector2(0, h), uv2, uv2, uv2, uv2)


func _parapet(pts: PackedVector2Array, mit: PackedVector2Array, hw: float, side: float,
		ys := PackedFloat32Array()) -> void:
	var col := Color(14 / 255.0, 0, 0, 0)
	var h := 0.8
	var t := 0.3
	var on_deck := not ys.is_empty()
	for i in range(1, pts.size()):
		var y0 := ys[i - 1] if on_deck else 0.0
		var y1 := ys[i] if on_deck else 0.0
		var a_in := pts[i - 1] + mit[i - 1] * (hw - t) * side
		var a_out := pts[i - 1] + mit[i - 1] * hw * side
		var b_in := pts[i] + mit[i] * (hw - t) * side
		var b_out := pts[i] + mit[i] * hw * side
		var d := (pts[i] - pts[i - 1]).normalized()
		var n_in := Vector2(-d.y, d.x) * -side
		var m: Mesh3 = _chunk((pts[i - 1] + pts[i]) * 0.5)["deck" if on_deck else "road"]
		var uv2 := Vector2(50.0, 1.0)
		var l := pts[i - 1].distance_to(pts[i])
		m.quad(_v3(a_in, y0), _v3(b_in, y1), _v3(b_in, y1 + h), _v3(a_in, y0 + h), _v3(n_in), col,
			Vector2(0, 0), Vector2(l, 0), Vector2(l, h), Vector2(0, h), uv2, uv2, uv2, uv2)
		m.quad(_v3(a_out, y0), _v3(b_out, y1), _v3(b_out, y1 + h), _v3(a_out, y0 + h), -_v3(n_in), col,
			Vector2(0, 0), Vector2(l, 0), Vector2(l, h), Vector2(0, h), uv2, uv2, uv2, uv2)
		m.quad(_v3(a_in, y0 + h), _v3(b_in, y1 + h), _v3(b_out, y1 + h), _v3(a_out, y0 + h), Vector3.UP, col,
			Vector2(0, 0), Vector2(l, 0), Vector2(l, t), Vector2(0, t), uv2, uv2, uv2, uv2)
		for e: Array in [[a_in, a_out, -d, y0], [b_in, b_out, d, y1]]:
			if (e[2] == -d and i == 1) or (e[2] == d and i == pts.size() - 1):
				var ey: float = e[3]
				m.quad(_v3(e[0], ey), _v3(e[1], ey), _v3(e[1], ey + h), _v3(e[0], ey + h), _v3(e[2]), col)
		var box := BoxShape3D.new()
		var cs := CollisionShape3D.new()
		cs.shape = box
		var mid := (a_in + a_out + b_in + b_out) * 0.25
		if on_deck:
			# Along the sloped deck, already at its height (osm_elev.lift_tree skips it).
			var d3 := Vector3(d.x * l, y1 - y0, d.y * l)
			box.size = Vector3(t, h, d3.length())
			cs.transform = Transform3D(Basis.looking_at(d3.normalized(), Vector3.UP), _v3(mid, (y0 + y1) * 0.5 + h * 0.5))
			cs.set_meta("draped", true)
		else:
			box.size = Vector3(t, h, l)
			cs.transform = Transform3D(Basis.looking_at(_v3(d), Vector3.UP), _v3(mid, h * 0.5))
		_parapets.add_child(cs)


# --- Water ribbons --------------------------------------------------------------------

func _water_ribbon(r) -> void:
	if world.elev.active and r.wpts.size() >= 2:
		_level_ribbon(r)
		return
	var hw: float = r.width * 0.5
	var mit := miters(r.pts)
	var uv2 := Vector2(0.0, 4.0)
	for i in range(1, r.pts.size()):
		var a: Vector2 = r.pts[i - 1]
		var b: Vector2 = r.pts[i]
		var m: Mesh3 = _chunk((a + b) * 0.5)["water"]
		m.quad(_v3(a - mit[i - 1] * hw), _v3(a + mit[i - 1] * hw), _v3(b + mit[i] * hw), _v3(b - mit[i] * hw), Vector3.UP, Color.WHITE,
			Vector2(-1, 0), Vector2(1, 0), Vector2(1, 0), Vector2(-1, 0), uv2, uv2, uv2, uv2)


## Relief: a stream/canal ribbon at its own water level (never rising downstream, see
## osm_elev.apply_water), not draped on the DEM's bumps.
func _level_ribbon(r) -> void:
	var hw: float = r.width * 0.5
	var pts: PackedVector2Array = r.wpts
	var wl: PackedFloat32Array = r.wlev
	var mit := miters(pts)
	var ys := PackedFloat32Array()
	for i in pts.size():
		# The bed is carved at most RIVER_CARVE_MAX: where the DEM is still above the level the
		# ribbon rides just over the bed instead of vanishing under it.
		ys.append(maxf(wl[i], world.elev.height(pts[i].x, pts[i].y) + 0.1) + 0.06)
	var uv2 := Vector2(0.0, 4.0)
	for i in range(1, pts.size()):
		var a: Vector2 = pts[i - 1]
		var b: Vector2 = pts[i]
		if a.distance_to(b) < 0.01:
			continue
		var m: Mesh3 = _chunk((a + b) * 0.5)["level"]
		m.quad(_v3(a - mit[i - 1] * hw, ys[i - 1]), _v3(a + mit[i - 1] * hw, ys[i - 1]), _v3(b + mit[i] * hw, ys[i]),
			_v3(b - mit[i] * hw, ys[i]), Vector3.UP, Color.WHITE,
			Vector2(-1, 0), Vector2(1, 0), Vector2(1, 0), Vector2(-1, 0), uv2, uv2, uv2, uv2)


# --- Bridges (relief) ------------------------------------------------------------------

const DECK_LIFT := 0.08       ## same lift as draped roads: seamless at the abutments


## Deck height per point of a bridge piece (absolute y, lift included): a straight line between
## the two ends of the whole bridge (connected bridge pieces, across tile borders when the
## neighbour is loaded), never below the ground. An end that stops at an unloaded tile border
## takes the other end's height (flat deck there).
func _deck_heights(r, pts: PackedVector2Array, s: PackedFloat32Array) -> PackedFloat32Array:
	var length: float = s[s.size() - 1]
	var back := _bridge_chain(r, 0)
	var fwd := _bridge_chain(r, r.pts.size() - 1)
	var h0: float = back[1]
	var h1: float = fwd[1]
	if is_nan(h0) and is_nan(h1):
		h0 = maxf(world.elev.height(pts[0].x, pts[0].y), world.elev.height(pts[pts.size() - 1].x, pts[pts.size() - 1].y))
		h1 = h0
	elif is_nan(h0):
		h0 = h1
	elif is_nan(h1):
		h1 = h0
	var total: float = back[0] + length + fwd[0]
	var out := PackedFloat32Array()
	for i in pts.size():
		var f: float = (back[0] + s[i]) / maxf(total, 0.01)
		var ground: float = world.elev.height(pts[i].x, pts[i].y)
		out.append(maxf(lerpf(h0, h1, f), ground) + DECK_LIFT)
	return out


## From end `end_i` of bridge road `r`, follow connected bridge roads to the end of the bridge.
## -> [extra length beyond r, ground height at the bridge end or NAN (cut by an unloaded tile)].
func _bridge_chain(r, end_i: int) -> Array:
	var p: Vector2 = r.pts[end_i]
	var acc := 0.0
	var visited := {r.idx: true}
	for _step in 40:
		var next = null
		var next_i := -1
		for o: Array in world.nodes.get(OsmWorld._key(p), []):
			var rr = world.roads[o[0]]
			if visited.has(rr.idx) or rr.dead or rr.water or not rr.bridge:
				continue
			var oi: int = o[1]
			if oi == 0 or oi == rr.pts.size() - 1:
				next = rr
				next_i = oi
				break
		if next == null:
			break
		visited[next.idx] = true
		acc += next.s[next.s.size() - 1]
		p = next.pts[next.pts.size() - 1 if next_i == 0 else 0]
	if world.on_tile_border(p):
		return [acc, NAN]
	return [acc, world.elev.height(p.x, p.y)]


# --- Commit ---------------------------------------------------------------------------

func _commit() -> void:
	var water_mat: Material = _ground.get("water_mat") if _ground else null
	for k: Vector2i in _chunks:
		await world.slice()
		var ch: Dictionary = _chunks[k]
		await world.elev.drape(ch["road"], 6.0, 0.08, world)
		await world.slice()
		await world.elev.drape(ch["water"], 6.0, 0.06, world)
		ch["faces"] = await world.elev.drape_faces(ch["faces"], 6.0, world)
		# Bridge decks / level streams carry their own heights (not draped).
		var faces_all: PackedVector3Array = ch["faces"]
		faces_all.append_array(ch["deck_faces"])
		ch["faces"] = faces_all
		var mesh := ArrayMesh.new()
		(ch["road"] as Mesh3).commit(mesh, road_mat)
		(ch["deck"] as Mesh3).commit(mesh, road_mat)
		(ch["water"] as Mesh3).commit(mesh, water_mat)
		(ch["level"] as Mesh3).commit(mesh, water_mat)
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Roads_%d_%d" % [k.x, k.y]
		mi.set_meta("draped", true)
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 600.0
		add_child(mi)
		var faces: PackedVector3Array = ch["faces"]
		if not faces.is_empty():
			var body := StaticBody3D.new()
			body.name = "Curbs_%d_%d" % [k.x, k.y]
			body.set_meta("draped", true)
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(faces)
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			add_child(body)
	_chunks.clear()
