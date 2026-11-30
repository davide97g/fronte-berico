extends Node
## Real relief for streamed real places (osm_world.gd): heights from the AWS Terrain Tiles
## (Terrarium PNG, elevation = R * 256 + G + B / 256 - 32768 m), relative to the height at the
## world origin so the spawn sits near y = 0. Two zooms: Z_NEAR (~6.7 m/px at 45°N) for the
## tiles we build on, Z_FAR (~27 m/px) for the far countryside and as a fallback when a near
## image is missing. Every PNG is kept on disk (`cache_dir`) and never downloaded twice.
##
##   elev.setup(lat0, lon0, tile_size); await elev.ensure(rect, far_rect)   # fetch what's needed
##   elev.prepare_tile(key)   # 129 x 129 grid over a game tile (fast queries + HeightMapShape3D)
##   elev.height(x, z)        # metres relative to the origin (0 when no DEM at all)
##
## Web builds fetch the same-origin nginx proxy /dem/<z>/<x>/<y>.png (S3 sends no CORS headers);
## native builds go to S3 directly. `--dem-url URL` overrides both, `--no-dem` turns relief off.

const Z_NEAR := 14
const Z_FAR := 11
const S3 := "https://s3.amazonaws.com/elevation-tiles-prod/terrarium"
const KY := 110540.0
const GRID_N := 129                    ## samples per game-tile side (power of two + 1: Jolt)
const MAX_PARALLEL := 4

var lat0 := 0.0
var lon0 := 0.0
var kx := 1.0
var tile_size := 400.0
var cell := 400.0 / (GRID_N - 1)
var h0 := 0.0
var active := false                    ## at least one image loaded and h0 known
var disabled := false
var cache_dir := "user://dem"
const BUNDLED := "res://data/dem/%d_%d_%d.bin"
var base_url := ""
var stats := {"downloaded": 0, "from_disk": 0, "failed": 0}

var _imgs := {}                        ## Vector3i(z, x, y) -> PackedFloat32Array (256²), or null
var _mercy := {}                       ## Vector2(z, zoom) -> Mercator pixel y
var _pending := {}                     ## Vector3i -> true while downloading
var _grids := {}                       ## Vector2i game tile -> PackedFloat32Array (GRID_N²)
var _h0_set := false


func setup(lat: float, lon: float, tsize: float) -> void:
	lat0 = lat
	lon0 = lon
	kx = 111320.0 * cos(deg_to_rad(lat0))
	tile_size = tsize
	cell = tile_size / (GRID_N - 1)
	var args := _args()
	disabled = args.has("no-dem")
	if args.has("dem-url"):
		base_url = str(args["dem-url"]).trim_suffix("/")
	elif OS.has_feature("web"):
		base_url = ""   # web: relief only from the bundled res://data/dem (no S3 CORS, no proxy)
	else:
		base_url = S3
	if not OS.has_feature("web"):
		DirAccess.make_dir_recursive_absolute(cache_dir)


static func _args() -> Dictionary:
	var out := {}
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		if a[i].begins_with("--"):
			var k := a[i].substr(2)
			out[k] = a[i + 1] if i + 1 < a.size() and not a[i + 1].begins_with("--") else ""
	return out


# --- Projection ---------------------------------------------------------------------------------

## Local metres -> global Web-Mercator pixel coordinates at zoom z (256 px tiles).
## Rows repeat a lot (grids): the Mercator y of each local z is memoised per zoom.
func _px(x: float, z: float, zoom: int) -> Vector2:
	var n := float(1 << zoom) * 256.0
	var lon := lon0 + x / kx
	var key := Vector2(z, zoom)
	var y: Variant = _mercy.get(key)
	if y == null:
		var lr := deg_to_rad(clampf(lat0 - z / KY, -85.0, 85.0))
		y = (1.0 - log(tan(lr) + 1.0 / cos(lr)) / PI) * 0.5 * n
		if _mercy.size() > 50000:
			_mercy.clear()
		_mercy[key] = y
	return Vector2((lon + 180.0) / 360.0 * n, y)


func _tiles_for(rect: Rect2, zoom: int) -> Array[Vector3i]:
	var a := _px(rect.position.x, rect.position.y, zoom)
	var b := _px(rect.end.x, rect.end.y, zoom)
	var out: Array[Vector3i] = []
	var m := (1 << zoom) - 1
	for ty in range(clampi(floori(minf(a.y, b.y) / 256.0) , 0, m), clampi(floori(maxf(a.y, b.y) / 256.0), 0, m) + 1):
		for tx in range(clampi(floori(minf(a.x, b.x) / 256.0), 0, m), clampi(floori(maxf(a.x, b.x) / 256.0), 0, m) + 1):
			out.append(Vector3i(zoom, tx, ty))
	return out


# --- Fetching -----------------------------------------------------------------------------------

## Make sure the DEM images covering `near` (Z_NEAR) and `far` (Z_FAR) are loaded (disk cache,
## then network). Never fails: missing images just mean flatter ground there.
func ensure(near: Rect2, far: Rect2 = Rect2()) -> void:
	if disabled:
		return
	var want: Array[Vector3i] = _tiles_for(near, Z_NEAR)
	if far.size != Vector2.ZERO:
		want.append_array(_tiles_for(far, Z_FAR))
	else:
		want.append_array(_tiles_for(near, Z_FAR))
	var todo: Array[Vector3i] = []
	for k in want:
		if not _imgs.has(k) and not todo.has(k):
			todo.append(k)  # pending ones too: we wait for them below
	var running := [0]
	for k in todo:
		while running[0] >= MAX_PARALLEL:
			await get_tree().process_frame
		if _imgs.has(k) or _pending.has(k):
			continue
		running[0] += 1
		_load(k).finished_cb(func() -> void: running[0] -= 1)
	while running[0] > 0 or _any_pending(todo):
		await get_tree().process_frame
	if not _h0_set:
		_h0_set = true
		h0 = _raw(0.0, 0.0)
		active = not is_nan(h0)
		if not active:
			h0 = 0.0
		print("osm_elev: origin %.1f m (%s), %s" % [h0, "relief on" if active else "flat: no DEM", stats])


func _any_pending(keys: Array[Vector3i]) -> bool:
	for k in keys:
		if _pending.has(k):
			return true
	return false


class _Job:
	var cbs: Array[Callable] = []
	var done := false
	func finished_cb(cb: Callable) -> void:
		if done:
			cb.call()
		else:
			cbs.append(cb)
	func finish() -> void:
		done = true
		for cb in cbs:
			cb.call()


func _load(k: Vector3i) -> _Job:
	var job := _Job.new()
	_pending[k] = true
	_load_async(k, job)
	return job


func _path(k: Vector3i) -> String:
	return cache_dir.path_join("%d_%d_%d.png" % [k.x, k.y, k.z])


func _load_async(k: Vector3i, job: _Job) -> void:
	var img: Variant = null
	var path := _path(k)
	var bundled := BUNDLED % [k.x, k.y, k.z]   # Vicenza Underground ships its relief (tools/map/bake_dem.gd)
	if FileAccess.file_exists(bundled):
		img = _decode(FileAccess.get_file_as_bytes(bundled))
		if img:
			stats.from_disk += 1
	if img == null and FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		img = _decode(bytes)
		if img:
			stats.from_disk += 1
	if img == null and not base_url.is_empty():
		var url := "%s/%d/%d/%d.png" % [base_url, k.x, k.y, k.z]
		for attempt in 2:
			var bytes := await _http_get(url)
			img = _decode(bytes)
			if img:
				stats.downloaded += 1
				var f := FileAccess.open(path, FileAccess.WRITE)
				if f:
					f.store_buffer(bytes)
					f.close()
				break
	if img == null:
		stats.failed += 1
	_imgs[k] = img
	_pending.erase(k)
	job.finish()


## PNG -> 256² elevations (m), or null.
static func _decode(bytes: PackedByteArray) -> Variant:
	if bytes.size() < 64:
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK or img.get_width() != 256 or img.get_height() != 256:
		return null
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	var d := img.get_data()
	var out := PackedFloat32Array()
	out.resize(65536)
	for i in 65536:
		# Terrarium carries bathymetry: the sea floor would be a pit, keep the sea at sea level.
		out[i] = maxf(d[i * 3] * 256.0 + d[i * 3 + 1] + d[i * 3 + 2] / 256.0 - 32768.0, 0.0)
	return out


func _http_get(url: String) -> PackedByteArray:
	if not is_inside_tree():
		return PackedByteArray()
	var req := HTTPRequest.new()
	req.timeout = 20.0
	req.use_threads = false
	add_child(req)
	var res: Array = []
	req.request_completed.connect(func(a: int, b: int, _c: PackedStringArray, d: PackedByteArray) -> void:
		res.append_array([a, b, d]), CONNECT_ONE_SHOT)
	if req.request(url) != OK:
		req.queue_free()
		return PackedByteArray()
	var t0 := Time.get_ticks_msec()
	while res.is_empty():
		await get_tree().process_frame
		if Time.get_ticks_msec() - t0 > 22000:  # wall clock: game time crawls in background tabs
			req.cancel_request()
			break
	req.queue_free()
	if res.size() == 3 and res[0] == HTTPRequest.RESULT_SUCCESS and res[1] == 200:
		return res[2]
	return PackedByteArray()


# --- Sampling -----------------------------------------------------------------------------------

## Absolute elevation (m) at local (x, z): bilinear on Z_NEAR, else Z_FAR, else NAN.
func _raw(x: float, z: float) -> float:
	var v := _sample(x, z, Z_NEAR)
	if is_nan(v):
		v = _sample(x, z, Z_FAR)
	return v


func _sample(x: float, z: float, zoom: int) -> float:
	var p := _px(x, z, zoom) - Vector2(0.5, 0.5)
	var ix := floori(p.x)
	var iy := floori(p.y)
	var fx := p.x - ix
	var fy := p.y - iy
	var a := _pix(ix, iy, zoom)
	var b := _pix(ix + 1, iy, zoom)
	var c := _pix(ix, iy + 1, zoom)
	var d := _pix(ix + 1, iy + 1, zoom)
	if is_nan(a) or is_nan(b) or is_nan(c) or is_nan(d):
		return NAN
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)


func _pix(gx: int, gy: int, zoom: int) -> float:
	var img: Variant = _imgs.get(Vector3i(zoom, gx >> 8, gy >> 8))
	if img == null:
		return NAN
	return (img as PackedFloat32Array)[(gy & 255) * 256 + (gx & 255)]


## Height relative to the origin (m). Grid of the game tile when prepared, else direct sample.
func height(x: float, z: float) -> float:
	if not active:
		return 0.0
	var k := Vector2i(floori(x / tile_size + 0.5), floori(z / tile_size + 0.5))
	var g: Variant = _grids.get(k)
	if g != null:
		var gx := (x - (k.x - 0.5) * tile_size) / cell
		var gz := (z - (k.y - 0.5) * tile_size) / cell
		var i := clampi(floori(gx), 0, GRID_N - 2)
		var j := clampi(floori(gz), 0, GRID_N - 2)
		var fx := clampf(gx - i, 0.0, 1.0)
		var fz := clampf(gz - j, 0.0, 1.0)
		var d: PackedFloat32Array = g
		var r0 := j * GRID_N + i
		return lerpf(lerpf(d[r0], d[r0 + 1], fx), lerpf(d[r0 + GRID_N], d[r0 + GRID_N + 1], fx), fz)
	var v := _raw(x, z)
	return 0.0 if is_nan(v) else v - h0


## Terrain normal: bilinear-cell gradient on a prepared grid, else central differences.
func normal(x: float, z: float) -> Vector3:
	if not active:
		return Vector3.UP
	var k := Vector2i(floori(x / tile_size + 0.5), floori(z / tile_size + 0.5))
	var g: Variant = _grids.get(k)
	if g != null:
		var gx := (x - (k.x - 0.5) * tile_size) / cell
		var gz := (z - (k.y - 0.5) * tile_size) / cell
		var i := clampi(floori(gx), 0, GRID_N - 2)
		var j := clampi(floori(gz), 0, GRID_N - 2)
		var fx := clampf(gx - i, 0.0, 1.0)
		var fz := clampf(gz - j, 0.0, 1.0)
		var d: PackedFloat32Array = g
		var r0 := j * GRID_N + i
		var a := d[r0]
		var b := d[r0 + 1]
		var c := d[r0 + GRID_N]
		var e := d[r0 + GRID_N + 1]
		var dx := lerpf(b - a, e - c, fz) / cell
		var dz := lerpf(c - a, e - b, fx) / cell
		return Vector3(-dx, 1.0, -dz).normalized()
	var e := 2.0
	var dx := height(x + e, z) - height(x - e, z)
	var dz := height(x, z + e) - height(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


## Build (once) the sample grid of game tile `k`. Samples on the shared border are computed
## from the same DEM pixels on both sides, so neighbouring tiles meet exactly.
func prepare_tile(k: Vector2i, world: Node = null) -> void:
	if not active or _grids.has(k):
		return
	var t0 := Time.get_ticks_usec()
	var g := PackedFloat32Array()
	g.resize(GRID_N * GRID_N)
	var x0 := (k.x - 0.5) * tile_size
	var z0 := (k.y - 0.5) * tile_size
	for j in GRID_N:
		for i in GRID_N:
			var v := _raw(x0 + i * cell, z0 + j * cell)
			g[j * GRID_N + i] = 0.0 if is_nan(v) else v - h0
		if world and j % 16 == 15:
			await world.slice()
	if _grids.has(k):  # prepared meanwhile by another caller
		return
	_grids[k] = g
	stats["grid_ms"] = stats.get("grid_ms", 0) + (Time.get_ticks_usec() - t0) / 1000


func drop_tile(k: Vector2i) -> void:
	_grids.erase(k)


func grid(k: Vector2i) -> PackedFloat32Array:
	return _grids.get(k, PackedFloat32Array())


## Collision for game tile `k` (HeightMapShape3D, uniform scale = cell). null when flat/unprepared.
func tile_body(k: Vector2i) -> StaticBody3D:
	var g := grid(k)
	if g.is_empty():
		return null
	var data := PackedFloat32Array()
	data.resize(g.size())
	for i in g.size():
		data[i] = g[i] / cell
	var shape := HeightMapShape3D.new()
	shape.map_width = GRID_N
	shape.map_depth = GRID_N
	shape.map_data = data
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = Transform3D(Basis.from_scale(Vector3.ONE * cell), Vector3(k.x * tile_size, 0.0, k.y * tile_size))
	body.add_child(cs)
	return body


## Lowest grid sample over every prepared tile (safety plane goes below it).
func min_height() -> float:
	var lo := 0.0
	for g: PackedFloat32Array in _grids.values():
		for v in g:
			lo = minf(lo, v)
	return lo


# --- Water: level lakes, downhill rivers ---------------------------------------------------------

const LAKE_SINK := 0.8        ## terrain under a lake sits this far below its surface
const SHORE_MAX := 0.02       ## just outside a lake the ground may not rise above its surface yet
const RIVER_SINK := 0.5
const RIVER_CARVE_MAX := 2.5  ## never dig a stream bed deeper than this into the DEM
const LEVEL_Q := 0.25         ## lake levels quantized (pieces of one lake in two tiles agree)

var _lake_lv := {}            ## hash(poly) -> surface height of that water polygon piece


## Water polygon piece (as osm_ground.gd builds it) -> its flat surface height, or NAN.
func lake_level(poly: PackedVector2Array) -> float:
	return float(_lake_lv.get(hash(poly), NAN))


## Make the water of game tile `k` flat before anything is built on it: every water area piece
## gets one level (low percentile of its shore heights) and the grid is lowered
## under it and along its shore; every waterway gets a level per ~4 m that only goes down along
## its direction (running min) and a bed carved under its ribbon. Stored on the Road objects
## (wpts/wlev) for osm_roads.gd. Heights, mesh and HeightMapShape3D all read the same grid.
func apply_water(k: Vector2i, polys: Array, rivers: Array, world: Node = null) -> void:
	var g: PackedFloat32Array = _grids.get(k, PackedFloat32Array())
	if g.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var lakes := []
	for poly: PackedVector2Array in polys:
		var lv: float = await _lake_sample_level(poly, k, world)
		if is_nan(lv):
			continue
		_lake_lv[hash(poly)] = lv
		lakes.append([poly, lv])
		if world:
			await world.slice()
	for r in rivers:
		var wp := PackedVector2Array()
		for i in range(1, r.pts.size()):
			var a: Vector2 = r.pts[i - 1]
			var b: Vector2 = r.pts[i]
			var n := maxi(ceili(a.distance_to(b) / 4.0), 1)
			for j in n:
				wp.append(a.lerp(b, float(j) / n))
		wp.append(r.pts[r.pts.size() - 1])
		var wl := PackedFloat32Array()
		var run := INF
		for p in wp:
			run = minf(run, height(p.x, p.y))
			wl.append(run)
		r.wpts = wp
		r.wlev = wl
	if world:
		await world.slice()
	# Packed arrays are values: carve a copy, then store it back (height() reads _grids).
	for l: Array in lakes:
		g = await _carve_lake(g, k, l[0], l[1], world)
		if world:
			await world.slice()
	for r in rivers:
		g = _carve_river(g, k, r)
		if world:
			await world.slice()
	if _grids.has(k):
		_grids[k] = g
	stats["water_ms"] = stats.get("water_ms", 0) + (Time.get_ticks_usec() - t0) / 1000


func _node_range(k: Vector2i, r: Rect2) -> Rect2i:
	var x0 := (k.x - 0.5) * tile_size
	var z0 := (k.y - 0.5) * tile_size
	var i0 := clampi(floori((r.position.x - x0) / cell), 0, GRID_N - 1)
	var j0 := clampi(floori((r.position.y - z0) / cell), 0, GRID_N - 1)
	var i1 := clampi(ceili((r.end.x - x0) / cell), 0, GRID_N - 1)
	var j1 := clampi(ceili((r.end.y - z0) / cell), 0, GRID_N - 1)
	return Rect2i(i0, j0, i1 - i0 + 1, j1 - j0 + 1)


static func _aabb(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


func _lake_sample_level(poly: PackedVector2Array, k: Vector2i, world: Node = null) -> float:
	var hs := PackedFloat32Array()
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var n := maxi(ceili(a.distance_to(b) / 4.0), 1)
		for j in n:
			var p := a.lerp(b, float(j) / n)
			hs.append(height(p.x, p.y))
	if world:
		await world.slice()
	if hs.is_empty():
		return NAN
	# Low end of the shore: the water never hangs above the ground at its edge (a level lake
	# on a slope gets a bank uphill, not a floating sheet downhill). 5th percentile, not the
	# minimum, so one bad DEM pixel doesn't drain it. Snapped so tile pieces of one lake agree.
	hs.sort()
	return floorf(hs[int((hs.size() - 1) * 0.05)] / LEVEL_Q) * LEVEL_Q


func _carve_lake(g: PackedFloat32Array, k: Vector2i, poly: PackedVector2Array, lv: float, world: Node = null) -> PackedFloat32Array:
	var grown: Array = Geometry2D.offset_polygon(poly, cell * 1.5)
	var nr := _node_range(k, _aabb(poly).grow(cell * 2.0))
	var x0 := (k.x - 0.5) * tile_size
	var z0 := (k.y - 0.5) * tile_size
	for j in range(nr.position.y, nr.end.y):
		if world and j % 8 == 7:
			await world.slice()
		for i in range(nr.position.x, nr.end.x):
			var q := Vector2(x0 + i * cell, z0 + j * cell)
			var idx := j * GRID_N + i
			if Geometry2D.is_point_in_polygon(q, poly):
				g[idx] = minf(g[idx], lv - LAKE_SINK)
				continue
			if not grown.is_empty() and Geometry2D.is_point_in_polygon(q, grown[0]):
				g[idx] = minf(g[idx], lv + SHORE_MAX)
	return g


func _carve_river(g: PackedFloat32Array, k: Vector2i, r) -> PackedFloat32Array:
	var wp: PackedVector2Array = r.wpts
	var wl: PackedFloat32Array = r.wlev
	if wp.size() < 2:
		return g
	var hw: float = r.width * 0.5
	var inner := hw + cell * 0.5
	var outer := hw + cell * 1.5
	var x0 := (k.x - 0.5) * tile_size
	var z0 := (k.y - 0.5) * tile_size
	var orig := {}
	for s in range(1, wp.size()):
		var a := wp[s - 1]
		var b := wp[s]
		var nr := _node_range(k, Rect2(a, Vector2.ZERO).expand(b).grow(outer))
		for j in range(nr.position.y, nr.end.y):
			for i in range(nr.position.x, nr.end.x):
				var q := Vector2(x0 + i * cell, z0 + j * cell)
				var c := Geometry2D.get_closest_point_to_segment(q, a, b)
				var d := q.distance_to(c)
				if d > outer:
					continue
				var f := clampf(a.distance_to(c) / maxf(a.distance_to(b), 0.001), 0.0, 1.0)
				var lv := lerpf(wl[s - 1], wl[s], f)
				var idx := j * GRID_N + i
				if not orig.has(idx):
					orig[idx] = g[idx]
				var floor_h: float = orig[idx] - RIVER_CARVE_MAX
				var want := lv - RIVER_SINK if d <= inner else lv + SHORE_MAX
				g[idx] = minf(g[idx], maxf(want, floor_h))
	return g


# --- Draping ------------------------------------------------------------------------------------

## Subdivide every triangle of a Mesh3 (non-indexed) until no edge is longer than `max_edge`
## in xz, then lift each vertex by the terrain height (+ `lift`: decals ride a few cm above
## the ground grid, whose vertices sit elsewhere). Upward-facing normals follow the slope.
func drape(m: RefCounted, max_edge := 6.0, lift := 0.0, world: Node = null) -> void:
	if not active or m.verts.is_empty():
		return
	var V: PackedVector3Array = m.verts
	var N: PackedVector3Array = m.normals
	var C: PackedColorArray = m.colors
	var U: PackedVector2Array = m.uvs
	var U2: PackedVector2Array = m.uv2s
	var oV := PackedVector3Array()
	var oN := PackedVector3Array()
	var oC := PackedColorArray()
	var oU := PackedVector2Array()
	var oU2 := PackedVector2Array()
	var lim2 := max_edge * max_edge
	for t in range(0, V.size(), 3):
		if world and t % 300 == 297:
			await world.slice()
		var q0 := V[t]
		var q1 := V[t + 1]
		var q2 := V[t + 2]
		if Vector2(q1.x - q0.x, q1.z - q0.z).length_squared() <= lim2 \
				and Vector2(q2.x - q1.x, q2.z - q1.z).length_squared() <= lim2 \
				and Vector2(q0.x - q2.x, q0.z - q2.z).length_squared() <= lim2:
			for idx in [t, t + 1, t + 2]:
				oV.append(V[idx])
				oN.append(N[idx])
				oC.append(C[idx])
				oU.append(U[idx])
				oU2.append(U2[idx])
			continue
		var tv := [V[t], V[t + 1], V[t + 2]]
		var tn := [N[t], N[t + 1], N[t + 2]]
		var tc := [C[t], C[t + 1], C[t + 2]]
		var tu := [U[t], U[t + 1], U[t + 2]]
		var tu2 := [U2[t], U2[t + 1], U2[t + 2]]
		var stack := [[0, 1, 2]]
		var guard := 0
		while not stack.is_empty():
			var tri: Array = stack.pop_back()
			var a: int = tri[0]
			var b: int = tri[1]
			var c: int = tri[2]
			var pa: Vector3 = tv[a]
			var pb: Vector3 = tv[b]
			var pc: Vector3 = tv[c]
			var lab := Vector2(pb.x - pa.x, pb.z - pa.z).length_squared()
			var lbc := Vector2(pc.x - pb.x, pc.z - pb.z).length_squared()
			var lca := Vector2(pa.x - pc.x, pa.z - pc.z).length_squared()
			var lmax := maxf(lab, maxf(lbc, lca))
			guard += 1
			if world and guard % 400 == 0:
				await world.slice()
			if lmax <= lim2 or guard > 60000:
				for idx: int in [a, b, c]:
					oV.append(tv[idx])
					oN.append(tn[idx])
					oC.append(tc[idx])
					oU.append(tu[idx])
					oU2.append(tu2[idx])
				continue
			# Split the longest edge at its midpoint (keeps winding: a-b-c order preserved).
			var e0: int
			var e1: int
			var o: int
			if lmax == lab:
				e0 = a; e1 = b; o = c
			elif lmax == lbc:
				e0 = b; e1 = c; o = a
			else:
				e0 = c; e1 = a; o = b
			var mi := tv.size()
			tv.append((tv[e0] + tv[e1]) * 0.5)
			tn.append(((tn[e0] + tn[e1]) * 0.5).normalized())
			tc.append((tc[e0] as Color).lerp(tc[e1], 0.5))
			tu.append((tu[e0] + tu[e1]) * 0.5)
			tu2.append((tu2[e0] + tu2[e1]) * 0.5)
			stack.append([e0, mi, o])
			stack.append([mi, e1, o])
	for i in oV.size():
		if world and i % 1000 == 999:
			await world.slice()
		var p := oV[i]
		p.y += height(p.x, p.z) + lift
		oV[i] = p
		if oN[i].y > 0.9:
			oN[i] = normal(p.x, p.z)
	m.verts = oV
	m.normals = oN
	m.colors = oC
	m.uvs = oU
	m.uv2s = oU2


## Same for a collision triangle soup (PackedVector3Array of faces).
func drape_faces(faces: PackedVector3Array, max_edge := 6.0, world: Node = null) -> PackedVector3Array:
	if not active or faces.is_empty():
		return faces
	var out := PackedVector3Array()
	var lim2 := max_edge * max_edge
	for t in range(0, faces.size(), 3):
		if world and t % 300 == 297:
			await world.slice()
		var stack := [[faces[t], faces[t + 1], faces[t + 2]]]
		var guard := 0
		while not stack.is_empty():
			var tri: Array = stack.pop_back()
			var pa: Vector3 = tri[0]
			var pb: Vector3 = tri[1]
			var pc: Vector3 = tri[2]
			var lab := Vector2(pb.x - pa.x, pb.z - pa.z).length_squared()
			var lbc := Vector2(pc.x - pb.x, pc.z - pb.z).length_squared()
			var lca := Vector2(pa.x - pc.x, pa.z - pc.z).length_squared()
			var lmax := maxf(lab, maxf(lbc, lca))
			guard += 1
			if world and guard % 400 == 0:
				await world.slice()
			if lmax <= lim2 or guard > 60000:
				for p: Vector3 in [pa, pb, pc]:
					out.append(Vector3(p.x, p.y + height(p.x, p.z), p.z))
				continue
			if lmax == lab:
				var m := (pa + pb) * 0.5
				stack.append([pa, m, pc]); stack.append([m, pb, pc])
			elif lmax == lbc:
				var m := (pb + pc) * 0.5
				stack.append([pb, m, pa]); stack.append([m, pc, pa])
			else:
				var m := (pc + pa) * 0.5
				stack.append([pc, m, pb]); stack.append([m, pa, pb])
	return out


## Lift a built subtree (props, vegetation, parapets) by the terrain height at each object:
## MultiMesh instances one by one, other visuals / colliders / labels by their position. Nodes
## tagged with meta "draped" (meshes already following the terrain) are left alone, and a lifted
## node's children move with it. Parents are assumed at the origin (they are, in osm_world).
## `world.slice()` is awaited along the way (time-sliced building).
func lift_tree(root: Node, world: Node) -> void:
	if not active or not is_instance_valid(root):
		return
	var stack: Array[Node] = []
	stack.append_array(root.get_children())
	var work := 0
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if not is_instance_valid(n) or n.has_meta("draped"):
			continue
		if n is MultiMeshInstance3D:
			var mm := (n as MultiMeshInstance3D).multimesh
			if mm:
				for i in mm.instance_count:
					var xf := mm.get_instance_transform(i)
					xf.origin.y += height(xf.origin.x, xf.origin.z)
					mm.set_instance_transform(i, xf)
				work += mm.instance_count
		elif n is VisualInstance3D or n is CollisionShape3D:
			var n3 := n as Node3D
			n3.position.y += height(n3.position.x, n3.position.z)
			work += 1
		else:
			stack.append_array(n.get_children())
		if work > 1500:
			work = 0
			await world.slice()
