extends "res://scripts/core/night_env.gd"
## Light over the Vicentino: three times of day for every race on the real roads.
##   "giorno"   high sun, pale Po-valley haze, dry asphalt
##   "tramonto" low orange sun behind the Monti Berici, long shadows, lamps coming on
##   "notte"    dark blue sky, sodium street lamps (a pool of real lights moves with the
##              camera onto the nearest lamp heads), lit windows, wet tarmac if it rains
## Reuses NightEnv's rain/splash; set_time() replaces the neon moods.

const LAMP_POOL := 10
const SODIUM := Color(1.0, 0.62, 0.28)

var time := "notte"
var world: Node3D                  ## OsmWorld, for lamp heads and heights
var _sun: DirectionalLight3D
var _day_sky: ProceduralSkyMaterial
var _pool: Array[OmniLight3D] = []
var _pool_t := 0.0


func _ready() -> void:
	super._ready()
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_max_distance = 160.0
	add_child(_sun)
	_day_sky = ProceduralSkyMaterial.new()
	for i in LAMP_POOL:
		var l := OmniLight3D.new()
		l.light_color = SODIUM
		l.omni_range = 24.0
		l.omni_attenuation = 1.4
		l.light_energy = 2.4
		l.shadow_enabled = false
		l.visible = false
		add_child(l)
		_pool.append(l)


func set_mood(_track_id: String) -> void:
	pass


func set_time(t: String, wet := false) -> void:
	time = t
	var env := environment
	env.volumetric_fog_enabled = false
	env.ssr_enabled = false
	match t:
		"giorno":
			_day_sky.sky_top_color = Color(0.22, 0.42, 0.78)
			_day_sky.sky_horizon_color = Color(0.72, 0.78, 0.84)
			_day_sky.ground_horizon_color = Color(0.7, 0.74, 0.76)
			_day_sky.ground_bottom_color = Color(0.3, 0.3, 0.3)
			_day_sky.sun_angle_max = 20.0
			env.sky.sky_material = _day_sky
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.ambient_light_energy = 0.9
			env.ambient_light_sky_contribution = 0.85
			env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
			env.tonemap_exposure = 1.0
			env.tonemap_white = 6.0
			env.glow_intensity = 0.25
			env.glow_hdr_threshold = 1.4
			env.fog_light_color = Color(0.74, 0.78, 0.84)
			env.fog_density = 0.0011
			env.fog_sky_affect = 0.2
			env.adjustment_saturation = 1.12
			env.adjustment_contrast = 1.04
			_sun.light_color = Color(1.0, 0.96, 0.88)
			_sun.light_energy = 1.35
			_sun.rotation_degrees = Vector3(-52, -35, 0)
			_sun.visible = true
			_moon.visible = false
			_set_globals(1.0, 0.0)
		"tramonto":
			_day_sky.sky_top_color = Color(0.2, 0.26, 0.5)
			_day_sky.sky_horizon_color = Color(1.0, 0.55, 0.28)
			_day_sky.ground_horizon_color = Color(0.85, 0.5, 0.3)
			_day_sky.ground_bottom_color = Color(0.18, 0.14, 0.14)
			_day_sky.sun_angle_max = 40.0
			_day_sky.sun_curve = 0.08
			env.sky.sky_material = _day_sky
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.ambient_light_energy = 0.55
			env.ambient_light_sky_contribution = 0.8
			env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
			env.tonemap_exposure = 1.08
			env.glow_intensity = 0.6
			env.glow_hdr_threshold = 1.0
			env.fog_light_color = Color(0.85, 0.52, 0.34)
			env.fog_density = 0.0016
			env.fog_sky_affect = 0.4
			env.adjustment_saturation = 1.22
			env.adjustment_contrast = 1.08
			_sun.light_color = Color(1.0, 0.6, 0.32)
			_sun.light_energy = 1.25
			_sun.rotation_degrees = Vector3(-9, 115, 0)   # low in the west, over the Berici
			_sun.visible = true
			_moon.visible = false
			_set_globals(0.35, 0.0)
		_:
			env.sky.sky_material = _sky_mat
			_sky_mat.set_shader_parameter("horizon", Color(0.1, 0.07, 0.07))
			_sky_mat.set_shader_parameter("glow", Color(0.95, 0.5, 0.18))
			env.ambient_light_energy = 0.9
			env.ambient_light_sky_contribution = 0.5
			env.ambient_light_color = Color(0.32, 0.3, 0.42)
			env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			env.tonemap_mode = Environment.TONE_MAPPER_ACES
			env.tonemap_exposure = 1.25
			env.glow_intensity = 1.0
			env.glow_hdr_threshold = 0.85
			env.fog_light_color = Color(0.1, 0.07, 0.06)
			env.fog_density = 0.0024
			env.fog_sky_affect = 0.3
			env.adjustment_saturation = 1.15
			_sun.visible = false
			_moon.visible = true
			_moon.light_energy = 0.45
			_set_globals(0.0, 0.85 if wet else 0.15)
	rain.emitting = wet
	_update_pool()


func _set_globals(daylight: float, wet: float) -> void:
	RenderingServer.global_shader_parameter_set("wx_daylight", daylight)
	RenderingServer.global_shader_parameter_set("wx_wet", wet)


func _process(delta: float) -> void:
	super._process(delta)
	_pool_t -= delta
	if _pool_t <= 0.0:
		_pool_t = 0.25
		_update_pool()
	if _follow and is_instance_valid(_follow) and _sun.visible:
		# Keep the shadow cascade centred on the action.
		pass


## Night (and dusk): put the light pool on the lamp heads nearest the camera, ahead first.
func _update_pool() -> void:
	var on := time != "giorno" and world != null and is_instance_valid(world) and _follow != null and is_instance_valid(_follow)
	if not on:
		for l in _pool:
			l.visible = false
		return
	var heads: PackedVector3Array = world.get("lamp_heads")
	var p := _follow.global_position
	var fwd := -_follow.global_basis.z
	var best: Array = []
	for h in heads:
		var d := Vector2(h.x - p.x, h.z - p.z)
		var dd := d.length_squared()
		if dd > 140.0 * 140.0:
			continue
		var ahead := d.normalized().dot(Vector2(fwd.x, fwd.z))
		best.append([dd * (1.6 - ahead * 0.6), h])
	best.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in _pool.size():
		var l := _pool[i]
		if i < best.size():
			var h: Vector3 = best[i][1]
			l.global_position = Vector3(h.x, world.height_at(h.x, h.z) + 5.7, h.z)
			l.light_energy = 4.5 if time == "notte" else 1.6
			l.visible = true
		else:
			l.visible = false
