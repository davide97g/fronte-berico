extends Node3D
## Combat effects, pooled: muzzle flashes (light + emissive cross quads), tracers, impact
## puffs/sparks, bullet-hole decals, explosions (flash, fireball, smoke, scorch).

const MAX_DECALS := 90
const MAX_TRACERS := 40

var _decals: Array[Decal] = []
var _di := 0
var _tracers: Array = []          ## [MeshInstance3D, from, to, t, life]
var _flashes: Array = []          ## [Node3D, t]
var _hole_tex: Texture2D
var _scorch_tex: Texture2D
var _tracer_mat: StandardMaterial3D
var _flash_mat: StandardMaterial3D
var _puff: GPUParticles3D
var _sparks: GPUParticles3D
var _blood: GPUParticles3D
var _smoke: GPUParticles3D
var _fire: GPUParticles3D


func _ready() -> void:
	_hole_tex = _radial_tex(64, Color(0.02, 0.02, 0.02, 1.0), 0.32, 0.5)
	_scorch_tex = _radial_tex(128, Color(0.03, 0.03, 0.03, 0.9), 0.15, 0.5)
	_tracer_mat = StandardMaterial3D.new()
	_tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer_mat.albedo_color = Color(1.0, 0.85, 0.5, 0.85)
	_tracer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_tracer_mat.emission_enabled = true
	_tracer_mat.emission = Color(1.0, 0.7, 0.3)
	_tracer_mat.emission_energy_multiplier = 6.0
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.albedo_texture = _radial_tex(64, Color(1.0, 0.8, 0.45, 1.0), 0.0, 0.5, true)
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flash_mat.albedo_color = Color(1.0, 0.75, 0.4)
	for i in MAX_TRACERS:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.025, 0.025, 1.0)
		mi.mesh = bm
		mi.material_override = _tracer_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_tracers.append([mi, Vector3.ZERO, Vector3.ZERO, 0.0, 0.0])
	_puff = _particles(Color(0.6, 0.57, 0.52, 0.8), 10, 0.45, 2.2, 0.12, false)
	_sparks = _particles(Color(1.0, 0.75, 0.35, 1.0), 8, 0.25, 7.0, 0.025, true)
	_blood = _particles(Color(0.45, 0.02, 0.02, 0.9), 14, 0.35, 2.6, 0.06, false)
	_smoke = _particles(Color(0.22, 0.21, 0.2, 0.75), 40, 3.5, 4.0, 1.4, false)
	_fire = _particles(Color(1.0, 0.55, 0.15, 1.0), 40, 0.45, 9.0, 0.7, true)
	(_smoke.process_material as ParticleProcessMaterial).gravity = Vector3(0, 1.4, 0)
	(_smoke.process_material as ParticleProcessMaterial).damping_min = 2.0
	(_smoke.process_material as ParticleProcessMaterial).damping_max = 3.0


func _radial_tex(size: int, c: Color, inner: float, outer: float, soft := false) -> Texture2D:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - size * 0.5, y + 0.5 - size * 0.5).length() / size
			var a := 1.0 - smoothstep(inner, outer, d)
			if soft:
				a = pow(a, 2.0)
			var col := c
			col.a = c.a * a
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


func _particles(c: Color, amount: int, life: float, speed: float, size: float, emissive: bool) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount * 6
	p.lifetime = life
	p.one_shot = false
	p.emitting = false
	p.explosiveness = 1.0
	p.local_coords = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 55.0
	pm.initial_velocity_min = speed * 0.4
	pm.initial_velocity_max = speed
	pm.gravity = Vector3(0, -9.8 if emissive else -2.0, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	var grad := Gradient.new()
	grad.set_color(0, c)
	var c2 := c
	c2.a = 0.0
	grad.set_color(1, c2)
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.5))
	sc.add_point(Vector2(1, 1.6 if not emissive else 0.3))
	var ct := CurveTexture.new()
	ct.curve = sc
	pm.scale_curve = ct
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = _radial_tex(32, Color.WHITE, 0.0, 0.5, true)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if emissive else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	if emissive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	q.material = m
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-400, -50, -400), Vector3(800, 200, 800))
	add_child(p)
	return p


func _burst(p: GPUParticles3D, pos: Vector3, normal: Vector3, count: int) -> void:
	# emit along +Y of the emission frame: local Y = normal
	var y := normal.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	var xf := Transform3D(Basis(x, y, x.cross(y)), pos)
	for i in count:
		p.emit_particle(xf, Vector3.ZERO, Color.WHITE, Color.WHITE,
			GPUParticles3D.EMIT_FLAG_POSITION)


## Bullet hits something: puff of dust, sparks on hard stuff, hole decal on the world.
func impact(pos: Vector3, normal: Vector3, flesh: bool, world_hit: bool) -> void:
	if flesh:
		_burst(_blood, pos, normal, 6)
		return
	_burst(_puff, pos + normal * 0.03, normal, 4)
	if randf() < 0.6:
		_burst(_sparks, pos + normal * 0.02, normal, 3)
	if world_hit:
		_hole(pos, normal, randf_range(0.07, 0.11), _hole_tex)


func _hole(pos: Vector3, normal: Vector3, size: float, tex: Texture2D) -> void:
	var d: Decal
	if _decals.size() < MAX_DECALS:
		d = Decal.new()
		d.cull_mask = 1
		d.upper_fade = 0.2
		d.lower_fade = 0.2
		d.distance_fade_enabled = true
		d.distance_fade_begin = 40.0
		d.distance_fade_length = 20.0
		add_child(d)
		_decals.append(d)
	else:
		d = _decals[_di]
		_di = (_di + 1) % MAX_DECALS
	d.texture_albedo = tex
	d.size = Vector3(size, 0.1, size)
	var y := normal.normalized()
	var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
	d.global_transform = Transform3D(Basis(x, y, x.cross(y)).rotated(y, randf() * TAU), pos)


func tracer(from: Vector3, to: Vector3) -> void:
	for t: Array in _tracers:
		if not (t[0] as MeshInstance3D).visible:
			t[1] = from
			t[2] = to
			t[3] = 0.0
			t[4] = from.distance_to(to) / 900.0 + 0.02
			(t[0] as MeshInstance3D).visible = true
			return


func muzzle_flash(at: Node3D, big := 1.0) -> void:
	var root := Node3D.new()
	at.add_child(root)
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.7, 0.35)
	l.light_energy = 3.5 * big
	l.omni_range = 5.0 * big
	l.shadow_enabled = false
	root.add_child(l)
	for i in 3:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.22, 0.22) * big * randf_range(0.8, 1.25)
		mi.mesh = q
		mi.material_override = _flash_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.rotation = Vector3(0, PI * 0.5 * i, randf() * TAU) if i < 2 else Vector3(PI * 0.5, 0, randf() * TAU)
		mi.layers = at.get_meta("vis_layers", 1) if at.has_meta("vis_layers") else 1
		root.add_child(mi)
	if at.has_meta("vis_layers"):
		l.layers = at.get_meta("vis_layers")
	_flashes.append([root, 0.0])


func explosion(pos: Vector3) -> void:
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.6, 0.25)
	l.light_energy = 18.0
	l.omni_range = 22.0
	add_child(l)
	l.global_position = pos + Vector3(0, 1.0, 0)
	_flashes.append([l, -0.15])
	_burst(_fire, pos + Vector3(0, 0.3, 0), Vector3.UP, 24)
	_burst(_smoke, pos + Vector3(0, 0.6, 0), Vector3.UP, 18)
	_burst(_sparks, pos + Vector3(0, 0.2, 0), Vector3.UP, 30)
	_burst(_puff, pos, Vector3.UP, 20)
	_hole(pos + Vector3(0, 0.05, 0), Vector3.UP, 3.2, _scorch_tex)


func _process(delta: float) -> void:
	for t: Array in _tracers:
		var mi: MeshInstance3D = t[0]
		if not mi.visible:
			continue
		t[3] += delta
		var k: float = t[3] / t[4]
		if k >= 1.0:
			mi.visible = false
			continue
		var from: Vector3 = t[1]
		var to: Vector3 = t[2]
		var len := minf(from.distance_to(to), 6.0)
		var head := from.lerp(to, minf(k * 1.15, 1.0))
		var dir := (to - from).normalized()
		mi.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT).scaled(Vector3(1, 1, len)), head - dir * len * 0.5)
	for i in range(_flashes.size() - 1, -1, -1):
		var f: Array = _flashes[i]
		f[1] += delta
		var n: Node3D = f[0]
		if n is OmniLight3D and f[1] > 0.0:
			(n as OmniLight3D).light_energy = maxf(0.0, 18.0 * (1.0 - f[1] / 0.35))
		if f[1] > (0.05 if not (n is OmniLight3D) else 0.35):
			n.queue_free()
			_flashes.remove_at(i)
