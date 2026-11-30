extends RefCounted
## Minimap data adapter: turns the current world (forest Terrain, OSM town, trip scene) into
## plain map features in world XZ metres (x east, z south) plus a ground tint per tile.
## Used by scripts/ui/minimap_tiles.gd; nothing here touches the GPU (works headless).
##
## Feature dictionary (also the return value of a world's optional
## `minimap_features(rect: Rect2) -> Dictionary`, e.g. scripts/geo/osm_world.gd):
##   {
##     "areas":     [{"kind": String, "pts": PackedVector2Array}],  # polygons: landcover, "water", "sand"…
##     "lines":     [{"kind": String, "pts": PackedVector2Array, "width": float}],  # roads (OSM kinds),
##                  # "waterway_*", "trail", "route" (trip route), "ferry" (dashed crossing)
##     "buildings": [PackedVector2Array],
##   }
## Every feature overlapping `rect` must be returned (whole, not clipped); duplicates of features
## outside it are harmless. A streaming world returns its newest content too and emits
## WorldManager.world_extended(rect) so the minimap re-renders the tiles under it.

const TOWN := Color("#ebe1c8")
const OFF := Color("#cfbd9b")
const WATER := Color("#8ab5c9")
const WATER_DEEP := Color("#6f9fb8")

## Surface classes of scene_world.gd (Surface enum order) -> map colour.
const SURFACE_COLORS := [
	Color("#b7c98c"),  # GRASS
	Color("#a7b57c"),  # MOSS
	Color("#b3a998"),  # ROCK
	Color("#bfb3a0"),  # SCREE
	Color("#7f7872"),  # BLACK_SAND
	Color("#e6d6a8"),  # LIGHT_SAND
	Color("#f5f2ea"),  # SNOW
	Color("#dce9ec"),  # GLACIER
	Color("#a99f8f"),  # WET_SAND
	Color("#d1d49c"),  # FARMLAND
	Color("#91ab72"),  # FOREST
	Color("#dacdb5"),  # URBAN
	Color("#c2b8a5"),  # RIVER_BED
	Color("#a7a3c6"),  # LUPINE
	Color("#a0b994"),  # WETLAND
	Color("#aca69d"),  # ASPHALT
]

var kind := "forest"
var world: Node3D
## Playable extent (outside it the map shows OFF).
var bounds := Rect2()
## Tile pixels per metre.
var ppm := 1.0
var _forest_water: Node
var _hf: RefCounted       ## scene detail heightfield (scene_heightfield.gd)
var _hf_mid := 0.0
var _hf_span := 1.0


func _init(kind_: String, world_: Node3D) -> void:
	kind = kind_
	world = world_
	if world == null:
		return
	match kind:
		"forest":
			var half := float(world.get("SIZE")) * 0.5 if world.get("SIZE") != null else 200.0
			bounds = Rect2(-half, -half, half * 2.0, half * 2.0)
			ppm = 2.0
			if world.get_parent():
				_forest_water = world.get_parent().get_node_or_null("Water")
		"scene":
			_hf = world.get("detail")
			if _hf:
				var x0: float = _hf.get("x0")
				var z0: float = _hf.get("z0")
				var inset := 30.0
				bounds = Rect2(x0 + inset, z0 + inset, -2.0 * x0 - 2.0 * inset, -2.0 * z0 - 2.0 * inset)
				var lo: float = _hf.get("hmin")
				var hi: float = _hf.get("hmax")
				_hf_mid = lo
				_hf_span = maxf(hi - lo, 1.0)
			else:
				bounds = Rect2(-1000, -1000, 2000, 2000)
			ppm = 1.0
		_:
			var r := float(world.get("radius")) if world.get("radius") != null else 700.0
			var b: Variant = world.get("bounds")
			bounds = (b as Rect2).grow(60.0) if b is Rect2 and (b as Rect2).has_area() else Rect2(-r - 60.0, -r - 60.0, (r + 60.0) * 2.0, (r + 60.0) * 2.0)
			ppm = 1.0


## Grow the playable extent (streaming worlds).
func extend(rect: Rect2) -> void:
	bounds = bounds.merge(rect)


## Features overlapping `rect` (see the header). A world's own minimap_features() wins.
func features(rect: Rect2) -> Dictionary:
	if world == null or not is_instance_valid(world):
		return _empty()
	if world.has_method("minimap_features"):
		return world.minimap_features(rect)
	match kind:
		"forest":
			return _forest_features()
		"scene":
			return _scene_features()
	var d: Variant = world.get("doc")
	return features_from_doc(d if d is Dictionary else {}, rect)


static func _empty() -> Dictionary:
	return {"areas": [], "lines": [], "buildings": []}


static func _pts(raw: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if raw is Array:
		for p: Variant in raw:
			if p is Array and (p as Array).size() >= 2:
				out.append(Vector2(float(p[0]), float(p[1])))
	return out


static func _hits(pts: PackedVector2Array, rect: Rect2) -> bool:
	if pts.is_empty():
		return false
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r.grow(20.0).intersects(rect)


## OpenStreetMap v1 document (docs/osm-map-format.md) -> features overlapping `rect`.
static func features_from_doc(doc: Dictionary, rect: Rect2) -> Dictionary:
	var out := _empty()
	for a: Variant in doc.get("areas", []):
		if not a is Dictionary:
			continue
		var pts := _pts(a.get("pts"))
		if pts.size() >= 3 and _hits(pts, rect):
			out.areas.append({"kind": str(a.get("kind", "")), "pts": pts})
	for r: Variant in doc.get("roads", []):
		if not r is Dictionary or bool(r.get("tunnel", false)):
			continue
		var pts := _pts(r.get("pts"))
		if pts.size() >= 2 and _hits(pts, rect):
			var w: Variant = r.get("width")
			out.lines.append({"kind": str(r.get("kind", "")), "pts": pts, "width": float(w) if w != null else 6.0})
	for b: Variant in doc.get("buildings", []):
		if not b is Dictionary:
			continue
		var pts := _pts(b.get("pts"))
		if pts.size() >= 3 and _hits(pts, rect):
			out.buildings.append(pts)
	return out


static func _circle(c: Vector2, r: float, n := 28) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in n:
		out.append(c + Vector2.from_angle(TAU * k / n) * r)
	return out


func _forest_features() -> Dictionary:
	var out := _empty()
	out.areas.append({"kind": "meadow", "pts": _circle(Vector2.ZERO, 34.0, 40)})
	if _forest_water and is_instance_valid(_forest_water) and float(_forest_water.get("pond_radius")) > 0.0:
		var c: Vector3 = _forest_water.get("pond_center")
		out.areas.append({"kind": "water", "pts": _circle(Vector2(c.x, c.z), float(_forest_water.get("pond_radius")))})
	for key in ["trail_loop", "trail_spur"]:
		var v: Variant = world.get(key)
		if not v is PackedVector3Array or (v as PackedVector3Array).size() < 2:
			continue
		var pts := PackedVector2Array()
		for p: Vector3 in v:
			pts.append(Vector2(p.x, p.z))
		if key == "trail_loop":
			pts.append(pts[0])
		out.lines.append({"kind": "trail", "pts": pts, "width": 5.6})
	return out


func _scene_features() -> Dictionary:
	var out := _empty()
	var doc: Dictionary = world.get("doc") if world.get("doc") is Dictionary else {}
	var wn: Node = world.get("water_node")
	var have_lakes := false
	if wn and wn.get("lakes") is Array and not (wn.get("lakes") as Array).is_empty():
		for lake: Dictionary in wn.get("lakes"):
			out.areas.append({"kind": "water", "pts": lake.pts})
			have_lakes = true
	for a: Variant in doc.get("areas", []):
		if not a is Dictionary:
			continue
		var k := str(a.get("kind", ""))
		if k == "water" and have_lakes:
			continue  # lakes from the water node above (same outlines, already filtered)
		if k in ["parking", "pitch", "water"]:
			var pts := _pts(a.get("pts"))
			if pts.size() >= 3:
				out.areas.append({"kind": k, "pts": pts})
	var lms: Array = world.get("landmarks") if world.get("landmarks") is Array else []
	for lm: Variant in lms:
		if not lm is Dictionary:
			continue
		var t := str(lm.get("type", ""))
		match t:
			"iceberg_field":
				var pts := _pts(lm.get("pts"))
				if pts.size() >= 3:
					out.areas.append({"kind": "water", "pts": pts})
			"hot_spring":
				out.areas.append({"kind": "water", "pts": _circle(Vector2(float(lm.get("x", 0)), float(lm.get("z", 0))), float(lm.get("r", 7.0)), 16)})
			"cabin":
				var s := 5.0 if str(lm.get("size", "small")) == "small" else 7.0
				out.buildings.append(_box(Vector2(float(lm.get("x", 0)), float(lm.get("z", 0))), s, float(lm.get("facing", 0.0))))
			"lookout_tower":
				out.buildings.append(_box(Vector2(float(lm.get("x", 0)), float(lm.get("z", 0))), 3.5, 0.0))
			"dock":
				var p := Vector2(float(lm.get("x", 0)), float(lm.get("z", 0)))
				var f := float(lm.get("facing", 0.0))
				var dir := Vector2(sin(f), cos(f))
				out.lines.append({"kind": "dock", "pts": PackedVector2Array([p, p + dir * float(lm.get("length", 24.0))]), "width": float(lm.get("width", 4.0))})
			"ferry":
				var a: Variant = lm.get("a")
				var b: Variant = lm.get("b")
				if a is Dictionary and b is Dictionary:
					out.lines.append({"kind": "ferry", "pts": PackedVector2Array([
						Vector2(float(a.get("x", 0)), float(a.get("z", 0))), Vector2(float(b.get("x", 0)), float(b.get("z", 0)))]), "width": 2.0})
	for rd: Variant in doc.get("roads", []):
		if rd is Dictionary and str(rd.get("kind", "")).begins_with("waterway"):
			var pts := _pts(rd.get("pts"))
			if pts.size() >= 2:
				var w: Variant = rd.get("width")
				out.lines.append({"kind": str(rd.kind), "pts": pts, "width": float(w) if w != null else 4.0})
	var roads: Variant = world.get("roads")
	if roads is Array:
		for r: Object in roads:
			var pts: PackedVector2Array = r.get("pts")
			if pts.size() < 2:
				continue
			var k := str(r.get("kind"))
			if k != "route" and k in ["unclassified", "residential", "tertiary", "secondary", "primary", "trunk", "motorway", "service", "living_street"] and not bool(r.get("paved")):
				k = "gravel"
			out.lines.append({"kind": k, "pts": pts, "width": float(r.get("width"))})
	for b: Variant in doc.get("buildings", []):
		if b is Dictionary:
			var pts := _pts(b.get("pts"))
			if pts.size() >= 3:
				out.buildings.append(pts)
	return out


static func _box(c: Vector2, half: float, facing: float) -> PackedVector2Array:
	var u := Vector2(cos(facing), -sin(facing)) * half
	var v := Vector2(-u.y, u.x)
	return PackedVector2Array([c - u - v, c + u - v, c + u + v, c - u + v])


# --- ground tint -------------------------------------------------------------------------------

## Ground colour image for a world-space tile `rect` (any resolution, resized by the caller),
## or null for a flat TOWN background (OSM towns). Coroutine: awaits `tick` (may be invalid)
## every few rows so the caller can spread the work over frames.
func ground_tile(rect: Rect2, tick: Callable = Callable()) -> Image:
	if world == null or not is_instance_valid(world):
		return null
	match kind:
		"forest":
			return await _forest_ground(rect, tick)
		"scene":
			return await _scene_ground(rect, tick)
	return null


static var _light := Vector3(-1.0, 1.6, -1.0).normalized()


static func _shade(base: Color, n: Vector3, lift: float) -> Color:
	var k := clampf(1.0 + (n.dot(_light) - _light.y) * 0.85, 0.8, 1.12)
	var c := Color(base.r * k, base.g * k, base.b * k)
	return c.lerp(Color(1, 1, 1), clampf(lift, 0.0, 1.0) * 0.18)


func _forest_ground(rect: Rect2, tick: Callable) -> Image:
	var heights: PackedFloat32Array = world.get("heights")
	var trail: PackedFloat32Array = world.get("trail_dist")
	var res := int(world.get("RES"))
	var cell := float(world.get("CELL"))
	var half := float(world.get("HALF"))
	if heights.size() < (res + 1) * (res + 1):
		return null
	var step := cell * 2.0   # 4 m samples: plenty under bilinear upscaling
	var n := int(rect.size.x / step)
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var grass := Color("#b2c98a")
	var wood := Color("#9db67f")
	var rock := Color("#b4ab9b")
	var dirt := Color("#c9a77d")
	for j in n:
		if j % 16 == 15 and tick.is_valid():
			await tick.call()
		var z := rect.position.y + (j + 0.5) * step
		var gj := clampi(roundi((z + half) / cell), 1, res - 1)
		for i in n:
			var x := rect.position.x + (i + 0.5) * step
			var gi := clampi(roundi((x + half) / cell), 1, res - 1)
			var k := gj * (res + 1) + gi
			var h := heights[k]
			var nrm := Vector3(heights[k - 1] - heights[k + 1], 2.0 * cell, heights[k - res - 1] - heights[k + res + 1]).normalized()
			var td := trail[k] if trail.size() > k else 99.0
			var r := Vector2(x, z).length()
			var base := wood
			if r < 46.0 or td < 9.0:
				base = grass
			if td < 3.2:
				base = dirt
			var edge := maxf(absf(x), absf(z))
			if edge > 168.0:
				base = base.lerp(rock, clampf((edge - 168.0) / 24.0, 0.0, 1.0) * 0.8)
			img.set_pixel(i, j, _shade(base, nrm, (h + 6.0) / 60.0))
	return img


func _scene_ground(rect: Rect2, tick: Callable) -> Image:
	if _hf == null:
		return null
	var cell: float = _hf.get("cell")
	var w: int = _hf.get("w")
	var h: int = _hf.get("h")
	var x0: float = _hf.get("x0")
	var z0: float = _hf.get("z0")
	var heights: PackedFloat32Array = _hf.get("heights")
	var surface: PackedByteArray = _hf.get("surface")
	var sea := bool(world.get("sea"))
	var step := cell
	var n := int(rect.size.x / step)
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var nc := SURFACE_COLORS.size()
	for j in n:
		if j % 16 == 15 and tick.is_valid():
			await tick.call()
		var z := rect.position.y + (j + 0.5) * step
		var gj := clampi(roundi((z - z0) / cell), 1, h - 2)
		for i in n:
			var x := rect.position.x + (i + 0.5) * step
			var gi := clampi(roundi((x - x0) / cell), 1, w - 2)
			var k := gj * w + gi
			var y := heights[k]
			if sea and y < 0.0:
				img.set_pixel(i, j, WATER.lerp(WATER_DEEP, clampf(-y / 25.0, 0.0, 1.0)))
				continue
			var s := surface[k]
			var base: Color = SURFACE_COLORS[s] if s < nc else SURFACE_COLORS[0]
			var nrm := Vector3(heights[k - 1] - heights[k + 1], 2.0 * cell, heights[k - w] - heights[k + w]).normalized()
			img.set_pixel(i, j, _shade(base, nrm, (y - _hf_mid) / _hf_span))
	return img
