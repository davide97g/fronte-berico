extends Node3D
## Street furniture and signage for the OSM town, all in the place's own names:
##  - street name plates at junction corners (white plate, black border, one per
##    named street per junction, de-duplicated along the street)
##  - direction fingerposts at major junctions (arrow plates naming the street
##    each arm leads to, plus "Centro" pointing toward the town centre)
##  - give-way / stop signs where minor streets meet bigger ones (and from POIs)
##  - animated traffic lights at big crossings (and from POIs)
##  - street lamps (POIs + along urban streets), benches, bus stops, fountains,
##    road ref shields ("SP11"), hanging shop signs for cafés/bars/pharmacies
##  - a big "Benvenuti a <name>" board near the spawn
## Meshes are built here procedurally (vertex colours, two shared materials) and
## batched with scatter.gd MultiMeshes; text is Label3D with visibility ranges.

const OsmWorld := preload("res://scripts/geo/osm_world.gd")
const Mesh3 := preload("res://scripts/geo/osm_mesh.gd")
const Scatter := preload("res://scripts/geo/scatter.gd")
const UiTheme := preload("res://scripts/geo/ciam_theme.gd")
const SIGNAL_SHADER := preload("res://shaders/geo/city_signal.gdshader")

const TEXT_PX := 64
const PIXEL := 0.0036
const LABEL_RANGE := 70.0
const MAX_NAME_SIGNS := 260
const MAX_LAMPS := 650

const INK := Color("#1d1b1a")
const PLATE := Color("#f4f1e8")
const POLE := Color("#7c8083")
const POLE_DARK := Color("#3c4744")
const RED := Color("#c0362c")
const BLUE := Color("#2f5d9e")

var world: OsmWorld
var counts := {}
var _mat: StandardMaterial3D
var _glow: StandardMaterial3D
var _signal_mat: ShaderMaterial
var _meshes := {}
var _scatter: Scatter
var _scatter_far: Scatter
var _solid: StaticBody3D
var _labels: Node3D
var _font: Font
var _rng := RandomNumberGenerator.new()
var _bhash := {}  # Vector2i -> Array of footprint indices
var _fps: Array = []
var _name_signs := {}  # name -> Array[Vector2]
## A few positions of interest (tests/screenshots): kind -> Array[Vector3] (pos) / Transform3D.
var landmarks := {}
var src: OsmWorld.Src  ## the map or the tile being built
static var _shared := {}


static func clear_shared() -> void:
	_shared = {}


func build(w: OsmWorld, s: OsmWorld.Src) -> void:
	world = w
	src = s
	_rng.seed = 99 + (s.key.x * 7919 + s.key.y * 104729 if s.tiled else 0)
	_font = UiTheme.font("Nunito", 800)
	if _shared.is_empty():  # one set of meshes/materials for every tile
		_make_materials()
		_make_meshes()
		for k: String in _meshes:
			# scatter.gd names its MultiMeshInstances after the mesh resource path.
			(_meshes[k] as ArrayMesh).resource_path = "res://generated/osm_%s.mesh" % k
		_shared = {"mat": _mat, "glow": _glow, "signal": _signal_mat, "meshes": _meshes}
	else:
		_mat = _shared.mat
		_glow = _shared.glow
		_signal_mat = _shared.signal
		_meshes = _shared.meshes
	_scatter = _new_scatter("Props", 120.0, true, 160.0)
	_scatter_far = _new_scatter("PropsTall", 200.0, true, 320.0)
	_solid = StaticBody3D.new()
	_solid.name = "PropColliders"
	_solid.collision_layer = 0   # Vicenza Underground: poles, signals, benches don't stop a race
	_solid.add_to_group("obstacles")
	add_child(_solid)
	_labels = Node3D.new()
	_labels.name = "Labels"
	add_child(_labels)
	var bb: Node = src.node.get_node_or_null("Buildings")
	if bb:
		_fps = bb.footprints
	_hash_buildings()
	await world.slice()
	await _name_plates()
	await world.slice()
	await _fingerposts()
	await world.slice()
	await _junction_control()
	await world.slice()
	await _lamps()
	await world.slice()
	await _pois()
	await world.slice()
	_ref_shields()
	# The welcome board goes with the spawn (single map: always; streamed: its tile).
	var sp: Vector3 = world.spawn_transform().origin
	if not src.tiled or src.rect.has_point(Vector2(sp.x, sp.z)):
		_welcome()
	await world.slice()
	_scatter.build()
	await world.slice()
	_scatter_far.build()
	if not src.tiled:
		print("osm_props: %s, labels %d" % [counts, _labels.get_child_count()])


func _count(k: String) -> void:
	counts[k] = counts.get(k, 0) + 1


func _new_scatter(n: String, chunk: float, shadows: bool, vis_end: float) -> Scatter:
	var s := Scatter.new()
	s.name = n
	s.chunk_size = chunk
	s.cast_shadows = shadows
	s.visibility_end = vis_end
	add_child(s)
	return s


# --- Materials and meshes ------------------------------------------------------------

func _make_materials() -> void:
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.vertex_color_is_srgb = true
	_mat.roughness = 0.75
	_glow = StandardMaterial3D.new()
	_glow.vertex_color_use_as_albedo = true
	_glow.vertex_color_is_srgb = true
	_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_signal_mat = ShaderMaterial.new()
	_signal_mat.shader = SIGNAL_SHADER


func _mesh(m: Mesh3, mat: Material) -> ArrayMesh:
	return m.commit(null, mat)


func _make_meshes() -> void:
	var I := Transform3D.IDENTITY
	# Plain sign pole (2.9 m).
	var m := Mesh3.new()
	m.cylinder(I, 0.045, 0.045, 2.9, 8, POLE)
	_meshes["pole"] = _mesh(m, _mat)
	# Street name plate, 1 m wide (scaled per instance), centred, facing ±Z.
	m = Mesh3.new()
	m.box(I, Vector3(1.0, 0.4, 0.03), INK)
	m.box(I, Vector3(0.97, 0.365, 0.036), PLATE)
	_meshes["plate"] = _mesh(m, _mat)
	# Arrow plate pointing +X, 1 m long (scaled per instance), white with black rim.
	m = Mesh3.new()
	_arrow_prism(m, 1.0, 0.4, 0.03, INK, 0.0)
	_arrow_prism(m, 0.975, 0.36, 0.036, PLATE, 0.012)
	_meshes["arrow"] = _mesh(m, _mat)
	# Give way: inverted triangle on a pole.
	m = Mesh3.new()
	m.cylinder(I, 0.04, 0.04, 2.3, 8, POLE)
	_tri_plate(m, Vector3(0, 2.3, 0), 0.5, RED, 0.03)
	_tri_plate(m, Vector3(0, 2.3, 0), 0.31, PLATE, 0.036)
	_meshes["give_way"] = _mesh(m, _mat)
	# Stop: red octagon on a pole.
	m = Mesh3.new()
	m.cylinder(I, 0.04, 0.04, 2.3, 8, POLE)
	_octagon(m, Vector3(0, 2.3, 0), 0.38, PLATE, 0.03)
	_octagon(m, Vector3(0, 2.3, 0), 0.35, RED, 0.036)
	_meshes["stop"] = _mesh(m, _mat)
	# Street lamp: tall dark-green pole, curved-ish arm, lamp head.
	m = Mesh3.new()
	m.cylinder(I, 0.09, 0.06, 6.2, 8, POLE_DARK)
	m.cylinder(Transform3D(Basis(), Vector3(0, 0, 0)), 0.16, 0.12, 0.6, 8, POLE_DARK)
	m.box(Transform3D(Basis(), Vector3(0, 6.15, 0.55)), Vector3(0.07, 0.07, 1.1), POLE_DARK)
	m.box(Transform3D(Basis(), Vector3(0, 6.0, 1.1)), Vector3(0.36, 0.2, 0.5), POLE_DARK)
	_meshes["lamp"] = _mesh(m, _mat)
	m = Mesh3.new()
	m.box(Transform3D(Basis(), Vector3(0, 5.88, 1.1)), Vector3(0.3, 0.05, 0.42), Color("#ffe6a8"))
	_meshes["lamp_bulb"] = _mesh(m, _glow)
	# Bench: wooden slats on cast-iron legs.
	m = Mesh3.new()
	for k in 3:
		m.box(Transform3D(Basis(), Vector3(0, 0.45, -0.2 + k * 0.14)), Vector3(1.7, 0.04, 0.11), Color("#9b6a43"))
	for k in 2:
		m.box(Transform3D(Basis(Vector3.RIGHT, -0.25), Vector3(0, 0.72 + k * 0.13, 0.27)), Vector3(1.7, 0.1, 0.03), Color("#9b6a43"))
	for x: float in [-0.7, 0.7]:
		m.box(Transform3D(Basis(), Vector3(x, 0.22, 0.0)), Vector3(0.06, 0.45, 0.5), Color("#2f3432"))
		m.box(Transform3D(Basis(), Vector3(x, 0.65, 0.27)), Vector3(0.06, 0.45, 0.05), Color("#2f3432"))
	_meshes["bench"] = _mesh(m, _mat)
	# Traffic light: pole + housing; lamps in their own animated mesh.
	m = Mesh3.new()
	m.cylinder(I, 0.07, 0.07, 3.0, 8, Color("#4a4f4d"))
	m.box(Transform3D(Basis(), Vector3(0, 3.35, 0)), Vector3(0.34, 1.0, 0.26), Color("#2c302e"))
	m.box(Transform3D(Basis(), Vector3(0, 3.35, -0.02)), Vector3(0.5, 1.14, 0.04), Color("#f2efe6"))
	_meshes["tl_body"] = _mesh(m, _mat)
	m = Mesh3.new()
	for k in 3:
		var y := 3.67 - k * 0.32
		var c := Color.WHITE  # lamp id in UV.x, phase in the instance colour (city_signal.gdshader)
		var q := Vector3(0, y, 0.135)
		m.quad(q + Vector3(-0.1, -0.1, 0), q + Vector3(0.1, -0.1, 0), q + Vector3(0.1, 0.1, 0), q + Vector3(-0.1, 0.1, 0), Vector3.BACK, c,
			Vector2(k, 0), Vector2(k, 0), Vector2(k, 0), Vector2(k, 0))
	_meshes["tl_lamps"] = _mesh(m, _signal_mat)
	# Ref shield (blue, Italian provincial road) on a pole.
	m = Mesh3.new()
	m.box(Transform3D(Basis(), Vector3(0, 0, 0)), Vector3(0.8, 0.42, 0.03), PLATE)
	m.box(Transform3D(Basis(), Vector3(0, 0, 0)), Vector3(0.74, 0.36, 0.036), BLUE)
	_meshes["shield"] = _mesh(m, _mat)
	# Bus stop sign.
	m = Mesh3.new()
	m.cylinder(I, 0.045, 0.045, 2.7, 8, Color("#5a6166"))
	m.box(Transform3D(Basis(), Vector3(0, 2.45, 0)), Vector3(0.5, 0.5, 0.03), Color("#f1c232"))
	m.box(Transform3D(Basis(), Vector3(0, 2.45, 0)), Vector3(0.44, 0.44, 0.036), BLUE)
	_meshes["bus"] = _mesh(m, _mat)
	# Shop blade sign: wall bracket + cream board with terracotta rim.
	m = Mesh3.new()
	m.box(Transform3D(Basis(), Vector3(0, 0.36, 0.45)), Vector3(0.04, 0.04, 0.9), Color("#2f3432"))
	m.box(Transform3D(Basis(), Vector3(0, 0.0, 0.55)), Vector3(0.05, 0.62, 0.86), UiTheme.TERRACOTTA)
	m.box(Transform3D(Basis(), Vector3(0, 0.0, 0.55)), Vector3(0.07, 0.54, 0.78), UiTheme.CREAM)
	_meshes["blade"] = _mesh(m, _mat)
	m = Mesh3.new()
	m.box(Transform3D(Basis(), Vector3(0, 0.36, 0.3)), Vector3(0.04, 0.04, 0.6), Color("#2f3432"))
	m.box(Transform3D(Basis(), Vector3(0, 0.0, 0.5)), Vector3(0.1, 0.62, 0.2), Color("#2fbf4a"))
	m.box(Transform3D(Basis(), Vector3(0, 0.0, 0.5)), Vector3(0.1, 0.2, 0.62), Color("#2fbf4a"))
	_meshes["cross"] = _mesh(m, _glow)


static func _arrow_prism(m: Mesh3, length: float, height: float, depth: float, col: Color, x0: float) -> void:
	var h := height * 0.5
	var tip := height * 0.45
	var pts := [Vector2(x0, -h), Vector2(length - tip, -h), Vector2(length, 0), Vector2(length - tip, h), Vector2(x0, h)]
	var dz := depth * 0.5
	for side: float in [-1.0, 1.0]:
		var n := Vector3(0, 0, side)
		var c := Vector3(length * 0.5, 0, dz * side)
		for i in 5:
			var a: Vector2 = pts[i]
			var b: Vector2 = pts[(i + 1) % 5]
			m.tri(c, Vector3(a.x, a.y, dz * side), Vector3(b.x, b.y, dz * side), n, col)
	for i in 5:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % 5]
		var e := (b - a).normalized()
		var n := Vector3(e.y, -e.x, 0)
		m.quad(Vector3(a.x, a.y, -dz), Vector3(b.x, b.y, -dz), Vector3(b.x, b.y, dz), Vector3(a.x, a.y, dz), n, col)


static func _tri_plate(m: Mesh3, c: Vector3, r: float, col: Color, depth: float) -> void:
	var pts := []
	for k in 3:
		var a := -PI * 0.5 + TAU * k / 3.0 + PI
		pts.append(c + Vector3(cos(a) * r, sin(a) * r, 0))
	for side: float in [-1.0, 1.0]:
		var o := Vector3(0, 0, depth * 0.5 * side)
		m.tri(pts[0] + o, pts[1] + o, pts[2] + o, Vector3(0, 0, side), col if side > 0 else Color("#9a9c9e"))


static func _octagon(m: Mesh3, c: Vector3, r: float, col: Color, depth: float) -> void:
	for side: float in [-1.0, 1.0]:
		var o := Vector3(0, 0, depth * 0.5 * side)
		for k in 8:
			var a0 := TAU * (k + 0.5) / 8.0
			var a1 := TAU * (k + 1.5) / 8.0
			m.tri(c + o, c + o + Vector3(cos(a0), sin(a0), 0) * r, c + o + Vector3(cos(a1), sin(a1), 0) * r,
				Vector3(0, 0, side), col if side > 0 else Color("#9a9c9e"))


# --- Helpers -----------------------------------------------------------------------------

func _hash_buildings() -> void:
	for i in _fps.size():
		var pts: PackedVector2Array = _fps[i]["pts"]
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		for cy in range(floori(lo.y / 30.0), floori(hi.y / 30.0) + 1):
			for cx in range(floori(lo.x / 30.0), floori(hi.x / 30.0) + 1):
				var k := Vector2i(cx, cy)
				if not _bhash.has(k):
					_bhash[k] = []
				_bhash[k].append(i)


## Spot for a pole: off the carriageway and not inside a building.
func _free(p: Vector2, road_margin := 0.4) -> bool:
	return world.road_clearance(p.x, p.y) > road_margin and not _inside_building(p)


func _inside_building(p: Vector2, margin := 0.4) -> bool:
	for i: int in _bhash.get(Vector2i(floori(p.x / 30.0), floori(p.y / 30.0)), []):
		var pts: PackedVector2Array = _fps[i]["pts"]
		if Geometry2D.is_point_in_polygon(p, pts):
			return true
		if margin > 0.0:
			for k in pts.size():
				if Geometry2D.get_closest_point_to_segment(p, pts[k], pts[(k + 1) % pts.size()]).distance_to(p) < margin:
					return true
	return false


## Nearest building wall within max_d: [point on wall, outward normal] or [].
func _nearest_wall(p: Vector2, max_d: float) -> Array:
	var best := []
	var bd := max_d
	var c := Vector2i(floori(p.x / 30.0), floori(p.y / 30.0))
	for cy in range(c.y - 1, c.y + 2):
		for cx in range(c.x - 1, c.x + 2):
			for i: int in _bhash.get(Vector2i(cx, cy), []):
				var pts: PackedVector2Array = _fps[i]["pts"]
				for k in pts.size():
					var a := pts[k]
					var b := pts[(k + 1) % pts.size()]
					if a.distance_to(b) < 1.6:
						continue
					var q := Geometry2D.get_closest_point_to_segment(p, a, b)
					var d := q.distance_to(p)
					if d < bd:
						bd = d
						var e := (b - a).normalized()
						best = [q, Vector2(e.y, -e.x), _fps[i]["height"]]
	return best


static func _yaw_basis(dir: Vector2) -> Basis:
	# Basis whose +X points along dir (in xz), +Y up, +Z = right-hand normal.
	var x := Vector3(dir.x, 0, dir.y).normalized()
	return Basis(x, Vector3.UP, x.cross(Vector3.UP))


## Basis whose +Z faces `normal` (xz).
static func _facing(normal: Vector2) -> Basis:
	var z := Vector3(normal.x, 0, normal.y).normalized()
	var x := Vector3.UP.cross(z)
	return Basis(x, Vector3.UP, z)


func _label(text: String, xf: Transform3D, size_px: int, col: Color, range_end := LABEL_RANGE, font: Font = null) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font if font else _font
	l.font_size = size_px
	l.pixel_size = PIXEL
	l.modulate = col
	l.outline_size = 0
	l.shaded = false
	l.double_sided = false
	l.alpha_cut = Label3D.ALPHA_CUT_OPAQUE_PREPASS
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	l.visibility_range_end = range_end
	l.transform = xf
	_labels.add_child(l)
	return l


## Label on both faces of a thin plate whose local +Z is the front normal.
func _two_sided(text: String, plate_xf: Transform3D, half_depth: float, size_px: int, col: Color, range_end := LABEL_RANGE) -> void:
	var b := plate_xf.basis.orthonormalized()
	_label(text, Transform3D(b, plate_xf.origin + b.z * (half_depth + 0.006)), size_px, col, range_end)
	var back := b.rotated(b.y, PI)
	_label(text, Transform3D(back, plate_xf.origin - b.z * (half_depth + 0.006)), size_px, col, range_end)


func _text_w(text: String, size_px: int) -> float:
	return _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x * PIXEL


func _pole_collider(p: Vector2, r := 0.08) -> void:
	var shape := CylinderShape3D.new()
	shape.radius = r
	shape.height = 3.0
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(p.x, 1.5, p.y)
	_solid.add_child(cs)


func _ground_y(p: Vector2) -> float:
	return world.flat_height_at(p.x, p.y)  # flat; osm_elev lifts the props onto the relief


## A free spot near the corner: tries right then left side of the arm.
func _corner_spot(j: Vector2, arm: Vector2, along: float, across: float) -> Vector2:
	var right := Vector2(-arm.y, arm.x)
	for side: float in [1.0, -1.0]:
		var p := j + arm * along + right * across * side
		if _free(p):
			return p
	return Vector2.INF


func _max_hw_at(j: Dictionary, except_road: int) -> float:
	var hw := 0.0
	for arm: Array in j["arms"]:
		if arm[0] == except_road:
			continue
		var r = world.roads[arm[0]]
		if r.drivable or r.kind == "pedestrian":
			hw = maxf(hw, r.width * 0.5)
	return hw


# --- Street name plates ---------------------------------------------------------------

func _name_plates() -> void:
	var placed := 0
	var keys: Array = src.junction_keys.duplicate()
	# Central junctions first so the cap keeps the most visible ones.
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.length_squared() < b.length_squared())
	for key: Vector2i in keys:
		await world.slice()
		if placed >= MAX_NAME_SIGNS:
			break
		var j: Dictionary = world.junctions[key]
		var jp: Vector2 = j["p"]
		var names := {}
		var vehicular := 0
		for arm: Array in j["arms"]:
			var r = world.roads[arm[0]]
			if r.drivable or r.kind == "pedestrian":
				vehicular += 1
				names[r.name] = arm
		if vehicular < 3 or names.size() < 2:
			continue
		for nm: String in names:
			if nm == "" or _near_same(nm, jp, 70.0):
				continue
			var arm: Array = names[nm]
			var r = world.roads[arm[0]]
			var dir: Vector2 = arm[2]
			var other_hw := _max_hw_at(j, r.idx)
			var p := _corner_spot(jp, dir, other_hw + 2.2, r.width * 0.5 + (world.SIDEWALK_W * 0.6 if r.sidewalks else 1.0))
			if p == Vector2.INF:
				continue
			var y := _ground_y(p)
			var w := _text_w(nm, TEXT_PX) + 0.3
			_scatter.add_mesh(_meshes["pole"], Transform3D(Basis(), Vector3(p.x, y, p.y)))
			var b := _yaw_basis(dir)
			var plate_xf := Transform3D(b, Vector3(p.x, y + 2.62, p.y))
			_scatter.add_mesh(_meshes["plate"], Transform3D(b.scaled_local(Vector3(w, 1, 1)), plate_xf.origin))
			_two_sided(nm, plate_xf, 0.018, TEXT_PX, INK)
			_pole_collider(p)
			if not _name_signs.has(nm):
				_name_signs[nm] = []
			_name_signs[nm].append(jp)
			placed += 1
	counts["name_plates"] = placed


func _near_same(nm: String, p: Vector2, d: float) -> bool:
	for q: Vector2 in _name_signs.get(nm, []):
		if q.distance_to(p) < d:
			return true
	return false


# --- Direction fingerposts ---------------------------------------------------------------

func _fingerposts() -> void:
	var posts: Array[Vector2] = []
	var centre_named := 0
	for key: Vector2i in src.junction_keys:
		await world.slice()
		var j: Dictionary = world.junctions[key]
		var jp: Vector2 = j["p"]
		var majors := 0
		var arms := []
		var seen := {}
		for arm: Array in j["arms"]:
			var r = world.roads[arm[0]]
			if r.rank >= 3:
				majors += 1
			if r.drivable and r.rank >= 2 and r.name != "" and not seen.has(r.name):
				seen[r.name] = true
				arms.append(arm)
		if majors < 2 or j["arms"].size() < 3 or arms.size() < 2:
			continue
		var too_close := false
		for q in posts:
			if q.distance_to(jp) < 140.0:
				too_close = true
				break
		if too_close:
			continue
		# Post on the corner of the first arm; plates point along the other arms.
		var base_arm: Array = arms[0]
		var br = world.roads[base_arm[0]]
		var p := _corner_spot(jp, base_arm[2], _max_hw_at(j, br.idx) + 3.0, br.width * 0.5 + 1.6)
		if p == Vector2.INF:
			continue
		posts.append(jp)
		var y := _ground_y(p)
		_mark("fingerpost", Vector3(p.x, y, p.y))
		var m := Mesh3.new()
		_scatter.add_mesh(_meshes["pole"], Transform3D(Basis().scaled(Vector3(1.3, 1.25, 1.3)), Vector3(p.x, y, p.y)))
		_pole_collider(p, 0.1)
		var entries := []
		for arm: Array in arms:
			entries.append([world.roads[arm[0]].name, arm[2]])
		if jp.length() > 220.0 and centre_named < 12:
			# "Centro" along the arm that best points toward the middle of town.
			var best: Variant = null
			var bd := 0.3
			for arm: Array in j["arms"]:
				var r = world.roads[arm[0]]
				if not r.drivable:
					continue
				var d: float = (arm[2] as Vector2).dot(-jp.normalized())
				if d > bd:
					bd = d
					best = arm[2]
			if best != null:
				entries.push_front(["Centro", best])
				centre_named += 1
		var level := 0
		for e: Array in entries:
			if level >= 4:
				break
			var txt: String = e[0]
			var dir: Vector2 = e[1]
			var w := _text_w(txt, TEXT_PX) + 0.55
			var b := _yaw_basis(dir)
			var origin := Vector3(p.x, y + 3.5 - level * 0.48, p.y) + b.x * 0.06
			_scatter.add_mesh(_meshes["arrow"], Transform3D(b.scaled_local(Vector3(w, 1, 1)), origin))
			var mid := origin + b.x * (w * 0.5 - 0.1)
			_two_sided(txt, Transform3D(b, mid), 0.018, TEXT_PX, INK, 90.0)
			level += 1
		_count("fingerposts")


# --- Give way / stop / traffic lights ----------------------------------------------------

func _junction_control() -> void:
	var lights_at: Array[Vector2] = []
	var keys: Array = src.junction_keys.duplicate()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.length_squared() < b.length_squared())
	for key: Vector2i in keys:
		await world.slice()
		var j: Dictionary = world.junctions[key]
		var jp: Vector2 = j["p"]
		var max_rank := 0
		var majors := 0
		var drivable_arms := []
		for arm: Array in j["arms"]:
			var r = world.roads[arm[0]]
			if not r.drivable:
				continue
			drivable_arms.append(arm)
			max_rank = maxi(max_rank, r.rank)
			if r.rank >= 3:
				majors += 1
		if drivable_arms.size() < 3:
			continue
		# Big crossings: traffic lights.
		if majors >= 3 and drivable_arms.size() >= 4 and lights_at.size() < 14:
			var far := true
			for q in lights_at:
				if q.distance_to(jp) < 160.0:
					far = false
					break
			if far:
				lights_at.append(jp)
				_traffic_lights(j, drivable_arms)
				continue
		# Minor streets ending on a bigger one: give way (sometimes stop).
		if max_rank < 3:
			continue
		for arm: Array in drivable_arms:
			var r = world.roads[arm[0]]
			var is_end: bool = arm[1] == 0 or arm[1] == r.pts.size() - 1
			if not is_end or r.rank >= max_rank or r.rank < 1:
				continue
			var a: Vector2 = arm[2]
			var right := Vector2(a.y, -a.x)  # right-hand side of traffic approaching the junction
			var p: Vector2 = jp + a * (_max_hw_at(j, r.idx) + 2.5) + right * (r.width * 0.5 + 0.7)
			if not _free(p):
				continue
			var kind := "stop" if max_rank >= 5 and _rng.randf() < 0.35 else "give_way"
			_scatter.add_mesh(_meshes[kind], Transform3D(_facing(a), Vector3(p.x, _ground_y(p), p.y)))
			_pole_collider(p, 0.06)
			if kind == "stop":
				var b := _facing(a)
				_label("STOP", Transform3D(b, Vector3(p.x, _ground_y(p) + 2.3, p.y) + b.z * 0.025), 72, Color.WHITE, 60.0)
			_count(kind)
	# Signs and lights from OSM nodes.
	for poi: Dictionary in src.doc.get("pois", []):
		await world.slice()
		var kind := str(poi.get("kind"))
		if kind not in ["stop", "give_way", "traffic_signals"]:
			continue
		var p := Vector2(float(poi.get("x", 0.0)), float(poi.get("z", 0.0)))
		var dir := _road_dir_at(p)
		var off := Vector2(-dir.y, dir.x) * 4.5
		var q := p + off if _free(p + off) else p - off
		if not _free(q):
			continue
		if kind == "traffic_signals":
			_tl(q, dir, 0.0)
		else:
			_scatter.add_mesh(_meshes[kind], Transform3D(_facing(-dir), Vector3(q.x, _ground_y(q), q.y)))
			_count(kind + "_poi")


func _road_dir_at(p: Vector2) -> Vector2:
	var hit: Array = world._nearest(p, false, false, 1)
	if hit[0] < 0:
		return Vector2.RIGHT
	var r = world.roads[hit[0]]
	var k: int = world._closest_index(r, p)
	var k2 := k + 1 if k + 1 < r.pts.size() else k - 1
	var d: Vector2 = (r.pts[k2] - r.pts[k]).normalized()
	return d if k2 > k else -d


func _traffic_lights(j: Dictionary, arms: Array) -> void:
	var jp: Vector2 = j["p"]
	var axis: Vector2 = arms[0][2]
	for arm: Array in arms:
		var r = world.roads[arm[0]]
		var a: Vector2 = arm[2]
		var right := Vector2(a.y, -a.x)
		var p: Vector2 = jp + a * (_max_hw_at(j, r.idx) + 1.5) + right * (r.width * 0.5 + 0.9)
		if not _free(p, 0.3):
			continue
		var phase := 0.0 if absf(a.dot(axis)) > 0.7 else 0.5
		_tl(p, a, phase)


func _mark(kind: String, v: Variant) -> void:
	if not landmarks.has(kind):
		landmarks[kind] = []
	landmarks[kind].append(v)


func _tl(p: Vector2, facing: Vector2, phase: float) -> void:
	_mark("traffic_light", Vector3(p.x, 0, p.y))
	var xf := Transform3D(_facing(facing), Vector3(p.x, _ground_y(p), p.y))
	_scatter.add_mesh(_meshes["tl_body"], xf)
	_scatter.add_mesh(_meshes["tl_lamps"], xf, Color(phase, 0, 0, 1))
	_pole_collider(p, 0.1)
	_count("traffic_lights")


# --- Lamps ----------------------------------------------------------------------------------

func _lamp(p: Vector2, over: Vector2) -> void:
	var xf := Transform3D(_facing(over), Vector3(p.x, _ground_y(p), p.y))
	_scatter_far.add_mesh(_meshes["lamp"], xf)
	_scatter_far.add_mesh(_meshes["lamp_bulb"], xf)
	world.lamp_heads.append(Vector3(p.x + over.x * 1.1, 0.0, p.y + over.y * 1.1))   # y: relief at use
	_pole_collider(p, 0.12)
	_count("lamps")


func _lamps() -> void:
	var n := 0
	for poi: Dictionary in src.doc.get("pois", []):
		await world.slice()
		if str(poi.get("kind")) != "street_lamp":
			continue
		var p := Vector2(float(poi.get("x", 0.0)), float(poi.get("z", 0.0)))
		if not world.in_area(p, 30.0) or _inside_building(p, 0.3) or world.road_clearance(p.x, p.y) < 0.2:
			continue
		var hit: Array = world._nearest(p, true, false, 1)
		var over := Vector2.RIGHT
		if hit[0] >= 0:
			var r = world.roads[hit[0]]
			var q := r.pts[world._closest_index(r, p)] as Vector2
			if q.distance_to(p) > 0.5:
				over = (q - p).normalized()
		_lamp(p, over)
		n += 1
	# Along urban streets every ~30 m, alternating sides, away from junctions.
	for r in src.roads:
		await world.slice()
		if not r.sidewalks or r.bridge or n >= MAX_LAMPS:
			continue
		var length: float = r.s[r.s.size() - 1]
		var step := 30.0
		var s := 12.0
		var side := 1.0
		while s < length - 8.0 and n < MAX_LAMPS:
			var i := r.s.bsearch(s)
			i = clampi(i, 1, r.pts.size() - 1)
			var t: float = (s - r.s[i - 1]) / maxf(r.s[i] - r.s[i - 1], 0.01)
			var c: Vector2 = r.pts[i - 1].lerp(r.pts[i], t)
			var d: Vector2 = (r.pts[i] - r.pts[i - 1]).normalized()
			var right := Vector2(-d.y, d.x)
			var p: Vector2 = c + right * side * (r.width * 0.5 + world.SIDEWALK_W - 0.35)
			if not _near_junction(c, 9.0) and not _inside_building(p, 0.5) and world.road_clearance(p.x, p.y) > 0.3:
				_lamp(p, -right * side)
				n += 1
			s += step
			side = -side


func _near_junction(p: Vector2, d: float) -> bool:
	var c := Vector2i(roundi(p.x * 10.0), roundi(p.y * 10.0))
	var cell := Vector2i(floori(p.x / 20.0), floori(p.y / 20.0))
	for key: Vector2i in _junction_cells.get(cell, []):
		if Vector2(key - c).length() * 0.1 < d:
			return true
	return false


var _junction_cells := {}:
	get:
		if _junction_cells.is_empty():
			for key: Vector2i in world.junctions:
				var p: Vector2 = world.junctions[key]["p"]
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						var cell := Vector2i(floori(p.x / 20.0) + dx, floori(p.y / 20.0) + dy)
						if not _junction_cells.has(cell):
							_junction_cells[cell] = []
						_junction_cells[cell].append(key)
		return _junction_cells


# --- POIs: benches, bus stops, fountains, shop signs ----------------------------------------

func _pois() -> void:
	var shop_kinds := {"cafe": "Caffè", "bar": "Bar", "restaurant": "Ristorante", "pharmacy": "Farmacia", "bank": "Banca", "fuel": "Benzina"}
	for poi: Dictionary in src.doc.get("pois", []):
		await world.slice()
		var kind := str(poi.get("kind"))
		var p := Vector2(float(poi.get("x", 0.0)), float(poi.get("z", 0.0)))
		if not world.in_area(p, 30.0):
			continue
		var nm := str(poi.get("name")) if poi.get("name") != null else ""
		match kind:
			"bench":
				if _inside_building(p, 0.3) or world.road_clearance(p.x, p.y, false) < 0.5:
					continue
				var dir := _road_dir_at(p)
				var xf := Transform3D(_yaw_basis(dir), Vector3(p.x, _ground_y(p), p.y))
				_scatter.add_mesh(_meshes["bench"], xf)
				_count("benches")
			"bus_stop":
				if not _free(p, 0.2):
					var dir0 := _road_dir_at(p)
					var side := Vector2(-dir0.y, dir0.x)
					var hit0: Array = world._nearest(p, true, false, 1)
					var hw0: float = world.roads[hit0[0]].width * 0.5 + 1.2 if hit0[0] >= 0 else 4.0
					var c0 := p
					if hit0[0] >= 0:
						var r0 = world.roads[hit0[0]]
						c0 = r0.pts[world._closest_index(r0, p)]
					p = c0 + side * hw0 if _free(c0 + side * hw0, 0.2) else c0 - side * hw0
					if not _free(p, 0.2):
						continue
				var dir := _road_dir_at(p)
				var b := _yaw_basis(dir)
				var xf := Transform3D(b, Vector3(p.x, _ground_y(p), p.y))
				_scatter.add_mesh(_meshes["bus"], xf)
				_two_sided("BUS", Transform3D(b, xf.origin + Vector3.UP * 2.45), 0.018, 56, Color.WHITE, 50.0)
				_pole_collider(p, 0.06)
				_count("bus_stops")
			"fountain":
				_fountain(p)
			_:
				if shop_kinds.has(kind):
					_shop_sign(p, nm if nm != "" else shop_kinds[kind], kind)


func _shop_sign(p: Vector2, text: String, kind: String) -> void:
	if text.length() > 22:
		text = text.substr(0, 21) + "…"
	var wall := _nearest_wall(p, 18.0)
	if wall.is_empty():
		return
	var q: Vector2 = wall[0]
	var n: Vector2 = wall[1]
	var h: float = wall[2]
	if h < 4.0:
		return
	var y := minf(3.4, h - 0.8)
	# Blade sign sticks out of the wall, board plane perpendicular to it.
	var b := _facing(n)
	var xf := Transform3D(b, Vector3(q.x, y, q.y))
	if kind == "pharmacy":
		_scatter.add_mesh(_meshes["cross"], xf)
		_count("pharmacy_crosses")
		return
	_scatter.add_mesh(_meshes["blade"], xf)
	# Text on both faces of the board (faces point along the wall).
	var board := xf.origin + b.z * 0.55
	var side_b := Basis(b.z, Vector3.UP, -b.x)  # +Z of label = wall tangent
	var size_px := TEXT_PX if _text_w(text, TEXT_PX) < 0.72 else int(TEXT_PX * 0.72 / _text_w(text, TEXT_PX) * 1.0)
	size_px = maxi(size_px, 26)
	var l := _label(text, Transform3D(side_b, board + side_b.z * 0.04), size_px, UiTheme.INK, 60.0)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.width = 0.72 / PIXEL
	var back := side_b.rotated(Vector3.UP, PI)
	var l2 := _label(text, Transform3D(back, board + back.z * 0.04), size_px, UiTheme.INK, 60.0)
	l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l2.width = 0.72 / PIXEL
	_count("shop_signs")


func _fountain(p: Vector2) -> void:
	var m := Mesh3.new()
	var stone := Color("#d9cfbd")
	m.cylinder(Transform3D(Basis(), Vector3.ZERO), 2.2, 2.2, 0.55, 20, stone, false)
	m.cylinder(Transform3D(Basis(), Vector3.ZERO), 1.95, 1.95, 0.55, 20, stone, false)
	m.cylinder(Transform3D(Basis(), Vector3.ZERO), 0.35, 0.25, 1.6, 10, stone)
	m.cylinder(Transform3D(Basis(), Vector3(0, 1.6, 0)), 0.8, 0.6, 0.25, 14, stone)
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh(m, _mat)
	mi.position = Vector3(p.x, 0, p.y)
	add_child(mi)
	var water := Mesh3.new()
	for k in 20:
		var a0 := TAU * k / 20.0
		var a1 := TAU * (k + 1) / 20.0
		water.tri(Vector3(0, 0.45, 0), Vector3(cos(a0), 0, sin(a0)) * 2.0 + Vector3(0, 0.45, 0),
			Vector3(cos(a1), 0, sin(a1)) * 2.0 + Vector3(0, 0.45, 0), Vector3.UP, Color.WHITE)
	var wi := MeshInstance3D.new()
	var ground: Node = src.node.get_node_or_null("Ground")
	wi.mesh = water.commit(null, ground.get("water_mat") if ground else null)
	wi.position = mi.position
	add_child(wi)
	var shape := CylinderShape3D.new()
	shape.radius = 2.2
	shape.height = 1.2
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(p.x, 0.6, p.y)
	_solid.add_child(cs)
	_count("fountains")


# --- Ref shields -------------------------------------------------------------------------------

func _ref_shields() -> void:
	var done := {}
	for r in src.roads:
		if r.ref == "" or not r.drivable or r.pts.size() < 2:
			continue
		var length: float = r.s[r.s.size() - 1]
		if length < 30.0:
			continue
		var i := clampi(r.s.bsearch(length * 0.5), 1, r.pts.size() - 1)
		var c: Vector2 = r.pts[i - 1].lerp(r.pts[i], 0.5)
		var close := false
		for q: Vector2 in done.get(r.ref, []):
			if q.distance_to(c) < 250.0:
				close = true
		if close:
			continue
		var d: Vector2 = (r.pts[i] - r.pts[i - 1]).normalized()
		var right := Vector2(-d.y, d.x)
		var p: Vector2 = c + right * (r.width * 0.5 + 1.4)
		if not _free(p):
			p = c - right * (r.width * 0.5 + 1.4)
			if not _free(p):
				continue
		var y := _ground_y(p)
		_scatter.add_mesh(_meshes["pole"], Transform3D(Basis(), Vector3(p.x, y, p.y)))
		var b := _facing(-d)
		var xf := Transform3D(b, Vector3(p.x, y + 2.55, p.y))
		_scatter.add_mesh(_meshes["shield"], xf)
		_two_sided(r.ref, xf, 0.018, 80, Color.WHITE, 90.0)
		_pole_collider(p)
		if not done.has(r.ref):
			done[r.ref] = []
		done[r.ref].append(c)
		_count("ref_shields")


# --- Welcome board -----------------------------------------------------------------------------

func _welcome() -> void:
	var sp := world.spawn_transform()
	var fwd := Vector2(sp.basis.z.x, sp.basis.z.z).normalized()
	var right := Vector2(-fwd.y, fwd.x)
	var start := Vector2(sp.origin.x, sp.origin.z)
	var hit: Array = world._nearest(start, true, false, 1)
	var hw: float = world.roads[hit[0]].width * 0.5 if hit[0] >= 0 else 3.0
	var p := Vector2.INF
	# Walk the road ahead of the spawn until there is room for a 4.6 m board.
	var route := world.route_ahead(sp, 300.0)
	for k in range(5, route.size() - 1, 2):
		var a := route[k]
		var b := route[k + 1]
		if a.distance_to(b) < 0.5:
			continue
		var d := (b - a).normalized()
		var rr := Vector2(-d.y, d.x)
		var hit2: Array = world._nearest(a, true, false, 1)
		var hw2: float = world.roads[hit2[0]].width * 0.5 if hit2[0] >= 0 else hw
		for side: float in [1.0, -1.0]:
			var q := a + rr * side * (hw2 + 2.4)
			if not _inside_building(q, 1.0) and not _inside_building(q + d * 2.3, 0.6) and not _inside_building(q - d * 2.3, 0.6) \
					and not _inside_building(a + rr * side * hw2, 0.3) and world.road_clearance(q.x, q.y) > 1.2:
				p = q
				fwd = d
				right = rr * side
				break
		if p != Vector2.INF:
			break
	if p == Vector2.INF:
		p = start + fwd * 20.0 + right * (hw + 2.6)
	var y := _ground_y(p)
	# Face the driver coming from the spawn, slightly turned toward the road.
	var b := _facing((-fwd - right * 0.35).normalized())
	var root := Transform3D(b, Vector3(p.x, y, p.y))
	var m := Mesh3.new()
	var wood := Color("#7a5236")
	for x: float in [-1.9, 1.9]:
		m.box(Transform3D(Basis(), Vector3(x, 1.25, 0)), Vector3(0.16, 2.5, 0.16), wood)
	m.box(Transform3D(Basis(), Vector3(0, 2.15, 0)), Vector3(4.6, 1.7, 0.1), UiTheme.TERRACOTTA)
	m.box(Transform3D(Basis(), Vector3(0, 2.15, 0)), Vector3(4.36, 1.46, 0.14), UiTheme.CREAM)
	m.box(Transform3D(Basis(), Vector3(0, 3.06, 0)), Vector3(4.8, 0.12, 0.3), wood)
	var mi := MeshInstance3D.new()
	mi.name = "WelcomeBoard"
	mi.mesh = _mesh(m, _mat)
	mi.transform = root
	add_child(mi)
	_mark("welcome", root)
	var title := UiTheme.title_font()
	var small := _label("Benvenuti a", Transform3D(b, root * Vector3(0, 2.62, 0.08)), 70, UiTheme.TERRACOTTA_LO, 250.0, title)
	small.pixel_size = 0.004
	var name_txt := world.place_name if world.place_name != "" else "?"
	var big_px := 150
	var w := title.get_string_size(name_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big_px).x * 0.004
	if w > 4.1:
		big_px = int(big_px * 4.1 / w)
	var big := _label(name_txt, Transform3D(b, root * Vector3(0, 2.02, 0.08)), big_px, UiTheme.INK, 250.0, title)
	big.pixel_size = 0.004
	for x: float in [-1.9, 1.9]:
		_pole_collider(Vector2((root * Vector3(x, 0, 0)).x, (root * Vector3(x, 0, 0)).z), 0.12)
	_count("welcome")
