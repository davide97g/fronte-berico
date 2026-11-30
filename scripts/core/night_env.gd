extends WorldEnvironment
## Night look: custom sky, ACES-ish filmic tonemap, strong bloom so neon and lamps glow,
## SSR for wet-road reflections, SSAO, distance + volumetric fog that catches the lights,
## slight saturation/contrast push. Rain particles follow the camera (set_follow()), with
## splash rings on the ground under it. set_mood(track_id) tints fog/sky per venue.

const SKY := preload("res://shaders/night_sky.gdshader")

const SPLASH := preload("res://shaders/splash.gdshader")

var rain: GPUParticles3D
var splash: GPUParticles3D
var _follow: Node3D
var _ground_y := 0.0
var _ray_t := 0.0
var _sky_mat: ShaderMaterial
var _moon: DirectionalLight3D


func _ready() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	sm.shader = SKY
	sky.sky_material = sm
	_sky_mat = sm
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.6
	env.ambient_light_energy = 0.5
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.9
	env.glow_strength = 1.05
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 0.95
	env.glow_hdr_scale = 1.6
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	for lvl in 7:
		env.set_glow_level(lvl, [0.0, 1.0, 1.0, 0.8, 0.6, 0.35, 0.0][lvl])
	env.ssr_enabled = true
	env.ssr_max_steps = 96
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.25
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 1.6
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.12, 0.08, 0.16)
	env.fog_light_energy = 1.0
	env.fog_density = 0.0028
	env.fog_sky_affect = 0.35
	env.fog_aerial_perspective = 0.25
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.008
	env.volumetric_fog_albedo = Color(0.8, 0.8, 0.9)
	env.volumetric_fog_emission = Color(0.02, 0.01, 0.03)
	env.volumetric_fog_length = 120.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_ambient_inject = 0.15
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 1.18
	environment = env
	# Faint cold moonlight for silhouettes (no shadows: lamps do the work).
	_moon = DirectionalLight3D.new()
	_moon.light_color = Color(0.45, 0.5, 0.8)
	_moon.light_energy = 0.12
	_moon.rotation_degrees = Vector3(-55, 30, 0)
	_moon.shadow_enabled = false
	add_child(_moon)
	_make_rain()
	_make_splash()


func set_quality(level: int) -> void:
	environment.volumetric_fog_enabled = level >= 2
	environment.ssr_enabled = level >= 1
	environment.ssao_enabled = level >= 1
	if splash:
		splash.amount = 700 if level >= 2 else 300
		splash.visible = level >= 1


## Per-venue night mood: Shinkai = violet city glow; Kaigan docks = colder teal haze off
## the water with more sodium in the clouds.
func set_mood(track_id: String) -> void:
	if environment == null:
		return
	match track_id:
		"kaigan":
			environment.fog_light_color = Color(0.06, 0.1, 0.13)
			environment.fog_density = 0.0036
			environment.volumetric_fog_albedo = Color(0.75, 0.85, 0.9)
			environment.volumetric_fog_density = 0.011
			if _sky_mat:
				_sky_mat.set_shader_parameter("horizon", Color(0.08, 0.1, 0.14))
				_sky_mat.set_shader_parameter("glow", Color(0.6, 0.35, 0.12))
		"amber":   # sodium lamps over the docks
			environment.fog_light_color = Color(0.16, 0.09, 0.04)
			environment.fog_density = 0.0034
			environment.volumetric_fog_albedo = Color(0.95, 0.75, 0.5)
			if _sky_mat:
				_sky_mat.set_shader_parameter("horizon", Color(0.14, 0.08, 0.05))
				_sky_mat.set_shader_parameter("glow", Color(0.9, 0.45, 0.12))
		"violet":
			environment.fog_light_color = Color(0.12, 0.05, 0.18)
			environment.fog_density = 0.0032
			environment.volumetric_fog_albedo = Color(0.85, 0.6, 1.0)
			if _sky_mat:
				_sky_mat.set_shader_parameter("horizon", Color(0.12, 0.05, 0.18))
				_sky_mat.set_shader_parameter("glow", Color(0.7, 0.2, 0.8))
		"toxic":
			environment.fog_light_color = Color(0.04, 0.12, 0.1)
			environment.fog_density = 0.0038
			environment.volumetric_fog_albedo = Color(0.6, 1.0, 0.8)
			if _sky_mat:
				_sky_mat.set_shader_parameter("horizon", Color(0.04, 0.12, 0.1))
				_sky_mat.set_shader_parameter("glow", Color(0.3, 0.8, 0.5))
		"neon":
			environment.fog_light_color = Color(0.16, 0.06, 0.14)
			environment.fog_density = 0.003
			environment.volumetric_fog_albedo = Color(1.0, 0.6, 0.85)
		_:
			environment.fog_light_color = Color(0.12, 0.08, 0.16)
			environment.fog_density = 0.0028


func set_follow(n: Node3D) -> void:
	_follow = n


func _process(_d: float) -> void:
	if rain and _follow and is_instance_valid(_follow):
		var p := _follow.global_position
		rain.global_position = p + Vector3.UP * 12.0
		if splash:
			splash.emitting = rain.emitting
			var fwd := -_follow.global_basis.z
			fwd.y = 0.0
			splash.global_position = Vector3(p.x, _ground_y + 0.04, p.z) + fwd.normalized() * 8.0


func _physics_process(delta: float) -> void:
	_ray_t -= delta
	if _ray_t > 0.0 or _follow == null or not is_instance_valid(_follow):
		return
	_ray_t = 0.2
	var p := _follow.global_position
	var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 2.0, p + Vector3.DOWN * 40.0, 1)
	var h: Dictionary = _follow.get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		_ground_y = float(h["position"].y)


func _make_splash() -> void:
	splash = GPUParticles3D.new()
	splash.amount = 700
	splash.lifetime = 0.45
	splash.visibility_aabb = AABB(Vector3(-25, -2, -25), Vector3(50, 4, 50))
	splash.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(18, 0, 18)
	pm.gravity = Vector3.ZERO
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.0
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	splash.process_material = pm
	var pl := PlaneMesh.new()
	pl.size = Vector2(0.35, 0.35)
	var mat := ShaderMaterial.new()
	mat.shader = SPLASH
	pl.material = mat
	splash.draw_pass_1 = pl
	splash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(splash)


func _make_rain() -> void:
	rain = GPUParticles3D.new()
	rain.amount = 9000
	rain.lifetime = 1.1
	rain.visibility_aabb = AABB(Vector3(-40, -30, -40), Vector3(80, 45, 80))
	rain.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(35, 2, 35)
	pm.direction = Vector3(0.08, -1, 0.02)
	pm.spread = 2.0
	pm.initial_velocity_min = 22.0
	pm.initial_velocity_max = 26.0
	pm.gravity = Vector3(0, -9.8, 0)
	pm.collision_mode = ParticleProcessMaterial.COLLISION_DISABLED
	rain.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.012, 0.55)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.75, 0.8, 0.95, 0.22)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.billboard_keep_scale = true
	q.material = mat
	rain.draw_pass_1 = q
	add_child(rain)
