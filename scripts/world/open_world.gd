extends Node3D
## Vicenza centro as the battlefield: the baked OSM tiles (data/map/) built by ciamioncino's world
## builder (scripts/geo/osm_world.gd), streamed around a focus node (the player, on foot or
## in a car). Also the road-network helpers the traffic, the police and the pedestrians use.
##
##   var w := OpenWorld.new(); add_child(w); await w.build(Vector3.ZERO); w.focus = player

signal loading(fraction: float, label: String)

const OsmWorld := preload("res://scripts/geo/osm_world.gd")
const Landmarks := preload("res://scripts/world/landmarks.gd")
const OsmTiles := preload("res://scripts/geo/osm_tiles.gd")
const MANIFEST := "res://data/map/manifest.json"
const TILES := "res://data/map/tiles/%s.json.gz"

const NEAR := 620.0        ## tiles within this of the focus are built
const DROP := 980.0        ## …and dropped past this
const FIRST := 520.0       ## built before play starts

var world: Node3D
var focus: Node3D
var manifest := {}
var bounds := Rect2()       ## playable area (x, z)

var _want := {}
var _queue: Array[String] = []
var _streaming := false
var _building := ""
var _t := 0.0


func build(start: Vector3) -> void:
	manifest = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var b: Array = manifest.get("bounds", [-1600, -1600, 1600, 1600])
	bounds = Rect2(Vector2(b[0], b[1]), Vector2(b[2] - b[0], b[3] - b[1]))
	world = OsmWorld.new()
	world.name = "Town"
	add_child(world)
	world.skip_buildings = Landmarks.skip_ids()
	world.progress.connect(func(f: float, label: String) -> void: loading.emit(f, label))
	var first: Array = []
	for k in _keys_near(start, FIRST):
		var d: Variant = _load_tile(k)
		if d is Dictionary:
			first.append(d)
			_want[k] = true
	await world.build_tiled(manifest, first)
	loading.emit(1.0, "Pronto")


func _keys_near(p: Vector3, d: float) -> Array[String]:
	var out: Array[String] = []
	for k in OsmTiles.keys_near(Vector2(p.x, p.z), d):
		var s := OsmTiles.key_str(k)
		if FileAccess.file_exists(TILES % s):
			out.append(s)
	out.sort_custom(func(a: String, bb: String) -> bool:
		return OsmTiles.rect_dist(OsmTiles.rect_of(OsmTiles.parse_key(a)), Vector2(p.x, p.z)) \
			< OsmTiles.rect_dist(OsmTiles.rect_of(OsmTiles.parse_key(bb)), Vector2(p.x, p.z)))
	return out


func _load_tile(key: String) -> Variant:
	var gz := FileAccess.get_file_as_bytes(TILES % key)
	if gz.is_empty():
		return null
	var body := gz.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var d: Variant = JSON.parse_string(body.get_string_from_utf8())
	return d


func _process(delta: float) -> void:
	_t += delta
	if world == null or focus == null or not is_instance_valid(focus):
		return
	if int(_t * 2.0) == int((_t - delta) * 2.0):
		return
	var p := focus.global_position
	var wanted := {}
	for k in _keys_near(p, NEAR):
		wanted[k] = true
		if not _want.has(k):
			_want[k] = true
			_queue.append(k)
	for key: Vector2i in world.tiles.keys():
		var ks := OsmTiles.key_str(key)
		if wanted.has(ks) or ks == _building or _queue.has(ks):
			continue
		if OsmTiles.rect_dist(OsmTiles.rect_of(key), Vector2(p.x, p.z)) > DROP:
			world.remove_tile(key)
			_want.erase(ks)
	_queue = _queue.filter(func(k: String) -> bool:
		if wanted.has(k):
			return true
		_want.erase(k)
		return false)
	_queue.sort_custom(func(a: String, bb: String) -> bool:
		return OsmTiles.rect_dist(OsmTiles.rect_of(OsmTiles.parse_key(a)), Vector2(p.x, p.z)) \
			< OsmTiles.rect_dist(OsmTiles.rect_of(OsmTiles.parse_key(bb)), Vector2(p.x, p.z)))
	if not _streaming and not _queue.is_empty():
		_stream()


func _stream() -> void:
	_streaming = true
	while not _queue.is_empty() and is_inside_tree():
		var k: String = _queue.pop_front()
		_building = k
		var d: Variant = _load_tile(k)
		if d is Dictionary:
			await world.add_tile(d)
	_building = ""
	_streaming = false


## True when the ground under (x, z) is built (a car or a person can stand there).
func ready_at(p: Vector3) -> bool:
	var k := OsmTiles.key_at(p.x, p.z)
	return world.tiles.has(k) and world.tiles[k].ready


func height(x: float, z: float) -> float:
	return world.height_at(x, z)


func in_bounds(p: Vector3, margin := 0.0) -> bool:
	return bounds.grow(-margin).has_point(Vector2(p.x, p.z))


# --------------------------------------------------------------------------------------
# Road network
# --------------------------------------------------------------------------------------

## Nearest live drivable road to p: [road, point index, distance] or [] when none in ~60 m.
func nearest_road(p: Vector3, drivable := true) -> Array:
	var hit: Array = world._nearest(Vector2(p.x, p.z), drivable, false, 3)
	if hit[0] < 0:
		return []
	var r = world.roads[hit[0]]
	if r.dead:
		return []
	return [r, world._closest_index(r, Vector2(p.x, p.z)), hit[1]]


## Random live drivable road point between rmin and rmax from p, on a road of rank >= min_rank.
## Returns {road, i, dir, pos: Vector3, fwd: Vector3} or {}.
func random_road_spot(p: Vector3, rmin: float, rmax: float, rng: RandomNumberGenerator, min_rank := 1) -> Dictionary:
	var n: int = world.roads.size()
	if n == 0:
		return {}
	for _try in 40:
		var r = world.roads[rng.randi() % n]
		if r.dead or not r.drivable or r.rank < min_rank or r.pts.size() < 2 or r.bridge:
			continue
		var i := rng.randi_range(0, r.pts.size() - 2)
		var a: Vector2 = r.pts[i]
		var b: Vector2 = r.pts[i + 1]
		if a.distance_to(b) < 3.0:
			continue
		var m := a.lerp(b, rng.randf_range(0.2, 0.8))
		var d := m.distance_to(Vector2(p.x, p.z))
		if d < rmin or d > rmax:
			continue
		if not ready_at(Vector3(m.x, 0, m.y)) or not in_bounds(Vector3(m.x, 0, m.y), 20.0):
			continue
		var dir := 1 if r.oneway or rng.randf() < 0.5 else -1
		var f2 := (b - a).normalized() * dir
		var fwd := Vector3(f2.x, 0, f2.y)
		return {"road": r, "i": i if dir > 0 else i + 1, "dir": dir, "pos": Vector3(m.x, height(m.x, m.y), m.y), "fwd": fwd}
	return {}


## Next road leg after reaching the end of `r` going `dir`: [road, start index, dir] or []
## (dead end). `bias` (unit 2D) prefers arms pointing that way (pursuit); else random,
## with a preference for going straight and for bigger roads.
func next_leg(r, dir: int, rng: RandomNumberGenerator, bias := Vector2.ZERO) -> Array:
	var end_i: int = r.pts.size() - 1 if dir > 0 else 0
	var p: Vector2 = r.pts[end_i]
	var prev: Vector2 = r.pts[end_i - dir]
	var heading := (p - prev).normalized()
	var occ: Array = world.nodes.get(world._key(p), [])
	var best: Array = []
	var best_score := -INF
	for o: Array in occ:
		var r2 = world.roads[o[0]]
		if r2.dead or not r2.drivable or r2.water:
			continue
		var i2: int = o[1]
		for d2 in [1, -1]:
			if r2 == r and d2 == -dir:
				continue
			if r2.oneway and d2 < 0:
				continue
			var j: int = i2 + d2
			if j < 0 or j >= r2.pts.size():
				continue
			var arm: Vector2 = (r2.pts[j] - r2.pts[i2]).normalized()
			var score: float = arm.dot(heading) * 0.8 + r2.rank * 0.15 + rng.randf() * 1.2
			if bias != Vector2.ZERO:
				score = arm.dot(bias) * 3.0 + rng.randf() * 0.3
			if arm.dot(heading) < -0.85:
				score -= 5.0   # no U-turn unless nothing else
			if score > best_score:
				best_score = score
				best = [r2, i2, d2]
	return best


## Random sidewalk/footway spot for a pedestrian: beside a road with sidewalks, or on a
## footway/pedestrian way. {pos, fwd, road, i, dir, side} or {}.
func random_walk_spot(p: Vector3, rmin: float, rmax: float, rng: RandomNumberGenerator) -> Dictionary:
	var n: int = world.roads.size()
	for _try in 50:
		var r = world.roads[rng.randi() % n]
		if r.dead or r.water or r.pts.size() < 2 or r.bridge:
			continue
		var walk: bool = r.kind in ["footway", "pedestrian", "living_street", "path"]
		if not walk and not r.sidewalks:
			continue
		var i := rng.randi_range(0, r.pts.size() - 2)
		var a: Vector2 = r.pts[i]
		var b: Vector2 = r.pts[i + 1]
		if a.distance_to(b) < 2.0:
			continue
		var m := a.lerp(b, rng.randf())
		var d := m.distance_to(Vector2(p.x, p.z))
		if d < rmin or d > rmax:
			continue
		var t := (b - a).normalized()
		var side := 0.0
		if not walk:
			side = (r.width * 0.5 + 0.85) * (1.0 if rng.randf() < 0.5 else -1.0)
		var off := Vector2(-t.y, t.x) * side
		var q := m + off
		if not ready_at(Vector3(q.x, 0, q.y)):
			continue
		var dir := 1 if rng.randf() < 0.5 else -1
		return {"pos": Vector3(q.x, height(q.x, q.y), q.y), "fwd": Vector3(t.x, 0, t.y) * dir, "road": r,
			"i": i if dir > 0 else i + 1, "dir": dir, "side": side}
	return {}
