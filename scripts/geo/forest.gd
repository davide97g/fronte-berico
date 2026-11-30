extends Node3D
## Stylized painterly vegetation: card-canopy trees (birch, broadleaf, pine),
## leafy bushes, golden grass, weeds and flowers, plus a few Kenney stumps,
## logs and mushrooms. Meshes and textures are baked by tools/gen_vegetation.gd
## into res://assets/vegetation/. Trail and meadow stay clear of trees; trunks
## collide. Everything is chunked MultiMeshes so tiles frustum-cull.

const Terrain := preload("res://scripts/geo/terrain.gd")
const Scatter := preload("res://scripts/geo/scatter.gd")
const VEG := "res://assets/vegetation/"
const KENNEY := "res://assets/kenney/nature/"
const FOLIAGE_SHADER := preload("res://shaders/geo/foliage.gdshader")
const TreeImpostor := preload("res://scripts/geo/tree_impostor.gd")
const GRASS_SHADER := preload("res://shaders/geo/grass.gdshader")

const TREE_LOD_DIST := 90.0
const TREE_VARIANTS := 2
const PROPS := ["mushroom_redGroup", "mushroom_tanGroup", "stump_old", "stump_round", "log", "log_large"]

# Palettes (sRGB). Autumn mix like "Over the Hill": golds, oranges, reds, deep greens.
const BIRCH_TINTS := ["#f2bf45", "#e8a53a", "#f7d060", "#c4bb48", "#a9b543", "#ee9135"]
const BROAD_TINTS := ["#4a7a33", "#5d8a38", "#3a6630", "#e0782f", "#c8552c", "#9a3a2a", "#d9a63a"]
const PINE_TINTS := ["#5f8a4c", "#527d58", "#6c9152", "#58845d"]
const BUSH_TINTS := ["#3e7136", "#4c7f3a", "#5a8a3c", "#3a6a3a", "#d0702f", "#b0472d", "#d99a38"]
const GRASS_GOLD := ["#f4b85c", "#eda548", "#f8c870", "#e89c45", "#f2b052", "#e6a85a"]
const GRASS_GREEN := ["#a8ad55", "#8fa24c", "#bcb058"]
const WEED_TINTS := ["#e2702f", "#d65a2c", "#f08a38", "#c24a2a", "#e8a03c"]
const FLOWER_TINTS := ["#fff2f6", "#d8b0f0", "#ffe060", "#ff7050", "#a8a0ff"]

var _rng := RandomNumberGenerator.new()
var _density := FastNoiseLite.new()
var _kind := FastNoiseLite.new()
var _meadow := FastNoiseLite.new()
var _terrain: Terrain
var _solid: StaticBody3D
var _mesh := {}  # name -> Mesh


func populate(terrain: Terrain) -> void:
	var t0 := Time.get_ticks_msec()
	_terrain = terrain
	_rng.seed = 4242
	_density.seed = 17
	_density.frequency = 0.012
	_kind.seed = 29
	_kind.frequency = 0.02
	_meadow.seed = 31
	_meadow.frequency = 0.03
	_load_meshes()

	_solid = StaticBody3D.new()
	_solid.name = "Colliders"
	_solid.add_to_group("obstacles")   # car.gd cheat "fantasma" drives through them
	add_child(_solid)

	# full trees nearer than TREE_LOD_DIST, LOD beyond: handed over per tree in the shaders
	# (foliage / bark far_cut, near_cut), the tile ranges only cull (see scene_vegetation.gd)
	var trees := _scatter("Trees", 64.0, true, TREE_LOD_DIST)
	var trees_far := _scatter("Trees far", 100.0, false, 0.0)
	trees_far.visibility_begin = TREE_LOD_DIST
	trees.range_slack = true
	trees_far.range_slack = true
	TreeImpostor.track_eye(self)
	var bushes := _scatter("Bushes", 60.0, true, 260.0)
	var grass := _scatter("Grass", 40.0, false, 65.0 + 30.0)
	var grass_far := _scatter("Grass far", 50.0, false, 140.0 + 36.0)
	var props := _scatter("Props", 0.0, false, 0.0)

	_place_trees(trees, trees_far, 1800)
	_place_bushes(bushes, 2600)
	_place_grass(grass, grass_far)
	_place_props(props)

	for s in [trees, trees_far, bushes, grass, grass_far, props]:
		s.build()
	print("forest: trees %d, bushes %d, grass %d+%d, props %d in %d ms" % [trees.instance_total,
		bushes.instance_total, grass.instance_total, grass_far.instance_total, props.instance_total,
		Time.get_ticks_msec() - t0])


func _scatter(n: String, chunk: float, shadows: bool, vis_end: float) -> Scatter:
	var s := Scatter.new()
	s.name = n
	s.chunk_size = chunk
	s.cast_shadows = shadows
	s.visibility_end = vis_end
	add_child(s)
	return s


# --- Assets ------------------------------------------------------------------

func _load_meshes() -> void:
	var leaf_tex: Texture2D = load(VEG + "textures/leaves.png")
	var grass_tex: Texture2D = load(VEG + "textures/grass.png")
	var foliage := ShaderMaterial.new()
	foliage.shader = FOLIAGE_SHADER
	foliage.set_shader_parameter("leaf_tex", leaf_tex)
	var grass_near := ShaderMaterial.new()
	grass_near.shader = GRASS_SHADER
	grass_near.set_shader_parameter("grass_tex", grass_tex)
	grass_near.set_shader_parameter("fade_start", 45.0)
	grass_near.set_shader_parameter("fade_end", 65.0)
	var grass_far := grass_near.duplicate() as ShaderMaterial
	grass_far.set_shader_parameter("fade_start", 110.0)
	grass_far.set_shader_parameter("fade_end", 140.0)
	var bark_birch := StandardMaterial3D.new()
	bark_birch.albedo_texture = load(VEG + "textures/bark_birch.png")
	bark_birch.albedo_color = Color("#eceae6")
	bark_birch.roughness = 0.9
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = load(VEG + "textures/bark.png")
	bark.albedo_color = Color("#6e5444")
	bark.roughness = 1.0
	var mats := {"foliage": foliage, "grass": grass_near, "bark": bark, "bark_birch": bark_birch}
	var near := {"foliage": foliage.duplicate()}
	near.foliage.set_shader_parameter("far_cut", TREE_LOD_DIST)
	var lod := {"foliage": foliage.duplicate()}
	lod.foliage.set_shader_parameter("near_cut", TREE_LOD_DIST)
	for b: String in ["bark", "bark_birch"]:
		near[b] = TreeImpostor.bark_material(mats[b], 0.0, TREE_LOD_DIST)
		lod[b] = TreeImpostor.bark_material(mats[b], TREE_LOD_DIST, 0.0)

	var names := []
	for k in TREE_VARIANTS:
		for t in ["birch_%d", "broadleaf_%d", "pine_%d"]:
			names.append_array([t % k, (t % k) + "_lod"])
	names.append_array(["bush_0", "bush_1", "grass_short", "grass_tall", "grass_big", "weed", "flowers"])
	for n in names:
		var mesh := (load(VEG + "meshes/%s.res" % n) as ArrayMesh).duplicate() as ArrayMesh
		var tree: bool = n.begins_with("birch") or n.begins_with("broadleaf") or n.begins_with("pine")
		for i in mesh.get_surface_count():
			var sn := mesh.surface_get_name(i)
			var mat: Material = mats.get(sn)
			if tree:
				mat = (lod if n.ends_with("_lod") else near).get(sn, mat)
			if n == "grass_big":
				mat = grass_far
			mesh.surface_set_material(i, mat)
		_mesh[n] = mesh


func _tint(palette: Array) -> Color:
	var c := Color(palette[_rng.randi() % palette.size()])
	var f := _rng.randf_range(0.9, 1.08)
	return Color(c.r * f, c.g * f, c.b * f).srgb_to_linear()


# --- Placement ---------------------------------------------------------------

## Objects with blocks(x, z, margin) -> bool (rocks, water); set before populate().
var blockers: Array = []


func _random_point(margin: float = 188.0) -> Vector2:
	var p := Vector2.ZERO
	for _try in 6:
		p = Vector2(_rng.randf_range(-margin, margin), _rng.randf_range(-margin, margin))
		if not _blocked(p):
			return p
	return p


func _blocked(p: Vector2) -> bool:
	for b in blockers:
		if b.blocks(p.x, p.y, 0.6):
			return true
	return false


func _in_meadow(p: Vector2, extra: float = 0.0) -> bool:
	return p.length() < Terrain.MEADOW_RADIUS + extra


func _ground_xf(p: Vector2, scale: float, sink: float = 0.0, tilt: float = 0.04) -> Transform3D:
	# sink deeper on slopes so the downhill edge of wide cards doesn't float
	sink += (1.0 - _terrain.normal_at(p.x, p.y).y) * 2.0 * minf(scale, 1.5)
	var basis := Basis(Vector3.UP, _rng.randf() * TAU)
	basis = Basis(Vector3(_rng.randf_range(-1, 1), 0, _rng.randf_range(-1, 1)).normalized(),
		_rng.randf_range(0.0, tilt)) * basis
	basis = basis.scaled(Vector3.ONE * scale)
	return Transform3D(basis, Vector3(p.x, _terrain.height_at(p.x, p.y) - sink, p.y))


func _place_trees(scatter: Scatter, far: Scatter, target: int) -> void:
	var placed := 0
	var attempts := 0
	while placed < target and attempts < target * 12:
		attempts += 1
		var p := _random_point()
		var d := _terrain.trail_distance_at(p.x, p.y)
		if d < 6.5 or _in_meadow(p, 6.0):
			continue
		var keep := 0.32 + _density.get_noise_2d(p.x, p.y) * 1.4 + (0.35 if d < 16.0 else 0.0)
		if _rng.randf() > keep:
			continue
		var h := _terrain.height_at(p.x, p.y)
		# birch groves / broadleaf patches by noise, pines take over higher up
		var pine_bias := clampf(0.18 + h / 45.0, 0.12, 0.85)
		var birchy := _kind.get_noise_2d(p.x, p.y) * 0.5 + 0.5
		var roll := _rng.randf()
		var v := _rng.randi() % TREE_VARIANTS
		var mesh_name: String
		var tint: Color
		var trunk_r: float
		if roll < pine_bias:
			mesh_name = "pine_%d" % v
			tint = _tint(PINE_TINTS)
			trunk_r = 0.3
		elif _rng.randf() < birchy * 1.2:
			mesh_name = "birch_%d" % v
			tint = _tint(BIRCH_TINTS)
			trunk_r = 0.22
		else:
			mesh_name = "broadleaf_%d" % v
			tint = _tint(BROAD_TINTS)
			trunk_r = 0.4
		var s := _rng.randf_range(0.75, 1.25)
		var xf := _ground_xf(p, s, 0.1, 0.05)
		scatter.add_mesh(_mesh[mesh_name], xf, tint)
		far.add_mesh(_mesh[mesh_name + "_lod"], xf, tint)
		_add_trunk(Vector3(p.x, h, p.y), trunk_r * s)
		placed += 1


func _add_trunk(base: Vector3, radius: float) -> void:
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = 6.0
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = base + Vector3(0, 2.5, 0)
	_solid.add_child(cs)


func _place_bushes(scatter: Scatter, count: int) -> void:
	for _k in count:
		var p := _random_point(186.0)
		var d := _terrain.trail_distance_at(p.x, p.y)
		if d < 4.2 or _in_meadow(p, 2.0):
			continue
		# denser in the woods and lining the trail edges
		var keep := 0.35 + _density.get_noise_2d(p.x, p.y) * 1.2 + (0.4 if d < 10.0 else 0.0)
		if _rng.randf() > keep:
			continue
		var s := _rng.randf_range(0.7, 1.4)
		scatter.add_mesh(_mesh["bush_%d" % (_rng.randi() % 2)], _ground_xf(p, s, 0.15, 0.12), _tint(BUSH_TINTS))
	# lush clumps lining the trail
	var trail := _terrain.trail_loop
	for _k in 700:
		var c := trail[_rng.randi() % trail.size()]
		var off := Vector2(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1)).normalized() * _rng.randf_range(5.0, 11.0)
		var p := Vector2(c.x, c.z) + off
		if _terrain.trail_distance_at(p.x, p.y) < 4.6 or _in_meadow(p, 2.0):
			continue
		scatter.add_mesh(_mesh["bush_%d" % (_rng.randi() % 2)], _ground_xf(p, _rng.randf_range(0.7, 1.3), 0.15, 0.12), _tint(BUSH_TINTS))


func _grass_tint(p: Vector2) -> Color:
	var green := _meadow.get_noise_2d(p.x, p.y) * 0.5 + 0.5
	return _tint(GRASS_GREEN if _rng.randf() < smoothstep(0.55, 0.8, green) else GRASS_GOLD)


func _place_grass(near: Scatter, far: Scatter) -> void:
	# Near layer: small + tall tufts, densest along the trail and in open ground.
	for _k in 75000:
		var p := _random_point(190.0)
		var d := _terrain.trail_distance_at(p.x, p.y)
		if d < 2.9:
			continue
		if _density.get_noise_2d(p.x * 2.0, p.y * 2.0) < -0.35 and _rng.randf() < 0.6:
			continue
		var n := _terrain.normal_at(p.x, p.y)
		if n.y < 0.78:
			continue
		var s := _rng.randf_range(0.8, 1.25)
		if d < 4.5:
			s *= 0.6
		var tall := _rng.randf() < 0.35 and not _in_meadow(p)
		near.add_mesh(_mesh["grass_tall" if tall else "grass_short"], _ground_xf(p, s, 0.05, 0.15), _grass_tint(p))
	# Weeds and wildflowers in patches.
	for _k in 5000:
		var p := _random_point(186.0)
		if _terrain.trail_distance_at(p.x, p.y) < 3.3:
			continue
		var m := _meadow.get_noise_2d(p.x * 1.7, p.y * 1.7)
		if m < -0.1:
			continue
		if _rng.randf() < 0.7:
			near.add_mesh(_mesh["weed"], _ground_xf(p, _rng.randf_range(0.7, 1.4), 0.05, 0.2), _tint(WEED_TINTS))
		else:
			near.add_mesh(_mesh["flowers"], _ground_xf(p, _rng.randf_range(0.8, 1.2), 0.05, 0.15), _tint(FLOWER_TINTS))
	# Far layer: big sparse tufts that stay visible to mid distance.
	for _k in 18000:
		var p := _random_point(192.0)
		if _terrain.trail_distance_at(p.x, p.y) < 4.0:
			continue
		if _terrain.normal_at(p.x, p.y).y < 0.75:
			continue
		far.add_mesh(_mesh["grass_big"], _ground_xf(p, _rng.randf_range(0.8, 1.3), 0.05, 0.12), _grass_tint(p))


func _place_props(scatter: Scatter) -> void:
	for _k in 260:
		var p := _random_point(185.0)
		if _terrain.trail_distance_at(p.x, p.y) < 5.0 or _in_meadow(p, 4.0):
			continue
		if _density.get_noise_2d(p.x, p.y) < 0.0:
			continue
		var model: String = PROPS[_rng.randi() % PROPS.size()]
		scatter.add(KENNEY + model + ".glb", _ground_xf(p, _rng.randf_range(2.5, 4.0), 0.05, 0.08))

