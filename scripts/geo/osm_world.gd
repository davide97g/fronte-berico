extends Node3D
## Real-world town rebuilt from OpenStreetMap (docs/osm-map-format.md).
##
##   Single map (v1 document, a circle):  var w := OsmWorld.new(); add_child(w); await w.build(doc)
##   Streamed world (tiles, osm_tiles.gd): await w.build_tiled(manifest, [tile_doc, ...]);
##                                         then await w.add_tile(tile_doc) / w.remove_tile(key)
##
## Same query API as terrain.gd (height_at, trail_distance_at, normal_at,
## spawn_transform) plus street_name_at(). Joins group "world_query".
## Coordinates: x east, z south (north = -Z). Ground is flat at y = 0; the only
## raised walkable surfaces are sidewalks (SIDEWALK_H), which height_at reports.
## Building is spread over several frames (time-sliced, `slice_ms` per frame) so the web
## build stays responsive; `progress` reports (fraction, label) along the way.
##
## Streamed worlds: every tile is a child node "Tile_<tx>_<tz>" holding its own Ground /
## Roads / Buildings / Props; the road network (roads, nodes, junctions, segment hash,
## sidewalks) is global and accepts additions and removals, so queries, autopilot routes
## and junctions work across tile borders (road pieces split at a border share the exact
## cut point, see osm_tiles.gd). No walls: one infinite ground collider and a far ground
## (FarGround) wherever no tile is built; the soft edge lives in scripts/net/tile_stream.gd.

signal built
signal progress(fraction: float, label: String)
## Streamed worlds: a tile finished building (world-space XZ rect).
signal tile_added(key: Vector2i, rect: Rect2)

const Ground := preload("res://scripts/geo/osm_ground.gd")
const Roads := preload("res://scripts/geo/osm_roads.gd")
const Buildings := preload("res://scripts/geo/osm_buildings.gd")
const Props := preload("res://scripts/geo/osm_props.gd")
const MinimapSource := preload("res://scripts/geo/minimap_source.gd")
const OsmTiles := preload("res://scripts/geo/osm_tiles.gd")
const Mesh3 := preload("res://scripts/geo/osm_mesh.gd")
const Elev := preload("res://scripts/geo/osm_elev.gd")
const GROUND_SHADER := preload("res://shaders/geo/city_ground.gdshader")

const SIDEWALK_H := 0.1
const SIDEWALK_W := 1.7
const HASH_CELL := 20.0
const CHUNK := 200.0          ## mesh chunk size (frustum culling)
const CLIP_MARGIN := 60.0     ## content kept this far past the radius
const WALL_MARGIN := 45.0     ## invisible boundary ring this far past the radius
const SLICE_MS := 14          ## max ms of work per frame while building (under the loading overlay)
const FAR_RING := 9           ## far ground drawn this many tiles around the loaded ones
const DEAD := Vector2(1e9, 1e9)

## [style, layer, rank, drivable, sidewalks]
## style: shader look (see road.gdshader); layer: depth-bias layer (higher wins);
## rank: importance (5 primary .. 1 service, 0 non-drivable).
const KINDS := {
	"motorway": [1, 10, 5, true, false],
	"trunk": [1, 10, 5, true, false],
	"primary": [1, 10, 5, true, true],
	"secondary": [1, 9, 4, true, true],
	"tertiary": [2, 8, 3, true, true],
	"unclassified": [3, 7, 2, true, false],
	"residential": [3, 7, 2, true, true],
	"living_street": [11, 7, 2, true, false],
	"service": [4, 6, 1, true, false],
	"track": [5, 6, 1, true, false],
	"pedestrian": [6, 6, 0, false, false],
	"footway": [7, 5, 0, false, false],
	"path": [8, 5, 0, false, false],
	"cycleway": [9, 5, 0, false, false],
	"steps": [10, 5, 0, false, false],
}

class Road:
	var idx := 0
	var kind := ""
	var style := 3
	var layer := 7
	var rank := 0
	var drivable := false
	var sidewalks := false
	var water := false
	var dead := false                  ## its tile was unloaded (streamed worlds)
	var pts := PackedVector2Array()
	var s := PackedFloat32Array()      ## arclength per point
	var width := 6.0
	var lanes := 0
	var oneway := false
	var bridge := false
	var tunnel := false
	var name := ""
	var ref := ""
	var s0 := 0.0                      ## tile piece: arclength of its start along the whole way
	var wpts := PackedVector2Array()   ## relief, waterways: resampled line (osm_elev.apply_water)
	var wlev := PackedFloat32Array()   ## its water level per point (never rises downstream)

## A unit of content the builders work on: the whole map (single file) or one tile.
class Src:
	var key := Vector2i.ZERO
	var tiled := false
	var rect := Rect2()
	var doc: Dictionary = {}
	var roads: Array[Road] = []        ## Road objects of this unit
	var junction_keys: Array = []      ## junction keys inside this unit
	var node: Node3D                   ## parent of Ground/Roads/Buildings/Props
	var segs := PackedInt32Array()
	var sides := PackedInt32Array()
	var ready := false                 ## fully built

var doc: Dictionary = {}
var bounds := Rect2()
var radius := 700.0
var place_name := ""
## Streamed world (tiles) instead of a single circular map.
var tiled := false
var tile_size := OsmTiles.SIZE
## Built tiles: Vector2i -> Src.
var tiles := {}
## Max ms of building work per frame (lower it while people drive).
var slice_ms := SLICE_MS
## Longest work between two yields (ms) and where it ended (debug builds), for tests.
var slice_max_ms := 0
var slice_max_at := ""

## Processed data shared with the builders.
var roads: Array[Road] = []
## Street-lamp heads (x, 0, z) of every built tile; Vicenza Underground lights the nearest at night.
var lamp_heads := PackedVector3Array()
## Optional: func(p: Vector2) -> bool, true where nothing may be built (the race course).
var keepout := Callable()
var skip_buildings := {}       ## OSM building ids not to extrude (custom landmark models, landmarks.gd)
## node key (Vector2i, decimetres) -> Array of [road_idx, point_idx]
var nodes := {}
## Junctions: node key -> {"p": Vector2, "arms": Array of [road_idx, point_idx, dir Vector2]}
var junctions := {}

var _seg_a := PackedVector2Array()
var _seg_b := PackedVector2Array()
var _seg_road := PackedInt32Array()
var _seg_hash := {}  # Vector2i -> PackedInt32Array
var _side_a := PackedVector2Array()
var _side_b := PackedVector2Array()
var _side_hash := {}  # Vector2i -> PackedInt32Array
var _slice_t := 0
var _spawn := Transform3D()
var _cur: Src                        ## unit being built (sidewalk registration)
var _busy := false                   ## a tile is being added (they are serialized)
var _far: MeshInstance3D
var _far_mat: ShaderMaterial
var _ground_body: StaticBody3D
var _far_cache := {}                 ## Vector3i(tx, tz, cells) -> [verts, normals] (relief)
## Real relief (streamed worlds): DEM heights, scripts/geo/osm_elev.gd. Inactive = flat.
var elev: Elev


func _init() -> void:
	add_to_group("world_query")
	elev = Elev.new()
	elev.name = "Elev"
	add_child(elev)


func _notification(what: int) -> void:
	# Materials/meshes shared by every tile live in the builders' statics: release them with
	# the world (nothing left behind at exit; the next world makes fresh ones).
	if what == NOTIFICATION_PREDELETE:
		Ground.clear_shared()
		Roads.clear_shared()
		Buildings.clear_shared()
		Props.clear_shared()


# --- Public API --------------------------------------------------------------

func build(d: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	doc = d
	radius = float(d.get("radius", 700.0))
	place_name = str(d.get("name", ""))
	bounds = Rect2(-radius, -radius, radius * 2.0, radius * 2.0)
	_slice_t = Time.get_ticks_msec()
	progress.emit(0.0, "Strade")
	var src := Src.new()
	src.doc = d
	src.node = self
	src.rect = bounds.grow(CLIP_MARGIN)
	_parse_roads(src)
	await _index_src(src)
	src.junction_keys = junctions.keys()
	_compute_spawn()
	print("osm_world: network %d roads, %d junctions in %d ms" % [roads.size(), junctions.size(), Time.get_ticks_msec() - t0])
	await _slice()
	await _build_src(src, func(f: float, label: String) -> void:
		progress.emit(f, label)
		print("osm_world: %s at %d ms" % [label, Time.get_ticks_msec() - t0]))
	_build_walls()
	print("osm_world: built in %d ms" % (Time.get_ticks_msec() - t0))
	progress.emit(1.0, "Pronto")
	built.emit()


## Streamed world: header (manifest: name, center, tile, spawn) + the first tiles.
func build_tiled(manifest: Dictionary, first_tiles: Array) -> void:
	var t0 := Time.get_ticks_msec()
	tiled = true
	doc = manifest
	radius = 0.0
	tile_size = float(manifest.get("tile", OsmTiles.SIZE))
	place_name = str(manifest.get("name", ""))
	_slice_t = Time.get_ticks_msec()
	progress.emit(0.0, "Rilievo")
	var c: Dictionary = manifest.get("center", {})
	elev.setup(float(c.get("lat", 0.0)), float(c.get("lon", 0.0)), tile_size)
	if c.has("lat") and is_inside_tree():
		var near := Rect2()
		var first := true
		for td: Dictionary in first_tiles:
			var r := OsmTiles.rect_of(OsmTiles.parse_key(str(td.get("tile", ""))), tile_size)
			near = r if first else near.merge(r)
			first = false
		if not first:
			await elev.ensure(near.grow(tile_size * 0.5), near.grow(tile_size * FAR_RING))
	progress.emit(0.02, "Strade")
	_build_global_ground()
	var srcs: Array[Src] = []
	for td: Dictionary in first_tiles:
		var src := _make_tile_src(td)
		if src == null or tiles.has(src.key):
			continue
		_parse_roads(src)
		await _index_src(src)
		tiles[src.key] = src
		srcs.append(src)
		await elev.prepare_tile(src.key, self)
		await _apply_water(src)
		await _slice()
	_compute_spawn()
	_update_bounds()
	print("osm_world: tiled network %d roads, %d junctions, %d tiles in %d ms" % [roads.size(), junctions.size(),
		srcs.size(), Time.get_ticks_msec() - t0])
	for i in srcs.size():
		var src := srcs[i]
		var base := float(i) / srcs.size()
		await _build_src(src, func(f: float, label: String) -> void:
			progress.emit(base + f / srcs.size(), label))
	var tf := Time.get_ticks_msec()
	_rebuild_far()
	_prof("far", tf)
	print("osm_world: built %d tiles in %d ms %s" % [srcs.size(), Time.get_ticks_msec() - t0, prof])
	progress.emit(1.0, "Pronto")
	for src in srcs:
		src.ready = true
		tile_added.emit(src.key, src.rect)
	built.emit()


## Streamed world: add one tile (decoded tile doc). Calls are serialized; returns the
## tile's rect (empty when it was already there or invalid).
func add_tile(td: Dictionary) -> Rect2:
	while _busy:
		await get_tree().process_frame
	var src := _make_tile_src(td)
	if src == null or tiles.has(src.key) or not is_inside_tree():
		return Rect2()
	_busy = true
	_slice_t = Time.get_ticks_msec()
	await elev.ensure(src.rect.grow(tile_size * 0.5), src.rect.grow(tile_size * FAR_RING))
	await elev.prepare_tile(src.key, self)
	tiles[src.key] = src
	_parse_roads(src)
	await _index_src(src)
	await _apply_water(src)
	await _slice()
	await _build_src(src, Callable())
	_update_bounds()
	_rebuild_far()
	src.ready = true
	_busy = false
	tile_added.emit(src.key, src.rect)
	return src.rect


## Streamed world: drop a built tile (meshes, colliders, its part of the network).
func remove_tile(key: Vector2i) -> void:
	while _busy:  # never pull roads/junctions from under a builder
		await get_tree().process_frame
	var src: Src = tiles.get(key)
	if src == null:
		return
	tiles.erase(key)
	var touched := {}
	for r: Road in src.roads:
		r.dead = true
		if r.water:
			continue
		for p in r.pts:
			touched[_key(p)] = true
	for k: Vector2i in touched:
		var occ: Array = nodes.get(k, [])
		occ = occ.filter(func(o: Array) -> bool: return not roads[o[0]].dead)
		if occ.is_empty():
			nodes.erase(k)
		else:
			nodes[k] = occ
		_update_junction(k)
	for i in src.segs:
		_seg_a[i] = DEAD
		_seg_b[i] = DEAD
		_seg_road[i] = -1
	for i in src.sides:
		_side_a[i] = DEAD
		_side_b[i] = DEAD
	if is_instance_valid(src.node):
		src.node.queue_free()
	elev.drop_tile(key)
	_update_bounds()
	_rebuild_far()


func has_tile(key: Vector2i) -> bool:
	return tiles.has(key)


func is_busy() -> bool:
	return _busy


## Distance (m) from (x, z) to the nearest place without content (unbuilt tile, or the
## boundary of a single map), searched up to `max_d`. 0 when standing in it.
func edge_distance(x: float, z: float, max_d := 1600.0) -> float:
	var p := Vector2(x, z)
	if not tiled:
		return maxf(radius + WALL_MARGIN - p.length(), 0.0)
	var best := max_d
	for k in OsmTiles.keys_near(p, max_d, tile_size):
		if not tiles.has(k) or not tiles[k].ready:
			best = minf(best, OsmTiles.rect_dist(OsmTiles.rect_of(k, tile_size), p))
	return best


## Single maps keep content inside the circle (+margin); tiles are pre-clipped.
func in_area(p: Vector2, margin := 30.0) -> bool:
	return tiled or p.length() <= radius + margin


## Ground height: terrain relief (0 when flat) plus the sidewalk top where there is one.
func height_at(x: float, z: float) -> float:
	return elev.height(x, z) + flat_height_at(x, z)


## Height over the (flat) local ground: SIDEWALK_H on a sidewalk, else 0. Builders place
## things with it and osm_elev.gd lifts them onto the relief afterwards.
func flat_height_at(x: float, z: float) -> float:
	var p := Vector2(x, z)
	var ids: Variant = _side_hash.get(_cell(p))
	if ids != null:
		var hw := SIDEWALK_W * 0.5
		for i: int in ids:
			if _seg_dist(p, _side_a[i], _side_b[i]) < hw:
				return SIDEWALK_H
	return 0.0


func normal_at(x: float, z: float) -> Vector3:
	return elev.normal(x, z)


## Distance (m) to the nearest drivable road centreline; 1000 if none within ~60 m.
func trail_distance_at(x: float, z: float) -> float:
	var hit := _nearest(Vector2(x, z), true, false, 3)
	return hit[1]


## Name of the nearest named road within 25 m, else "".
func street_name_at(x: float, z: float) -> String:
	var hit := _nearest(Vector2(x, z), false, true, 1)
	if hit[0] < 0 or hit[1] > 25.0:
		return ""
	return roads[hit[0]].name


## Distance (m) from (x, z) to the nearest drivable/pedestrian road EDGE
## (negative = on the carriageway). 30 if nothing is close.
func road_clearance(x: float, z: float, pedestrian := true) -> float:
	var p := Vector2(x, z)
	var c := _cell(p)
	var best := 30.0
	for cy in range(c.y - 1, c.y + 2):
		for cx in range(c.x - 1, c.x + 2):
			var ids: Variant = _seg_hash.get(Vector2i(cx, cy))
			if ids == null:
				continue
			for i: int in ids:
				var ri := _seg_road[i]
				if ri < 0:
					continue
				var r: Road = roads[ri]
				if not r.drivable and (r.kind != "pedestrian" or not pedestrian):
					continue
				best = minf(best, _seg_dist(p, _seg_a[i], _seg_b[i]) - r.width * 0.5)
	return best


func spawn_transform() -> Transform3D:
	return _spawn


## A spawn-like transform on the biggest road near the centre (testing/autodrive).
func main_road_transform() -> Transform3D:
	var best: Road = null
	var best_score := -INF
	for r in roads:
		if r.dead or not r.drivable or r.pts.size() < 2:
			continue
		var mid := r.pts[r.pts.size() / 2]
		var score := r.rank * 120.0 - mid.length()
		if score > best_score:
			best_score = score
			best = r
	if best == null:
		return _spawn
	var i := maxi(best.pts.size() / 2, 1)
	var a := best.pts[i - 1]
	var b := best.pts[i]
	var p := (a + b) * 0.5
	var dir := Vector3(b.x - a.x, 0, b.y - a.y).normalized()
	var right := Vector3(-dir.z, 0, dir.x)
	var at := Vector3(p.x, 0.0, p.y) + right * 0.75
	at.y = height_at(at.x, at.z) + 1.2
	return Transform3D(Basis.looking_at(dir, Vector3.UP, true), at)


## Drivable out-and-back route for autopilot/testing: from the spawn it follows
## connected roads both ways (preferring straight on and bigger roads), keeps
## right, U-turns at the ends. Resampled every metre (car.gd autopilot_path).
func autopilot_route(length := 1400.0, from: Transform3D = _spawn) -> PackedVector3Array:
	var start := Vector2(from.origin.x, from.origin.z)
	var fwd := Vector2(from.basis.z.x, from.basis.z.z)
	var hit := _nearest(start, true, false, 2)
	if hit[0] < 0:
		return PackedVector3Array()
	var r: Road = roads[hit[0]]
	var k := _closest_index(r, start)
	var dir := 1 if (k + 1 < r.pts.size() and (r.pts[k + 1] - r.pts[k]).dot(fwd) > 0.0) or k == 0 else -1
	var visited := {}
	var ahead := _walk(r, k, dir, length * 0.7, visited)
	var behind := _walk(r, k, -dir, length * 0.3, visited)
	behind.reverse()
	var path := behind
	if path.size() > 0 and ahead.size() > 0:
		path.remove_at(path.size() - 1)
	path.append_array(ahead)
	if path.size() < 2:
		return PackedVector3Array()
	# Out on the right, back on the other side; small offset: old towns are narrow.
	var out := _offset_line(path, 0.75)
	var back := path.duplicate()
	back.reverse()
	out.append_array(_offset_line(back, 0.75))
	var res := _resample3(out, 1.0)
	if elev.active:
		for i in res.size():
			res[i].y = elev.height(res[i].x, res[i].z)
	return res


## Road centreline ahead of a transform (x/z of its origin, along +Z), following
## connected roads like autopilot_route(). Points every few metres or more.
func route_ahead(from: Transform3D, length: float) -> PackedVector2Array:
	var start := Vector2(from.origin.x, from.origin.z)
	var fwd := Vector2(from.basis.z.x, from.basis.z.z)
	var hit := _nearest(start, true, false, 2)
	if hit[0] < 0:
		return PackedVector2Array()
	var r: Road = roads[hit[0]]
	var k := _closest_index(r, start)
	var dir := 1 if (k + 1 < r.pts.size() and (r.pts[k + 1] - r.pts[k]).dot(fwd) > 0.0) or k == 0 else -1
	var path := _walk(r, k, dir, length, {})
	var dense := PackedVector2Array()
	for v in _resample3(path, 2.0):
		dense.append(Vector2(v.x, v.z))
	return dense


func _walk(r: Road, k: int, dir: int, length: float, visited: Dictionary) -> PackedVector2Array:
	var path := PackedVector2Array([r.pts[k]])
	var total := 0.0
	while total < length:
		var j := k + dir
		var heading := Vector2.ZERO
		if j >= 0 and j < r.pts.size():
			total += r.pts[j].distance_to(r.pts[k])
			heading = (r.pts[j] - r.pts[k]).normalized()
			path.append(r.pts[j])
			visited[Vector2i(r.idx, mini(j, k))] = true
			k = j
		else:
			heading = (r.pts[k] - r.pts[k - dir]).normalized()
		var key := _key(r.pts[k])
		if not junctions.has(key) and k + dir >= 0 and k + dir < r.pts.size():
			continue
		var nxt := []
		var best_score := -1.2
		for occ: Array in nodes.get(key, []):
			var o: Road = roads[occ[0]]
			if o.dead or not o.drivable or o.rank < 1:
				continue
			for sd: int in [-1, 1]:
				var nj: int = occ[1] + sd
				if nj < 0 or nj >= o.pts.size() or visited.has(Vector2i(o.idx, mini(nj, occ[1]))):
					continue
				var nd := (o.pts[nj] - o.pts[occ[1]]).normalized()
				var score := nd.dot(heading) + o.rank * 0.4 + (0.3 if o.idx == r.idx else 0.0)
				var pos := r.pts[k]
				if not tiled and pos.length() > radius * 0.6:
					score += 0.4 * nd.dot(-pos.normalized())
				if score > best_score:
					best_score = score
					nxt = [occ[0], occ[1], sd]
		if nxt.is_empty():
			break
		r = roads[nxt[0]]
		k = nxt[1]
		dir = nxt[2]
	return path


# --- Network -----------------------------------------------------------------

func _make_tile_src(td: Dictionary) -> Src:
	var k := OsmTiles.parse_key(str(td.get("tile", "")))
	if absi(k.x) > 4000:
		return null
	var src := Src.new()
	src.key = k
	src.tiled = true
	src.doc = td
	src.rect = OsmTiles.rect_of(k, tile_size)
	var n := Node3D.new()
	n.name = "Tile_%d_%d" % [k.x, k.y]
	add_child(n)
	src.node = n
	return src


## Doc roads of `src` -> Road objects appended to the global list (single maps: clipped to
## the circle; tiles come pre-clipped to their rect).
func _parse_roads(src: Src) -> void:
	var lim := radius + CLIP_MARGIN
	for rd: Dictionary in src.doc.get("roads", []):
		var kind := str(rd.get("kind", ""))
		var water := kind.begins_with("waterway")
		if not water and not KINDS.has(kind):
			continue
		var raw := PackedVector2Array()
		for p: Array in rd.get("pts", []):
			raw.append(Vector2(float(p[0]), float(p[1])))
		for piece in ([raw] if src.tiled else _clip_line(raw, lim)):
			if piece.size() < 2:
				continue
			var r := Road.new()
			r.idx = roads.size()
			r.kind = kind
			r.water = water
			if water:
				r.style = 20
				r.layer = 4
			else:
				var info: Array = KINDS[kind]
				r.style = info[0]
				r.layer = info[1]
				r.rank = info[2]
				r.drivable = info[3]
				r.sidewalks = info[4]
			r.pts = piece
			r.width = maxf(1.0, float(rd.get("width", 6.0)) if rd.get("width") != null else 6.0)
			r.lanes = int(rd.get("lanes")) if rd.get("lanes") != null else 0
			r.oneway = bool(rd.get("oneway", false))
			r.bridge = bool(rd.get("bridge", false))
			r.tunnel = bool(rd.get("tunnel", false))
			r.name = str(rd.get("name")) if rd.get("name") != null else ""
			r.ref = str(rd.get("ref")) if rd.get("ref") != null else ""
			r.s0 = float(rd.get("s0", 0.0)) if src.tiled and rd.get("s0") != null else 0.0
			if r.bridge and not water:
				r.layer = 11
			if r.tunnel:
				continue  # underground: not rendered in v1
			_arclength(r)
			roads.append(r)
			src.roads.append(r)


static func _arclength(r: Road) -> void:
	r.s.resize(r.pts.size())
	var acc := 0.0
	r.s[0] = 0.0
	for i in range(1, r.pts.size()):
		acc += r.pts[i].distance_to(r.pts[i - 1])
		r.s[i] = acc


## Splits a polyline into the pieces inside the circle of radius lim.
static func _clip_line(pts: PackedVector2Array, lim: float) -> Array:
	var out := []
	var cur := PackedVector2Array()
	for i in pts.size():
		var p := pts[i]
		var inside := p.length() <= lim
		if inside:
			if cur.is_empty() and i > 0:
				cur.append(_circle_cross(pts[i - 1], p, lim))
			cur.append(p)
		elif not cur.is_empty():
			cur.append(_circle_cross(pts[i - 1], p, lim))
			out.append(cur)
			cur = PackedVector2Array()
	if cur.size() >= 2:
		out.append(cur)
	return out


static func _circle_cross(a: Vector2, b: Vector2, r: float) -> Vector2:
	# point on segment a-b at distance r from the origin (one inside, one outside)
	var lo := 0.0
	var hi := 1.0
	var a_in := a.length() <= r
	for _k in 20:
		var m := (lo + hi) * 0.5
		if (a.lerp(b, m).length() <= r) == a_in:
			lo = m
		else:
			hi = m
	return a.lerp(b, lo)


static func _key(p: Vector2) -> Vector2i:
	return Vector2i(roundi(p.x * 10.0), roundi(p.y * 10.0))


## Adds the roads of `src` to the global network: node index, junctions (recomputed where
## the new roads touch, so a junction across a border sees both tiles), segment hash.
func _index_src(src: Src) -> void:
	var touched := {}
	var n := 0
	for r: Road in src.roads:
		if r.water:
			continue
		for i in r.pts.size():
			var key := _key(r.pts[i])
			if not nodes.has(key):
				nodes[key] = []
			nodes[key].append([r.idx, i])
			touched[key] = true
		n += 1
		if n % 200 == 0:
			await _slice()
	for key: Vector2i in touched:
		_update_junction(key)
		if junctions.has(key) and (not src.tiled or src.rect.has_point(junctions[key]["p"])):
			src.junction_keys.append(key)
	await _slice()
	# Spatial hash of road segments (queries).
	for r: Road in src.roads:
		if r.water:
			continue
		for i in range(1, r.pts.size()):
			var id := _seg_a.size()
			_seg_a.append(r.pts[i - 1])
			_seg_b.append(r.pts[i])
			_seg_road.append(r.idx)
			src.segs.append(id)
			_hash_segment(_seg_hash, r.pts[i - 1], r.pts[i], id)
		n += 1
		if n % 200 == 0:
			await _slice()


func _update_junction(key: Vector2i) -> void:
	var occ: Array = nodes.get(key, [])
	if occ.size() < 2:
		junctions.erase(key)
		return
	var arms := []
	for o: Array in occ:
		var r: Road = roads[o[0]]
		var i: int = o[1]
		if i > 0:
			arms.append([r.idx, i, (r.pts[i - 1] - r.pts[i]).normalized()])
		if i < r.pts.size() - 1:
			arms.append([r.idx, i, (r.pts[i + 1] - r.pts[i]).normalized()])
	if arms.size() >= 3:
		junctions[key] = {"p": roads[occ[0][0]].pts[occ[0][1]], "arms": arms}
	else:
		junctions.erase(key)


## True when p lies on the border of a tile (a road piece cut there continues in the
## neighbour: no end cap, no curb end face).
func on_tile_border(p: Vector2) -> bool:
	if not tiled:
		return false
	var h := tile_size * 0.5
	var fx := absf(fposmod(p.x + h, tile_size))
	var fz := absf(fposmod(p.y + h, tile_size))
	return minf(fx, tile_size - fx) < 0.02 or minf(fz, tile_size - fz) < 0.02


## Sidewalk segments (registered by osm_roads.gd) for height_at().
func add_sidewalk_segment(a: Vector2, b: Vector2) -> void:
	var id := _side_a.size()
	_side_a.append(a)
	_side_b.append(b)
	if _cur:
		_cur.sides.append(id)
	_hash_segment(_side_hash, a, b, id, SIDEWALK_W)


func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / HASH_CELL), floori(p.y / HASH_CELL))


func _hash_segment(h: Dictionary, a: Vector2, b: Vector2, id: int, pad := 0.0) -> void:
	var c0 := _cell(Vector2(minf(a.x, b.x) - pad, minf(a.y, b.y) - pad))
	var c1 := _cell(Vector2(maxf(a.x, b.x) + pad, maxf(a.y, b.y) + pad))
	for cy in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var c := Vector2i(cx, cy)
			if not h.has(c):
				h[c] = PackedInt32Array()
			var arr: PackedInt32Array = h[c]
			arr.append(id)
			h[c] = arr


static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	var t := 0.0 if l2 < 1e-9 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## [road_idx, distance] of the nearest matching road segment within `rings` cells.
func _nearest(p: Vector2, drivable_only: bool, named_only: bool, rings: int) -> Array:
	var c := _cell(p)
	var best := -1
	var best_d := 1000.0
	for ring in rings + 1:
		for cy in range(c.y - ring, c.y + ring + 1):
			for cx in range(c.x - ring, c.x + ring + 1):
				if maxi(absi(cx - c.x), absi(cy - c.y)) != ring:
					continue
				var ids: Variant = _seg_hash.get(Vector2i(cx, cy))
				if ids == null:
					continue
				for i: int in ids:
					var ri := _seg_road[i]
					if ri < 0:
						continue
					var r: Road = roads[ri]
					if drivable_only and not r.drivable:
						continue
					if named_only and r.name == "":
						continue
					var d := _seg_dist(p, _seg_a[i], _seg_b[i])
					if not r.drivable:
						d += 2.0  # prefer the street over its sidewalk/footway
					if d < best_d:
						best_d = d
						best = ri
		# Anything found within this ring radius is exact enough.
		if best >= 0 and best_d <= ring * HASH_CELL:
			break
	return [best, best_d]


static func _closest_index(r: Road, p: Vector2) -> int:
	var best := 0
	var bd := INF
	for i in r.pts.size():
		var d := r.pts[i].distance_squared_to(p)
		if d < bd:
			bd = d
			best = i
	return best


func _compute_spawn() -> void:
	var sp: Dictionary = doc.get("spawn", {})
	var p := Vector2(float(sp.get("x", 0.0)), float(sp.get("z", 0.0)))
	var h := float(sp.get("heading", 0.0))
	var dir := Vector3(sin(h), 0.0, cos(h))
	# Snap onto the nearest drivable road if the doc point is a bit off.
	var hit := _nearest(p, true, false, 2)
	if hit[0] >= 0 and hit[1] > 2.0 and hit[1] < 40.0:
		var r: Road = roads[hit[0]]
		var best := p
		var bd := INF
		for i in range(1, r.pts.size()):
			var q := Geometry2D.get_closest_point_to_segment(p, r.pts[i - 1], r.pts[i])
			if q.distance_to(p) < bd:
				bd = q.distance_to(p)
				best = q
		p = best
	_spawn = Transform3D(Basis.looking_at(dir, Vector3.UP, true), Vector3(p.x, height_at(p.x, p.y) + 1.2, p.y))


static func _offset_line(pts: PackedVector2Array, off: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in pts.size():
		var d := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		# Right-hand side when looking along d, with x east / z south: (-d.y, d.x).
		out.append(pts[i] + Vector2(-d.y, d.x) * off)
	return out


static func _resample3(pts: PackedVector2Array, step: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.append(Vector3(pts[0].x, 0.0, pts[0].y))
	var carry := 0.0
	for k in range(1, pts.size()):
		var a := pts[k - 1]
		var b := pts[k]
		var seg := a.distance_to(b)
		if seg < 1e-4:
			continue
		var d := step - carry
		while d <= seg:
			var q := a.lerp(b, d / seg)
			out.append(Vector3(q.x, 0.0, q.y))
			d += step
		carry = seg - (d - step)
	return out


## Relief: level lakes / downhill streams of a tile, before its ground is built (osm_elev.gd).
func _apply_water(src: Src) -> void:
	if not elev.active or not src.tiled:
		return
	var polys := []
	for a: Dictionary in src.doc.get("areas", []):
		if str(a.get("kind", "")) != "water":
			continue
		var raw := PackedVector2Array()
		for p: Array in a.get("pts", []):
			raw.append(Vector2(float(p[0]), float(p[1])))
		raw = Ground.clean_poly(raw)
		if raw.size() >= 3:
			polys.append(raw)
	var rivers := []
	for r: Road in src.roads:
		if r.water and r.pts.size() >= 2:
			rivers.append(r)
	await elev.apply_water(src.key, polys, rivers, self)


# --- Builders ------------------------------------------------------------------

## Ground, roads, buildings, props of one unit under src.node. `report(f, label)` or empty.
func _build_src(src: Src, report: Callable) -> void:
	_cur = src
	if report.is_valid():
		report.call(0.08, "Terreno")
	var ground := Ground.new()
	ground.name = "Ground"
	src.node.add_child(ground)
	var t := Time.get_ticks_msec()
	await ground.build(self, src)
	if not is_instance_valid(src.node):
		_cur = null
		return
	t = _prof("ground", t)
	await elev.lift_tree(ground, self)
	t = _prof("lift", t)
	if src.tiled:
		var tb := elev.tile_body(src.key)
		if tb:
			src.node.add_child(tb)
			_update_safety_plane()
	if report.is_valid():
		report.call(0.25, "Strade")
	var rb := Roads.new()
	rb.name = "Roads"
	src.node.add_child(rb)
	await rb.build(self, src)
	t = _prof("roads", t)
	await elev.lift_tree(rb, self)
	t = _prof("lift", t)
	if report.is_valid():
		report.call(0.45, "Edifici")
	var bb := Buildings.new()
	bb.name = "Buildings"
	src.node.add_child(bb)
	await bb.build(self, src)
	t = _prof("buildings", t)
	if report.is_valid():
		report.call(0.75, "Segnali e alberi")
	var pb := Props.new()
	pb.name = "Props"
	src.node.add_child(pb)
	await pb.build(self, src)
	t = _prof("props", t)
	await elev.lift_tree(pb, self)
	_prof("lift", t)
	_cur = null


## Wall-clock ms per build stage (summed over tiles; printed with the tiled build summary).
var prof := {}
func _prof(stage: String, t0: int) -> int:
	var now := Time.get_ticks_msec()
	prof[stage] = int(prof.get(stage, 0)) + now - t0
	return now


func _update_bounds() -> void:
	if not tiled:
		return
	var first := true
	for k: Vector2i in tiles:
		var r: Rect2 = tiles[k].rect
		bounds = r if first else bounds.merge(r)
		first = false


# --- Frame slicing -------------------------------------------------------------

## Call often from builders: yields a frame when the slice budget is used up.
func slice() -> void:
	await _slice()


func _slice() -> void:
	var spent := Time.get_ticks_msec() - _slice_t
	if spent < slice_ms:
		return
	if spent > slice_max_ms and tiled:  # diagnostics (--stream-test): longest unsliced step
		slice_max_ms = spent
		var st := get_stack()
		slice_max_at = "%s:%d" % [str(st[2].source).get_file(), st[2].line] if st.size() > 2 else "?"
	if is_inside_tree():
		await get_tree().process_frame
	_slice_t = Time.get_ticks_msec()


# --- Boundary --------------------------------------------------------------------

func _build_walls() -> void:
	var body := StaticBody3D.new()
	body.name = "Bounds"
	var r := radius + WALL_MARGIN
	var n := 64
	var seg_len := TAU * r / n + 2.0
	for k in n:
		var a := TAU * (k + 0.5) / n
		var box := BoxShape3D.new()
		box.size = Vector3(seg_len, 60.0, 3.0)
		var cs := CollisionShape3D.new()
		cs.shape = box
		cs.position = Vector3(cos(a) * r, 25.0, sin(a) * r)
		cs.rotation.y = -a + PI * 0.5
		body.add_child(cs)
	add_child(body)


## Streamed worlds: one infinite ground collider (no walls anywhere) + the far ground mesh.
func _build_global_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "GroundBody"
	var cs := CollisionShape3D.new()
	cs.shape = WorldBoundaryShape3D.new()
	body.add_child(cs)
	add_child(body)
	_ground_body = body
	_update_safety_plane()
	var img := Image.create(1, 1, false, Image.FORMAT_L8)
	_far_mat = ShaderMaterial.new()
	_far_mat.shader = GROUND_SHADER
	_far_mat.set_shader_parameter("density_tex", ImageTexture.create_from_image(img))
	_far_mat.set_shader_parameter("radius", 1.0e6)
	_far = MeshInstance3D.new()
	_far.name = "FarGround"
	_far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_far)


## With relief the tiles carry their own HeightMapShape3D: the infinite plane only catches
## anything that slips through, well below the lowest loaded ground.
func _update_safety_plane() -> void:
	if _ground_body and elev.active:
		_ground_body.position.y = elev.min_height() - 40.0


## Plain countryside ground on every tile cell around the built ones that has no tile yet
## (the tile grounds own their cells: no overlap, no z-fighting).
func _rebuild_far() -> void:
	if _far == null or tiles.is_empty():
		return
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := -lo
	for k: Vector2i in tiles:
		lo = Vector2i(mini(lo.x, k.x), mini(lo.y, k.y))
		hi = Vector2i(maxi(hi.x, k.x), maxi(hi.y, k.y))
	lo -= Vector2i(FAR_RING, FAR_RING)
	hi += Vector2i(FAR_RING, FAR_RING)
	var m := Mesh3.new()
	for tz in range(lo.y, hi.y + 1):
		for tx in range(lo.x, hi.x + 1):
			if tiles.has(Vector2i(tx, tz)):
				continue
			var r := OsmTiles.rect_of(Vector2i(tx, tz), tile_size)
			if elev.active:
				# Finer next to the built tiles (seams), coarse far away.
				var ring := 99
				for k: Vector2i in tiles:
					ring = mini(ring, maxi(absi(k.x - tx), absi(k.y - tz)))
				_far_tile(m, Vector2i(tx, tz), r, 16 if ring <= 1 else (8 if ring <= 3 else 4))
				continue
			var a := Vector3(r.position.x, 0, r.position.y)
			m.quad(a, a + Vector3(r.size.x, 0, 0), a + Vector3(r.size.x, 0, r.size.y), a + Vector3(0, 0, r.size.y), Vector3.UP, Color.WHITE)
	_far.mesh = m.commit(null, _far_mat)


## Relief: a far tile as an n x n grid following the DEM (cached: depends only on the key),
## sunk a little so it never pokes through the detailed tile ground at the seams.
func _far_tile(m: Mesh3, k: Vector2i, r: Rect2, n: int) -> void:
	var ck := Vector3i(k.x, k.y, n)
	if not _far_cache.has(ck):
		var step := r.size.x / n
		var hs := PackedFloat32Array()
		hs.resize((n + 1) * (n + 1))
		for j in n + 1:
			for i in n + 1:
				hs[j * (n + 1) + i] = elev.height(r.position.x + i * step, r.position.y + j * step) - 0.3
		var v := PackedVector3Array()
		var nn := PackedVector3Array()
		for j in n:
			for i in n:
				var q := [Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i + 1, j + 1), Vector2i(i, j + 1)]
				var p := []
				for c: Vector2i in q:
					p.append(Vector3(r.position.x + c.x * step, hs[c.y * (n + 1) + c.x], r.position.y + c.y * step))
				var nrm := ((p[2] - p[0]) as Vector3).cross(p[1] - p[0]).normalized()
				if nrm.y < 0.0:
					nrm = -nrm
				# Godot front faces are clockwise seen from above (+Y): a, b, c with x east / z south.
				for idx: int in [0, 1, 2, 0, 2, 3]:
					v.append(p[idx])
					nn.append(nrm)
		_far_cache[ck] = [v, nn]
	var cached: Array = _far_cache[ck]
	m.verts.append_array(cached[0])
	m.normals.append_array(cached[1])
	var cnt: int = (cached[0] as PackedVector3Array).size()
	var cols := PackedColorArray()
	cols.resize(cnt)
	cols.fill(Color.WHITE)
	m.colors.append_array(cols)
	var z := PackedVector2Array()
	z.resize(cnt)
	m.uvs.append_array(z)
	m.uv2s.append_array(z)


## Minimap (scripts/ui/minimap.gd): roads, areas and buildings overlapping world-space `rect`
## (format in scripts/ui/minimap_source.gd). Streamed worlds: the loaded tiles' docs (pieces are
## clipped at tile borders, so they join on the minimap too); WorldManager.world_extended(rect)
## fires per added tile.
func minimap_features(rect: Rect2) -> Dictionary:
	if not tiled:
		return MinimapSource.features_from_doc(doc, rect)
	var out := {"areas": [], "lines": [], "buildings": []}
	for src: Src in tiles.values():
		if not src.rect.intersects(rect):
			continue
		var f := MinimapSource.features_from_doc(src.doc, rect)
		out.areas.append_array(f.areas)
		out.lines.append_array(f.lines)
		out.buildings.append_array(f.buildings)
	return out
