extends Node3D
## Real depth on the palazzi around the arena. The facade shader (shaders/geo/building.gdshader)
## paints windows, shutters, doors and shop fronts on flat walls; this mirrors its layout
## exactly (same cells, floors, seeds and hashes) and adds the 3D parts that make a Vicenza
## street read as real: cornicione under the eaves, marcapiano, stone plinth, window frames
## and sills, wooden shutters standing proud of the wall (open beside the window or closed over
## it), balconies with iron railings, shop awnings, drainpipes and portals.
## Everything is MultiMesh (one draw per part kind).

const SPACING := [3.2, 3.0, 3.6, 2.0, 6.0, 5.0, 3.6, 3.0, 3.4, 3.2, 1.0]
const STONE := Color(0.9, 0.87, 0.8)
const STONE_D := Color(0.78, 0.75, 0.69)
const PLINTH := Color(0.72, 0.68, 0.62)
const IRON := Color(0.08, 0.08, 0.085)

var stats := {"buildings": 0, "windows": 0, "shutters": 0, "balconies": 0, "awnings": 0}
var _parts := {}                 ## kind -> [Transform3D, Color] list
var _f32 := PackedFloat32Array([0.0])


func build(world: Node3D, area: Rect2) -> void:
	for src in world.tiles.values():
		var bb: Node = src.node.get_node_or_null("Buildings") if src.node else null
		if bb == null:
			continue
		for f: Dictionary in bb.footprints:
			if not f.has("seed"):
				continue
			var c: Vector2 = f.centre
			if not area.has_point(c):
				continue
			_building(f)
	_commit()
	print("facades: %s" % [stats])


# --------------------------------------------------------------------------------------
# Shader mirror
# --------------------------------------------------------------------------------------

func _r(x: float) -> float:
	_f32[0] = x
	return _f32[0]


func _fract(x: float) -> float:
	return _r(x - floorf(x))


## c_hash12 from city_common.gdshaderinc, in float32 steps.
func _hash12(p: Vector2) -> float:
	var p3 := Vector3(_fract(_r(p.x * 0.1031)), _fract(_r(p.y * 0.1031)), _fract(_r(p.x * 0.1031)))
	var dd := _r(p3.x * _r(p3.y + 33.33) + p3.y * _r(p3.z + 33.33) + p3.z * _r(p3.x + 33.33))
	p3 += Vector3(dd, dd, dd)
	p3 = Vector3(_r(p3.x), _r(p3.y), _r(p3.z))
	return _fract(_r(_r(p3.x + p3.y) * p3.z))


func _h1(p: Vector2) -> float:
	return _hash12(Vector2(_r(p.x * 1.37 + 3.1), _r(p.y * 1.37 + 7.7)))


func _building(f: Dictionary) -> void:
	var t: int = f.type
	var italian := t in [0, 1, 2, 6, 8, 9]
	if not italian and t != 5:
		return
	stats.buildings += 1
	var pts: PackedVector2Array = f.pts
	var base: float = f.base
	var eave: float = f.height
	var fh: float = maxf(float(f.fh), 1.0)
	var spc: float = SPACING[t]
	var vseed: float = _r(float(f.seed) * 0.9)
	var floors := maxi(1, int(floorf(eave / fh + 0.5)))
	var has_shutters := t in [0, 1, 8, 9] and _h1(Vector2(vseed * 7.0, 1.0)) < 0.8
	var hs := _h1(Vector2(vseed * 3.0, 5.0))
	var shutter_col := Color(0.36, 0.5, 0.36) if hs < 0.5 else (Color(0.55, 0.38, 0.26) if hs < 0.8 else Color(0.6, 0.64, 0.56))
	var balconies := floors >= 2 and fposmod(float(f.id) * 0.6180339, 1.0) < 0.45
	var ww := 0.62
	var y0 := 0.3
	var y1 := 0.82
	var arched := false
	match t:
		5:
			ww = 0.55; y1 = 0.78; arched = true
		6:
			ww = 0.7; y0 = 0.24; y1 = 0.86
		8:
			ww = 0.55; y1 = 0.8; arched = true
	var n_pts := pts.size()
	for i in n_pts:
		var a := pts[i]
		var c := pts[(i + 1) % n_pts]
		var len := a.distance_to(c)
		if len < 0.5:
			continue
		var d := (c - a) / len
		var n := Vector2(d.y, -d.x)                 # outward (CCW footprint)
		# horizontal bands: plinth, marcapiano, cornicione (slightly longer: corners overlap)
		_band("plinth", a, d, n, len, 0.1, base, 0.0, 0.75, 0.05, PLINTH)
		if floors >= 2 and t != 5:
			_band("stone", a, d, n, len, 0.16, base, fh - 0.08, 0.16, 0.08, STONE)
		if t != 5:
			_band("cornice", a, d, n, len, 0.7, base, eave - 0.34, 0.34, 0.38, STONE * 0.97)
			_band("stone", a, d, n, len, 0.4, base, eave - 0.46, 0.12, 0.16, STONE_D)
		# drainpipe at every other corner of taller houses
		if i % 2 == 0 and eave > 6.0 and t != 5:
			_put("pipe", Transform3D(Basis().scaled(Vector3(0.09, eave, 0.09)), _w(a, d, n, 0.25, base + eave * 0.5, 0.08)), Color(0.42, 0.36, 0.3))
		var cells := floori((len - 0.5) / spc) if len >= spc * 0.85 else 0
		if cells <= 0:
			continue
		var off := (len - cells * spc) * 0.5
		var door_cell := int(floorf(vseed * cells))
		var shop_row := (t == 2 or ((t == 1 or t == 9) and vseed > 0.55 and floors >= 3))
		for k in cells:
			var along := off + (k + 0.5) * spc
			for fl in floors:
				var wy0 := fl * fh + y0 * fh
				var wy1 := fl * fh + y1 * fh
				if wy1 > eave - 0.25:
					continue
				if fl == 0 and shop_row:
					_awning(a, d, n, along, base, fh, spc, vseed, k)
					continue
				if fl == 0 and k == door_cell and t in [0, 1, 6, 8, 9]:
					_portal(a, d, n, along, base)
					continue
				_window(a, d, n, along, base, wy0, wy1, ww, arched)
				if has_shutters:
					var cell_h := _h1(Vector2(k + vseed * 91.0, fl + t * 17.0))
					_shutters(a, d, n, along, base, wy0, wy1, ww, cell_h > 0.72, shutter_col)
				if balconies and fl >= 1 and fl <= 2 and k == cells / 2 and cells >= 3:
					_balcony(a, d, n, along, base + wy0, ww)


## World position of a point on wall a->(a+d*len): `along` metres, height y, `out` metres proud.
func _w(a: Vector2, d: Vector2, n: Vector2, along: float, y: float, out: float) -> Vector3:
	var p := a + d * along + n * out
	return Vector3(p.x, y, p.y)


func _basis(d: Vector2, n: Vector2, size: Vector3) -> Basis:
	# x along the wall, y up, z out of the wall
	return Basis(Vector3(d.x, 0, d.y) * size.x, Vector3.UP * size.y, Vector3(n.x, 0, n.y) * size.z)


func _put(kind: String, xf: Transform3D, col: Color) -> void:
	if not _parts.has(kind):
		_parts[kind] = []
	_parts[kind].append([xf, col])


func _box(kind: String, a: Vector2, d: Vector2, n: Vector2, along: float, y: float, size: Vector3, out: float, col: Color) -> void:
	_put(kind, Transform3D(_basis(d, n, size), _w(a, d, n, along, y, out)), col)


## Horizontal band along the whole wall (wall_len), `extra` m longer so corners overlap.
func _band(kind: String, a: Vector2, d: Vector2, n: Vector2, wall_len: float, extra: float, base: float, y: float, h: float, depth: float, col: Color) -> void:
	_box(kind, a, d, n, wall_len * 0.5, base + y + h * 0.5, Vector3(wall_len + extra, h, depth), depth * 0.5, col)


func _window(a: Vector2, d: Vector2, n: Vector2, along: float, base: float, y0: float, y1: float, ww: float, arched: bool) -> void:
	stats.windows += 1
	var h := y1 - y0
	var fw := 0.11
	# jambs
	for s in [-1.0, 1.0]:
		_box("stone", a, d, n, along + s * (ww + fw * 0.5), base + y0 + h * 0.5, Vector3(fw, h, 0.06), 0.03, STONE)
	# sill (proud, with a drip edge)
	_box("stone", a, d, n, along, base + y0 - 0.05, Vector3(ww * 2.0 + 0.36, 0.08, 0.2), 0.1, STONE)
	# lintel / arch keystone
	if arched:
		for j in 5:
			var ang := PI * (0.1 + 0.2 * j)
			var r := ww + fw * 0.5
			_box("stone", a, d, n, along + cos(ang) * r, base + y1 - ww + sin(ang) * r, Vector3(0.24, 0.12, 0.06), 0.03, STONE)
	else:
		_box("stone", a, d, n, along, base + y1 + 0.07, Vector3(ww * 2.0 + fw * 2.0 + 0.1, 0.14, 0.08), 0.04, STONE)
	# dark reveal: the glass sits back from the frame
	_box("reveal", a, d, n, along, base + y0 + h * 0.5, Vector3(ww * 2.0, h, 0.02), 0.012, Color(0.05, 0.05, 0.05))


func _shutters(a: Vector2, d: Vector2, n: Vector2, along: float, base: float, y0: float, y1: float, ww: float, closed: bool, col: Color) -> void:
	stats.shutters += 1
	var h := y1 - y0
	if closed:
		for s in [-1.0, 1.0]:
			_box("shutter", a, d, n, along + s * ww * 0.5, base + y0 + h * 0.5, Vector3(ww - 0.01, h, 0.04), 0.05, col)
	else:
		for s in [-1.0, 1.0]:
			_box("shutter", a, d, n, along + s * ww * 1.48, base + y0 + h * 0.5, Vector3(ww * 0.9, h, 0.035), 0.03, col)


func _balcony(a: Vector2, d: Vector2, n: Vector2, along: float, y: float, ww: float) -> void:
	stats.balconies += 1
	var w := ww * 2.0 + 0.9
	var depth := 0.85
	_box("stone", a, d, n, along, y - 0.07, Vector3(w, 0.14, depth), depth * 0.5, STONE)
	_box("stone", a, d, n, along, y - 0.2, Vector3(w - 0.2, 0.12, depth - 0.15), (depth - 0.15) * 0.5, STONE_D)
	# railing: front + sides (bars texture with alpha), top rail
	_box("rail", a, d, n, along, y + 0.5, Vector3(w, 0.95, 0.03), depth - 0.03, IRON)
	for s in [-1.0, 1.0]:
		var xf := Transform3D(_basis(Vector2(n.x, n.y), Vector2(-d.x, -d.y), Vector3(depth, 0.95, 0.03)), _w(a, d, n, along + s * (w * 0.5 - 0.02), y + 0.5, depth * 0.5))
		_put("rail", xf, IRON)
	_box("iron", a, d, n, along, y + 0.98, Vector3(w + 0.04, 0.04, 0.05), depth - 0.03, IRON)


func _awning(a: Vector2, d: Vector2, n: Vector2, along: float, base: float, fh: float, spc: float, vseed: float, k: int) -> void:
	stats.awnings += 1
	var sw := spc * 0.42 + 0.2
	var red := _h1(Vector2(vseed * 13.0, k)) < 0.5
	var col := Color(0.62, 0.27, 0.2) if red else Color(0.27, 0.42, 0.33)
	var reach := 1.15
	var top := base + fh * 0.92
	var drop := fh * 0.2
	var slope := atan2(drop, reach)
	var length := sqrt(reach * reach + drop * drop)
	# tilted panel: rotate about the wall axis
	var b := Basis(Vector3(d.x, 0, d.y), -slope) * _basis(d, n, Vector3(sw * 2.0, 0.03, length))
	_put("awning", Transform3D(b, _w(a, d, n, along, top - drop * 0.5, reach * 0.5)), col)
	# valance
	_box("awning", a, d, n, along, top - drop - 0.12, Vector3(sw * 2.0, 0.24, 0.02), reach, col)
	for s in [-1.0, 1.0]:
		_box("iron", a, d, n, along + s * sw, top - drop * 0.5, Vector3(0.02, 0.02, reach), reach * 0.5, IRON)


func _portal(a: Vector2, d: Vector2, n: Vector2, along: float, base: float) -> void:
	for s in [-1.0, 1.0]:
		_box("stone", a, d, n, along + s * 0.78, base + 1.3, Vector3(0.22, 2.6, 0.1), 0.05, STONE)
	_box("stone", a, d, n, along, base + 2.7, Vector3(1.9, 0.26, 0.14), 0.07, STONE)
	_box("stone", a, d, n, along, base + 0.08, Vector3(1.9, 0.16, 0.45), 0.22, STONE_D)    # step
	_box("reveal", a, d, n, along, base + 1.2, Vector3(1.3, 2.4, 0.02), 0.012, Color(0.28, 0.18, 0.11))


# --------------------------------------------------------------------------------------
# MultiMeshes
# --------------------------------------------------------------------------------------

func _tex_stripes(w: int, h: int, period: int, a: Color, b: Color, horizontal: bool, alpha_gaps := false) -> ImageTexture:
	var img := Image.create(w, h, true, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var q := (y if horizontal else x) % period
			var on := q < period / 2
			var c := a if on else b
			if alpha_gaps and not on:
				c = Color(0, 0, 0, 0)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _material(kind: String) -> Material:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.9
	match kind:
		"shutter":
			m.albedo_texture = _tex_stripes(16, 64, 6, Color(1, 1, 1), Color(0.72, 0.72, 0.72), true)
			m.uv1_scale = Vector3(1, 1, 1)
		"awning":
			m.albedo_texture = _tex_stripes(64, 8, 16, Color(1, 1, 1), Color(3.0, 3.0, 2.8) * 0.33, false)
			m.uv1_scale = Vector3(3, 1, 1)
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.95
		"rail":
			m.albedo_texture = _tex_stripes(64, 8, 8, Color(1, 1, 1), Color(1, 1, 1), false, true)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.5
			m.uv1_scale = Vector3(6, 1, 1)
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.metallic = 0.6
			m.roughness = 0.5
		"iron", "pipe":
			m.metallic = 0.5
			m.roughness = 0.55
		"reveal":
			m.roughness = 0.4
	return m


const CELL := 60.0              ## MultiMesh chunk size: culling + visibility range per chunk
const FAR := 140.0              ## past this the painted facade alone reads fine (and does not shimmer)


func _commit() -> void:
	var mats := {}
	for kind: String in _parts:
		mats[kind] = _material(kind)
		var cells := {}
		for it: Array in _parts[kind]:
			var o: Vector3 = (it[0] as Transform3D).origin
			var k := Vector2i(floori(o.x / CELL), floori(o.z / CELL))
			if not cells.has(k):
				cells[k] = []
			cells[k].append(it)
		for k: Vector2i in cells:
			var list: Array = cells[k]
			var centre := Vector3((k.x + 0.5) * CELL, 0, (k.y + 0.5) * CELL)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = _unit_mesh(kind)
			mm.instance_count = list.size()
			for i in list.size():
				var xf: Transform3D = list[i][0]
				xf.origin -= centre
				mm.set_instance_transform(i, xf)
				mm.set_instance_color(i, list[i][1])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Facade_%s_%d_%d" % [kind, k.x, k.y]
			mmi.multimesh = mm
			mmi.position = centre
			mmi.material_override = mats[kind]
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if kind in ["cornice", "stone", "awning", "shutter"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			# small parts go first; bands and awnings (big, cheap) a little later
			var far := FAR if kind in ["reveal", "rail", "iron", "pipe", "shutter"] else FAR * 1.6
			mmi.visibility_range_end = far
			mmi.visibility_range_end_margin = 25.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			add_child(mmi)
	_parts.clear()


var _meshes := {}
func _unit_mesh(kind: String) -> Mesh:
	var key := "pipe" if kind == "pipe" else "box"
	if _meshes.has(key):
		return _meshes[key]
	var m: Mesh
	if key == "pipe":
		var cm := CylinderMesh.new()
		cm.top_radius = 0.5
		cm.bottom_radius = 0.5
		cm.height = 1.0
		cm.radial_segments = 8
		cm.rings = 1
		m = cm
	else:
		var bm := BoxMesh.new()
		bm.size = Vector3.ONE
		m = bm
	_meshes[key] = m
	return m
