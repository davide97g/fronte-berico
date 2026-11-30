extends Node3D
## Ground for the OSM town: a big flat plane (city_ground.gdshader, painted from
## a baked building-density map), land-use overlays from doc.areas, water
## areas, and the vegetation that grows on them (forest trees, park grass, a
## soft tree belt past the map edge, plus OSM tree nodes). Vegetation reuses
## forest.gd's baked meshes/materials and scatter.gd's chunked MultiMeshes.

const OsmWorld := preload("res://scripts/geo/osm_world.gd")
const Mesh3 := preload("res://scripts/geo/osm_mesh.gd")
const Scatter := preload("res://scripts/geo/scatter.gd")
const Forest := preload("res://scripts/geo/forest.gd")

const GROUND_SHADER := preload("res://shaders/geo/city_ground.gdshader")
const AREA_SHADER := preload("res://shaders/geo/city_area.gdshader")
const WATER_SHADER := preload("res://shaders/geo/city_water.gdshader")

const DENSITY_CELL := 6.0

## kind -> [shader kind, layer, base colour]
const AREA_KINDS := {
	"residential": [1, 1, "#c4ad8a"],
	"industrial": [2, 1, "#a9a49a"],
	"commercial": [3, 1, "#c2b29c"],
	"farmland": [4, 1, "#c99a55"],
	"park": [5, 2, "#7f9a48"],
	"forest": [6, 2, "#5d7436"],
	"sand": [7, 2, "#dcc394"],
	"pitch": [8, 3, "#6f9c48"],
	"parking": [9, 3, "#77726d"],
	"pedestrian": [10, 3, "#bfae96"],
}

const TREE_TINTS := ["#4a7a33", "#5d8a38", "#3a6630", "#6f8f3a", "#e0782f", "#c8552c", "#d9a63a", "#f2bf45"]
const PINE_TINTS := ["#5f8a4c", "#527d58", "#6c9152", "#58845d"]

var world: OsmWorld
var water_mat: ShaderMaterial
var _veg := {}
var _rng := RandomNumberGenerator.new()
var _parks: Array[PackedVector2Array] = []
var _forests: Array[PackedVector2Array] = []
var _water_polys: Array[PackedVector2Array] = []
var _trunks: StaticBody3D
var src: OsmWorld.Src  ## the map or the tile being built
static var _veg_cache := {}
static var _water_mat_shared: ShaderMaterial


## Drop the per-process shared resources (osm_world.gd calls it when a world is freed).
static func clear_shared() -> void:
	_veg_cache = {}
	_water_mat_shared = null


func build(w: OsmWorld, s: OsmWorld.Src) -> void:
	world = w
	src = s
	# Same seed per tile in a streamed world would repeat patterns: mix in the key.
	_rng.seed = 1234 + (s.key.x * 7919 + s.key.y * 104729 if s.tiled else 0)
	if _water_mat_shared == null:
		_water_mat_shared = ShaderMaterial.new()
		_water_mat_shared.shader = WATER_SHADER
	water_mat = _water_mat_shared
	if src.tiled:
		_build_tile_plane()
	else:
		_build_plane()
	await world.slice()
	await _build_areas()
	await world.slice()
	await _build_vegetation()
	await world.slice()


# --- Plane + density map ---------------------------------------------------------

## Streamed world: this tile's square of ground, painted from its own density map
## (the collider is the world's single infinite plane).
func _build_tile_plane() -> void:
	var rect: Rect2 = src.rect
	var n := ceili(rect.size.x / DENSITY_CELL)
	var dens := _density(rect, n)
	var img := Image.create(n, n, false, Image.FORMAT_L8)
	for j in n:
		for i in n:
			img.set_pixel(i, j, Color(dens[j * n + i], 0, 0))
	img.resize(maxi(n / 4, 8), maxi(n / 4, 8), Image.INTERPOLATE_BILINEAR)
	img.resize(maxi(n / 4, 8), maxi(n / 4, 8), Image.INTERPOLATE_BILINEAR)
	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
	mat.set_shader_parameter("density_tex", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("density_rect", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))
	mat.set_shader_parameter("radius", 1.0e6)
	var m := Mesh3.new()
	var g: PackedFloat32Array = world.elev.grid(src.key)
	if not g.is_empty():
		_relief_grid(m, rect, g)
	else:
		var cells := 4
		var step := rect.size.x / cells
		for j in cells:
			for i in cells:
				var x0 := rect.position.x + i * step
				var z0 := rect.position.y + j * step
				m.quad(Vector3(x0, 0, z0), Vector3(x0 + step, 0, z0), Vector3(x0 + step, 0, z0 + step), Vector3(x0, 0, z0 + step), Vector3.UP, Color.WHITE)
	var mi := MeshInstance3D.new()
	mi.set_meta("draped", true)
	mi.name = "GroundPlane"
	mi.mesh = m.commit(null, mat)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Relief: the tile's ground as a grid over the DEM samples (every other sample, ~6 m).
func _relief_grid(m: Mesh3, rect: Rect2, g: PackedFloat32Array) -> void:
	var n: int = world.elev.GRID_N
	var c: float = world.elev.cell
	var stride := 2
	var pts := {}
	var nor := {}
	for j in range(0, n, stride):
		for i in range(0, n, stride):
			var y := g[j * n + i]
			pts[Vector2i(i, j)] = Vector3(rect.position.x + i * c, y, rect.position.y + j * c)
			var il := maxi(i - 1, 0)
			var ir := mini(i + 1, n - 1)
			var jd := maxi(j - 1, 0)
			var ju := mini(j + 1, n - 1)
			var dx := (g[j * n + ir] - g[j * n + il]) / ((ir - il) * c)
			var dz := (g[ju * n + i] - g[jd * n + i]) / ((ju - jd) * c)
			nor[Vector2i(i, j)] = Vector3(-dx, 1.0, -dz).normalized()
	for j in range(0, n - 1, stride):
		for i in range(0, n - 1, stride):
			var k := [Vector2i(i, j), Vector2i(i + stride, j), Vector2i(i + stride, j + stride), Vector2i(i, j + stride)]
			for idx: int in [0, 1, 2, 0, 2, 3]:  # clockwise from above (see osm_world._far_tile)
				m.verts.append(pts[k[idx]])
				m.normals.append(nor[k[idx]])
				m.colors.append(Color.WHITE)
				m.uvs.append(Vector2.ZERO)
				m.uv2s.append(Vector2.ZERO)


## Building/road density over `rect` on an n x n grid (0..1).
func _density(rect: Rect2, n: int) -> PackedFloat32Array:
	var dens := PackedFloat32Array()
	dens.resize(n * n)
	var cell := rect.size.x / n
	for b: Dictionary in src.doc.get("buildings", []):
		var pts: Array = b.get("pts", [])
		if pts.size() < 3:
			continue
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p: Array in pts:
			lo = lo.min(Vector2(p[0], p[1]))
			hi = hi.max(Vector2(p[0], p[1]))
		var i0 := clampi(floori((lo.x - rect.position.x) / cell), 0, n - 1)
		var i1 := clampi(floori((hi.x - rect.position.x) / cell), 0, n - 1)
		var j0 := clampi(floori((lo.y - rect.position.y) / cell), 0, n - 1)
		var j1 := clampi(floori((hi.y - rect.position.y) / cell), 0, n - 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				dens[j * n + i] = 1.0
	for r2 in src.roads:
		if not r2.drivable or r2.rank < 2:
			continue
		for p: Vector2 in r2.pts:
			var i := clampi(floori((p.x - rect.position.x) / cell), 0, n - 1)
			var j := clampi(floori((p.y - rect.position.y) / cell), 0, n - 1)
			dens[j * n + i] = maxf(dens[j * n + i], 0.6)
	return dens


func _build_plane() -> void:
	var r: float = world.radius
	var ext := r + world.CLIP_MARGIN + 40.0
	var n := ceili(ext * 2.0 / DENSITY_CELL)
	var img := Image.create(n, n, false, Image.FORMAT_L8)
	var dens := PackedFloat32Array()
	dens.resize(n * n)
	for b: Dictionary in world.doc.get("buildings", []):
		var pts: Array = b.get("pts", [])
		if pts.size() < 3:
			continue
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p: Array in pts:
			lo = lo.min(Vector2(p[0], p[1]))
			hi = hi.max(Vector2(p[0], p[1]))
		var i0 := clampi(floori((lo.x + ext) / DENSITY_CELL), 0, n - 1)
		var i1 := clampi(floori((hi.x + ext) / DENSITY_CELL), 0, n - 1)
		var j0 := clampi(floori((lo.y + ext) / DENSITY_CELL), 0, n - 1)
		var j1 := clampi(floori((hi.y + ext) / DENSITY_CELL), 0, n - 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				dens[j * n + i] = 1.0
	for r2 in world.roads:
		if not r2.drivable or r2.rank < 2:
			continue
		for p: Vector2 in r2.pts:
			var i := clampi(floori((p.x + ext) / DENSITY_CELL), 0, n - 1)
			var j := clampi(floori((p.y + ext) / DENSITY_CELL), 0, n - 1)
			dens[j * n + i] = maxf(dens[j * n + i], 0.6)
	for j in n:
		for i in n:
			img.set_pixel(i, j, Color(dens[j * n + i], 0, 0))
	# Blur: shrink and grow back (bilinear) -> soft blobs around the blocks.
	img.resize(maxi(n / 4, 8), maxi(n / 4, 8), Image.INTERPOLATE_BILINEAR)
	img.resize(maxi(n / 4, 8), maxi(n / 4, 8), Image.INTERPOLATE_BILINEAR)
	var tex := ImageTexture.create_from_image(img)

	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
	mat.set_shader_parameter("density_tex", tex)
	mat.set_shader_parameter("density_rect", Vector4(-ext, -ext, ext * 2.0, ext * 2.0))
	mat.set_shader_parameter("radius", r)

	var size := r + 900.0
	var cells := 24
	var m := Mesh3.new()
	var step := size * 2.0 / cells
	for j in cells:
		for i in cells:
			var x0 := -size + i * step
			var z0 := -size + j * step
			m.quad(Vector3(x0, 0, z0), Vector3(x0 + step, 0, z0), Vector3(x0 + step, 0, z0 + step), Vector3(x0, 0, z0 + step), Vector3.UP, Color.WHITE)
	var mi := MeshInstance3D.new()
	mi.name = "GroundPlane"
	mi.mesh = m.commit(null, mat)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

	var body := StaticBody3D.new()
	body.name = "GroundBody"
	var shape := WorldBoundaryShape3D.new()
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


# --- Land use ----------------------------------------------------------------------

func _build_areas() -> void:
	var r: float = world.radius + world.CLIP_MARGIN
	var circle := PackedVector2Array()
	for k in 72:
		var a := TAU * k / 72.0
		circle.append(Vector2(cos(a), sin(a)) * r)
	var mat := ShaderMaterial.new()
	mat.shader = AREA_SHADER
	mat.set_shader_parameter("radius", 1.0e6 if src.tiled else world.radius)
	var land := Mesh3.new()
	var water := Mesh3.new()
	var n := 0
	# Broad land use first so smaller overlays (drawn at higher layers) win anyway.
	for a: Dictionary in src.doc.get("areas", []):
		n += 1
		if n % 25 == 0:
			await world.slice()
		var kind := str(a.get("kind", ""))
		var raw := PackedVector2Array()
		for p: Array in a.get("pts", []):
			raw.append(Vector2(float(p[0]), float(p[1])))
		raw = _clean(raw)
		if raw.size() < 3:
			continue
		# Tiles are pre-clipped to their square (osm_tiles.gd); single maps to the circle here.
		var pieces: Array = [raw] if src.tiled else Geometry2D.intersect_polygons(raw, circle)
		# Same tint for every piece of an area split across tiles.
		var shade := _rng.randf_range(0.94, 1.06) if a.get("id") == null else 0.94 + 0.12 * fposmod(sin(float(int(a.id) % 100003) * 12.9898) * 43758.5453, 1.0)
		for poly: PackedVector2Array in pieces:
			if Geometry2D.is_polygon_clockwise(poly) != Geometry2D.is_polygon_clockwise(raw) and pieces.size() > 1:
				continue  # hole produced by clipping: skip
			if kind == "water":
				_water_polys.append(poly)
				var w0 := water.verts.size()
				_fill(water, poly, Color.WHITE, Vector2(0, 3.5), Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO))
				# Relief: a lake is flat at its level (osm_elev.apply_water carved the ground below).
				if world.elev.active:
					var lv: float = world.elev.lake_level(poly)
					var vv: PackedVector3Array = water.verts
					for vi in range(w0, vv.size()):
						vv[vi].y = (lv if not is_nan(lv) else world.elev.height(vv[vi].x, vv[vi].z)) + 0.05
					water.verts = vv
				continue
			if not AREA_KINDS.has(kind):
				continue
			var info: Array = AREA_KINDS[kind]
			var col := Color(info[2])
			var f := shade
			col = Color(col.r * f, col.g * f, col.b * f)
			var axis := _main_axis(poly)
			_fill(land, poly, col, Vector2(info[0], info[1]), axis)
			if kind == "park" or kind == "pitch":
				_parks.append(poly)
			elif kind == "forest":
				_forests.append(poly)
	await world.elev.drape(land, 6.0, 0.04, world)
	# Water areas are not draped: with relief they are flat at their level (set above).
	if not land.is_empty():
		var mi := MeshInstance3D.new()
		mi.set_meta("draped", true)
		mi.name = "LandUse"
		mi.mesh = land.commit(null, mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	if not water.is_empty():
		var wi := MeshInstance3D.new()
		wi.set_meta("draped", true)
		wi.name = "WaterAreas"
		wi.mesh = water.commit(null, water_mat)
		wi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(wi)


static func clean_poly(pts: PackedVector2Array) -> PackedVector2Array:
	return _clean(pts)


static func _clean(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		if out.is_empty() or out[out.size() - 1].distance_to(p) > 0.05:
			out.append(p)
	if out.size() > 1 and out[0].distance_to(out[out.size() - 1]) < 0.05:
		out.remove_at(out.size() - 1)
	return out


## Rotation that maps world xz to area-local coordinates aligned with its longest edge.
static func _main_axis(poly: PackedVector2Array) -> Transform2D:
	var best := Vector2.RIGHT
	var bl := 0.0
	for i in poly.size():
		var e := poly[(i + 1) % poly.size()] - poly[i]
		if e.length() > bl:
			bl = e.length()
			best = e / bl
	return Transform2D(Vector2(best.x, -best.y), Vector2(best.y, best.x), Vector2.ZERO)


func _fill(m: Mesh3, poly: PackedVector2Array, col: Color, kind_layer: Vector2, axis: Transform2D) -> void:
	var idx := Geometry2D.triangulate_polygon(poly)
	for t in range(0, idx.size(), 3):
		var a := poly[idx[t]]
		var b := poly[idx[t + 1]]
		var c := poly[idx[t + 2]]
		m.tri(Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y), Vector3(c.x, 0, c.y), Vector3.UP, col,
			axis * a, axis * b, axis * c, kind_layer, kind_layer, kind_layer)


func in_water(p: Vector2) -> bool:
	for poly in _water_polys:
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


# --- Vegetation ----------------------------------------------------------------------

func _load_veg() -> void:
	if _veg_cache.is_empty():  # shared by every tile: same meshes, same materials
		var f := Forest.new()
		f._load_meshes()  # reuse forest.gd's baked meshes + painterly materials
		_veg_cache = f._mesh
		f.free()
	_veg = _veg_cache


func _scatter(n: String, chunk: float, shadows: bool, vis_end: float) -> Scatter:
	var s := Scatter.new()
	s.name = n
	s.chunk_size = chunk
	s.cast_shadows = shadows
	s.visibility_end = vis_end
	add_child(s)
	return s


func _tint(palette: Array) -> Color:
	var c := Color(palette[_rng.randi() % palette.size()])
	var f := _rng.randf_range(0.9, 1.08)
	return Color(c.r * f, c.g * f, c.b * f).srgb_to_linear()


func _xf(p: Vector2, s: float, sink := 0.08) -> Transform3D:
	var b := Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s)
	return Transform3D(b, Vector3(p.x, -sink, p.y))


func _build_vegetation() -> void:
	_load_veg()
	_trunks = StaticBody3D.new()
	_trunks.name = "TreeTrunks"
	_trunks.add_to_group("obstacles")
	add_child(_trunks)
	var trees := _scatter("Trees", 100.0, true, 120.0)
	var trees_far := _scatter("TreesFar", 300.0, false, 600.0)
	trees_far.visibility_begin = 100.0
	var belt_far := _scatter("TreeBelt", 300.0, false, 600.0)
	var grass := _scatter("Grass", 40.0, false, 80.0)

	# OSM tree nodes (street trees, garden trees).
	for poi: Dictionary in src.doc.get("pois", []):
		if str(poi.get("kind")) != "tree":
			continue
		var p := Vector2(float(poi.get("x", 0.0)), float(poi.get("z", 0.0)))
		if not world.in_area(p, 30.0):
			continue
		_tree(trees, trees_far, p, _rng.randf_range(0.7, 1.05), true)
		await world.slice()
	await world.slice()

	# Forest areas.
	var budget := 1600
	var tick := 0
	for poly in _forests:
		var rect := _rect(poly)
		var count := mini(int(rect.get_area() / 45.0), budget)
		for _k in count:
			tick += 1
			if tick % 12 == 0:  # each tree adds a trunk collider (~0.3 ms)
				await world.slice()
			var p := Vector2(_rng.randf_range(rect.position.x, rect.end.x), _rng.randf_range(rect.position.y, rect.end.y))
			if not world.in_area(p, 30.0) or not Geometry2D.is_point_in_polygon(p, poly):
				continue
			if world.trail_distance_at(p.x, p.y) < 5.0:
				continue
			_tree(trees, trees_far, p, _rng.randf_range(0.8, 1.3), true)
			budget -= 1

	# Parks: a few trees, lots of grass tufts.
	var grass_budget := 16000 if not src.tiled else 9000
	for poly in _parks:
		var rect := _rect(poly)
		var n_trees := mini(int(rect.get_area() / 500.0), 40)
		for _k in n_trees:
			var p := Vector2(_rng.randf_range(rect.position.x, rect.end.x), _rng.randf_range(rect.position.y, rect.end.y))
			if Geometry2D.is_point_in_polygon(p, poly) and world.trail_distance_at(p.x, p.y) > 6.0 and world.flat_height_at(p.x, p.y) == 0.0:
				_tree(trees, trees_far, p, _rng.randf_range(0.7, 1.1), true)
				await world.slice()
		var n_grass := mini(int(rect.get_area() / 7.0), grass_budget)
		for _k in n_grass:
			tick += 1
			if tick % 200 == 0:
				await world.slice()
			var p := Vector2(_rng.randf_range(rect.position.x, rect.end.x), _rng.randf_range(rect.position.y, rect.end.y))
			if not Geometry2D.is_point_in_polygon(p, poly) or world.trail_distance_at(p.x, p.y) < 4.0:
				continue
			var tall := _rng.randf() < 0.25
			var tint := _tint(["#a8ad55", "#8fa24c", "#bcb058", "#f4b85c", "#eda548"])
			grass.add_mesh(_veg["grass_tall" if tall else "grass_short"], _xf(p, _rng.randf_range(0.7, 1.1), 0.05), tint)
			grass_budget -= 1
			if _rng.randf() < 0.05:
				grass.add_mesh(_veg["flowers"], _xf(p + Vector2(0.6, 0.3), 1.0, 0.05), _tint(["#fff2f6", "#ffe060", "#ff7050"]))

	# Soft tree belt just past the edge: frames the town and hides the wall (single maps only:
	# a streamed world has no edge).
	var belt := 0
	if not src.tiled:
		var r: float = world.radius
		for _k in 1500:
			var a := _rng.randf() * TAU
			var d := r + world.WALL_MARGIN + 6.0 + pow(_rng.randf(), 1.5) * 70.0
			var p := Vector2(cos(a), sin(a)) * d
			if in_water(p) or world.trail_distance_at(p.x, p.y) < 8.0:
				continue
			_belt_tree(belt_far, p, _rng.randf_range(1.0, 1.6))
			belt += 1
	await world.slice()

	for s: Scatter in [trees, trees_far, belt_far, grass]:
		s.build()
		await world.slice()
	if not src.tiled:
		print("osm_ground: trees %d, belt %d, grass %d" % [trees.instance_total, belt, grass.instance_total])


func _belt_tree(far: Scatter, p: Vector2, s: float) -> void:
	var pine := _rng.randf() < 0.3
	far.add_mesh(_veg["pine_0_lod" if pine else "broadleaf_0_lod"], _xf(p, s, 0.1), _tint(PINE_TINTS if pine else TREE_TINTS))


func _tree(near: Scatter, far: Scatter, p: Vector2, s: float, collide: bool) -> void:
	# Three variants only: every variant costs a draw call per chunk.
	var roll := _rng.randf()
	var mesh_name: String
	var tint: Color
	if roll < 0.15:
		mesh_name = "pine_0"
		tint = _tint(PINE_TINTS)
	elif roll < 0.5:
		mesh_name = "broadleaf_1"
		tint = _tint(TREE_TINTS)
	else:
		mesh_name = "broadleaf_0"
		tint = _tint(TREE_TINTS)
	var xf := _xf(p, s, 0.1)
	near.add_mesh(_veg[mesh_name], xf, tint)
	far.add_mesh(_veg[mesh_name + "_lod"], xf, tint)
	if collide:
		var shape := CylinderShape3D.new()
		shape.radius = 0.35 * s
		shape.height = 5.0
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(p.x, 2.5, p.y)
		_trunks.add_child(cs)


static func _rect(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r
