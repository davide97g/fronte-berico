extends CharacterBody3D
## The player: first-person body (walk / sprint / crouch / slide / jump), two weapons + frag
## grenades, aim down sights, recoil, viewmodel sway and bob. The viewmodel is drawn by a
## second camera on render layer 11 into a transparent SubViewport overlaid on the screen,
## so the gun never clips into the palazzi.

const Weapons := preload("res://scripts/fps/weapons.gd")
const Person := preload("res://scripts/world/person.gd")
const RifleRig := preload("res://scripts/fps/rifle_rig.gd")
const EYE := 1.6                 ## first-person body: eye height above its feet
const BODY_BACK := 0.1           ## …and how far behind the camera it stands

const WALK := 4.6
const SPRINT := 7.0
const CROUCH := 2.4
const JUMP := 5.0
const GRAVITY := 16.0
const STAND_H := 1.8
const CROUCH_H := 1.15
const FOV := 78.0
const VM_LAYER := 1 << 10

var game: Node
var team := 0
var display_name := "Tu"
var net_id := "me"
var health := 100.0
var alive := true
var kills := 0
var deaths := 0
var score := 0
var streak := 0
var sens := 0.0022

var cam: Camera3D
var vm_cam: Camera3D
var vm_viewport: SubViewport
var loadout: Array[String] = ["ariete", "vipera"]
var cur := 0
var ammo := {}                   ## weapon id -> [mag, reserve]
var grenades := 2
var ads := 0.0                   ## 0..1
var sprinting := false
var crouching := false
var reloading := 0.0
var switching := 0.0
var hurt_t := 0.0                ## for the HUD vignette
var hit_dirs: Array = []         ## [world dir, t] for the HUD damage arrows
var spread := 0.0                ## current extra spread (deg), for the crosshair
var input_enabled := true

var _pitch := 0.0
var _yaw := 0.0
var _recoil := Vector2.ZERO      ## pending kick (pitch, yaw) in rad
var _recoil_back := 0.0
var _shot_t := 0.0
var _trigger_held := false
var _bolt_t := 0.0
var _regen_t := 0.0
var _bob := 0.0
var _sway := Vector2.ZERO
var _vm_root: Node3D
var _vm_gun: Node3D
var _vm_body: Node3D
var _vm_rig: SkeletonModifier3D
var _vm_kick := 0.0
var _height := STAND_H
var _shape: CapsuleShape3D
var _step_t := 0.0
var _slide_t := 0.0
var _slide_dir := Vector3.ZERO
var _mouse := Vector2.ZERO
var _was_floor := true
var _auto_fire := false
var _look_hold := 0.0            ## keyboard look: time the arrows have been held (ramp)
var _pad_used := false            ## last look came from keys / pad: aim assist on
var _auto_dir := Vector3.ZERO
var _auto_t := 0.0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 0.5
	floor_max_angle = deg_to_rad(50)
	var cs := CollisionShape3D.new()
	_shape = CapsuleShape3D.new()
	_shape.radius = 0.36
	_shape.height = STAND_H
	cs.shape = _shape
	cs.position.y = STAND_H * 0.5
	cs.name = "Shape"
	add_child(cs)
	cam = Camera3D.new()
	cam.fov = FOV
	cam.near = 0.05
	cam.far = 1600.0
	cam.cull_mask = 0xFFFFF & ~VM_LAYER
	cam.position.y = STAND_H - 0.12
	add_child(cam)
	for id in Weapons.DEFS:
		ammo[id] = [int(Weapons.DEFS[id].mag), int(Weapons.DEFS[id].reserve)]


func setup_viewmodel(overlay_parent: Node, env: Environment) -> void:
	vm_viewport = SubViewport.new()
	vm_viewport.transparent_bg = true
	vm_viewport.msaa_3d = Viewport.MSAA_4X
	vm_viewport.size = get_viewport().get_visible_rect().size
	vm_viewport.world_3d = get_viewport().world_3d
	var cont := SubViewportContainer.new()
	cont.stretch = true
	cont.set_anchors_preset(Control.PRESET_FULL_RECT)
	cont.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cont.add_child(vm_viewport)
	overlay_parent.add_child(cont)
	vm_cam = Camera3D.new()
	vm_cam.cull_mask = VM_LAYER
	vm_cam.fov = 56.0
	vm_cam.near = 0.01
	vm_cam.far = 10.0
	var e := env.duplicate() as Environment
	e.background_mode = Environment.BG_CLEAR_COLOR
	e.ssao_enabled = false
	e.ssr_enabled = false
	e.ssil_enabled = false
	e.sdfgi_enabled = false
	e.volumetric_fog_enabled = false
	e.fog_enabled = false
	e.glow_enabled = false
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.6, 0.56)
	e.ambient_light_energy = 1.1
	vm_cam.environment = e
	vm_viewport.add_child(vm_cam)
	_vm_root = Node3D.new()
	_vm_root.name = "Viewmodel"
	vm_cam.add_child(_vm_root)
	_vm_body = Person.new()
	_vm_body.look = {"sex": "male", "skin": "#d9b08f", "top": "#4a5236", "top2": "#3b4129", "pants": "#5a5440",
		"shoes": "#2b2419", "hair": "#2a1a10", "hairstyle": "none", "hat": "none", "hoodie": true, "height": 1.0}
	_vm_body.position = Vector3(0, -EYE, BODY_BACK)
	_vm_root.add_child(_vm_body)
	await get_tree().process_frame
	for vi: VisualInstance3D in _vm_body.find_children("*", "VisualInstance3D", true, false):
		vi.layers = VM_LAYER
		if vi is GeometryInstance3D:
			(vi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			(vi as GeometryInstance3D).visibility_range_end = 0.0
	var skel := _vm_body.find_child("Skeleton3D", true, false) as Skeleton3D
	_vm_rig = RifleRig.new()
	_vm_rig.hide_head = true
	_vm_rig.twist = deg_to_rad(18.0)
	skel.add_child(_vm_rig)
	_equip(cur, true)


func set_loadout(primary: String) -> void:
	loadout = [primary, "vipera"]


func eye() -> Vector3:
	return cam.global_position


func chest() -> Vector3:
	return global_position + Vector3(0, _height * 0.66, 0)


func head_height() -> float:
	return _height - 0.2


func weapon_id() -> String:
	return loadout[cur]


func def() -> Dictionary:
	return Weapons.DEFS[weapon_id()]


func spawn(pos: Vector3, facing: Vector3) -> void:
	global_position = pos
	_yaw = atan2(-facing.x, -facing.z)
	_pitch = 0.0
	rotation.y = _yaw
	cam.rotation.x = 0.0
	velocity = Vector3.ZERO
	health = 100.0
	alive = true
	streak = 0
	grenades = 2
	reloading = 0.0
	collision_layer = 2
	for id in Weapons.DEFS:
		ammo[id] = [int(Weapons.DEFS[id].mag), int(Weapons.DEFS[id].reserve)]
	cur = 0
	if _vm_root:
		_equip(0, true)
		_vm_root.visible = true
	cam.fov = FOV


func take_damage(amount: float, from: Node, head: bool, weapon_id_: String) -> bool:
	if not alive or game._args.has("god"):
		return false
	health -= amount
	hurt_t = 1.0
	_regen_t = 4.0
	Sfx.play("hurt", -4.0)
	if from and is_instance_valid(from) and from is Node3D:
		hit_dirs.append([((from as Node3D).global_position - global_position), 1.6])
	if health <= 0.0:
		alive = false
		collision_layer = 0
		_vm_root.visible = false
		game.on_kill(from, self, head, weapon_id_)
		return true
	return false


## Multiplayer: the server applied damage to us (health after the hit, shooter position).
func net_damage(new_health: float, from_pos: Vector3) -> void:
	if not alive:
		return
	health = new_health
	hurt_t = 1.0
	_regen_t = 4.0
	Sfx.play("hurt", -4.0)
	hit_dirs.append([from_pos - global_position, 1.6])


## Multiplayer: the server says we are dead (respawn comes as net.respawn).
func net_die() -> void:
	alive = false
	health = 0.0
	collision_layer = 0
	if _vm_root:
		_vm_root.visible = false


func _unhandled_input(e: InputEvent) -> void:
	if not alive or not input_enabled:
		return
	if e is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mouse += (e as InputEventMouseMotion).relative
	elif e is InputEventMouseButton and e.pressed:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_switch(1 - cur)
	elif e is InputEventJoypadButton and e.pressed:
		match (e as InputEventJoypadButton).button_index:
			JOY_BUTTON_B:
				_crouch_or_slide()
			JOY_BUTTON_X:
				_reload()
			JOY_BUTTON_Y:
				_switch(1 - cur)
			JOY_BUTTON_RIGHT_SHOULDER:
				_throw()
	elif e is InputEventKey and e.pressed and not e.echo:
		match (e as InputEventKey).physical_keycode:
			KEY_1:
				_switch(0)
			KEY_2:
				_switch(1)
			KEY_R:
				_reload()
			KEY_G:
				_throw()
			KEY_Q:
				_switch(1 - cur)
			KEY_C, KEY_CTRL:
				_crouch_or_slide()


func _crouch_or_slide() -> void:
	if sprinting and is_on_floor() and _slide_t <= 0.0:
		_slide_t = 0.75
		_slide_dir = Vector3(velocity.x, 0, velocity.z).normalized()
		crouching = true
	else:
		crouching = not crouching


## Without a mouse: arrow keys (ramped) and the right stick; returns radians to add (yaw, pitch).
func _stick_look(delta: float, s_mul: float) -> Vector2:
	var k := Vector2(float(Input.is_physical_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_LEFT)),
		float(Input.is_physical_key_pressed(KEY_DOWN)) - float(Input.is_physical_key_pressed(KEY_UP)))
	var j := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if j.length() < 0.15:
		j = Vector2.ZERO
	else:
		j = j.normalized() * pow((j.length() - 0.15) / 0.85, 1.6)   # dead zone + response curve
	var v := k + j
	if v == Vector2.ZERO:
		_look_hold = 0.0
		return Vector2.ZERO
	_pad_used = true
	_look_hold += delta
	var ramp := lerpf(0.35, 1.0, clampf(_look_hold / 0.35, 0.0, 1.0)) if k != Vector2.ZERO else 1.0
	var speed := Vector2(2.6, 1.8) * s_mul * ramp
	return Vector2(-v.x * speed.x, -v.y * speed.y) * delta


## Light aim assist for keys / pad: slows the turn and drifts onto an enemy near the crosshair.
func _aim_assist(delta: float) -> void:
	if not _pad_used or not alive:
		return
	var fwd := -cam.global_basis.z
	var best: Node3D = null
	var best_a := deg_to_rad(6.0 if ads > 0.5 else 4.0)
	for f in game.fighters():
		if f == self or not f.alive or f.team == team:
			continue
		var to: Vector3 = f.chest() - eye()
		if to.length() > 70.0:
			continue
		var a := fwd.angle_to(to.normalized())
		if a < best_a and game.los(eye(), f.chest(), []):
			best_a = a
			best = f
	if best == null:
		return
	var to2: Vector3 = best.chest() - eye()
	var want_yaw := atan2(-to2.x, -to2.z)
	var want_pitch := atan2(to2.y, Vector2(to2.x, to2.z).length())
	var k := minf(1.0, delta * (3.5 if ads > 0.5 else 1.8))
	_yaw = lerp_angle(_yaw, want_yaw, k)
	_pitch = lerpf(_pitch, want_pitch, k)


func _physics_process(delta: float) -> void:
	hurt_t = maxf(0.0, hurt_t - delta * 1.4)
	for h: Array in hit_dirs:
		h[1] -= delta
	hit_dirs = hit_dirs.filter(func(h: Array) -> bool: return h[1] > 0.0)
	if not alive:
		cam.position.y = lerpf(cam.position.y, 0.4, delta * 4.0)
		velocity.y -= GRAVITY * delta
		velocity.x = move_toward(velocity.x, 0, delta * 10)
		velocity.z = move_toward(velocity.z, 0, delta * 10)
		move_and_slide()
		return
	if _regen_t > 0.0:
		_regen_t -= delta
	else:
		health = minf(100.0, health + 25.0 * delta)
	var d := def()
	var on: bool = input_enabled and game.running
	if game._args.has("autopilot"):
		_autopilot(delta)
	# look
	var s := sens * lerpf(1.0, float(d.ads_fov) / FOV, ads)
	if _mouse != Vector2.ZERO:
		_pad_used = false
	_yaw -= _mouse.x * s
	_pitch = clampf(_pitch - _mouse.y * s, -1.45, 1.45)
	_mouse = Vector2.ZERO
	if on:
		var sl := _stick_look(delta, lerpf(1.0, 0.5, ads))
		_yaw += sl.x
		_pitch = clampf(_pitch + sl.y, -1.45, 1.45)
		_aim_assist(delta)
	# recoil: kick applied over a few frames, partial recovery
	var kick := _recoil * minf(1.0, delta * 18.0)
	_recoil -= kick
	_pitch = clampf(_pitch + kick.x, -1.45, 1.45)
	_yaw += kick.y
	_recoil_back += kick.x
	if not _trigger_held or _shot_t < -0.12:
		var back := _recoil_back * minf(1.0, delta * 5.0)
		_pitch -= back * 0.7
		_recoil_back -= back
	rotation.y = _yaw
	cam.rotation.x = _pitch
	# move
	var iv := Vector2.ZERO
	if on:
		iv = Vector2(
			float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
			float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
		var ls := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
		if ls.length() > 0.2:
			iv += ls
		iv = iv.limit_length(1.0)
	if game._args.has("walk"):        # tests: walk forward while turning slowly
		iv = Vector2(0, -1)
		_yaw += delta * 0.35
	var wish := (global_basis * Vector3(iv.x, 0, iv.y))
	if _auto_dir != Vector3.ZERO and not _auto_fire:
		wish = _auto_dir
	wish.y = 0
	wish = wish.normalized() if wish.length() > 0.01 else Vector3.ZERO
	sprinting = on and (Input.is_physical_key_pressed(KEY_SHIFT) or Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_STICK)) and iv.y < -0.1 and ads < 0.3 and reloading <= 0.0 and not crouching
	if sprinting and crouching and _slide_t <= 0.0:
		crouching = false
	var spd := WALK
	if sprinting:
		spd = SPRINT
	elif crouching:
		spd = CROUCH
	spd *= float(d.move) * lerpf(1.0, 0.62, ads)
	var target := wish * spd
	if _slide_t > 0.0:
		_slide_t -= delta
		target = _slide_dir * lerpf(3.0, 9.0, _slide_t / 0.75)
	var accel := 40.0 if is_on_floor() else 6.0
	velocity.x = move_toward(velocity.x, target.x, accel * delta)
	velocity.z = move_toward(velocity.z, target.z, accel * delta)
	if is_on_floor():
		if on and (Input.is_physical_key_pressed(KEY_SPACE) or Input.is_joy_button_pressed(0, JOY_BUTTON_A)) and not crouching:
			velocity.y = JUMP
		else:
			velocity.y = -0.5
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()
	if is_on_floor() and not _was_floor:
		Sfx.play("step", -6.0, 0.8)
	_was_floor = is_on_floor()
	var a: Rect2 = game.arena
	global_position.x = clampf(global_position.x, a.position.x, a.end.x)
	global_position.z = clampf(global_position.z, a.position.y, a.end.y)
	# crouch height
	var want_h := CROUCH_H if crouching else STAND_H
	if not crouching and _height < STAND_H - 0.01 and _blocked_above():
		want_h = _height
	_height = move_toward(_height, want_h, delta * 5.0)
	_shape.height = _height
	(get_node("Shape") as CollisionShape3D).position.y = _height * 0.5
	var hs := Vector2(velocity.x, velocity.z).length()
	# head bob
	if is_on_floor() and hs > 0.5:
		_bob += delta * hs * 1.9
		_step_t -= delta * hs
		if _step_t <= 0.0:
			_step_t = 2.3 if not sprinting else 2.6
			Sfx.play("step", -12.0 if not crouching else -20.0, randf_range(0.9, 1.1))
	cam.position.y = _height - 0.12 + sin(_bob * 2.0) * 0.035 * (1.0 - ads * 0.85)
	cam.position.x = cos(_bob) * 0.025 * (1.0 - ads * 0.85)
	_weapon(delta, on)
	_viewmodel(delta, hs)


func _process(_delta: float) -> void:
	# The overlay camera sits exactly where the world camera is (same world), so the gun is
	# lit and shadowed by the real scene; only the FOV and the depth buffer differ.
	if vm_cam:
		vm_cam.global_transform = cam.get_global_transform_interpolated()


## Tests (--autopilot): look at the nearest visible enemy and hold the trigger.
func _autopilot(delta: float) -> void:
	_auto_t -= delta
	if _auto_t > 0.0:
		return
	_auto_t = 0.1
	_auto_fire = false
	if not alive:
		return
	var best: Node3D = null
	var bd := 80.0
	for f in game.fighters():
		if f == self or not f.alive or f.team == team:
			continue
		var dd: float = f.global_position.distance_to(global_position)
		if dd < bd and game.los(eye(), f.chest(), []):
			bd = dd
			best = f
	_auto_dir = Vector3.ZERO
	if best == null:
		# walk toward the nearest enemy (sliding along walls; a random sidestep now and then)
		var near: Node3D = null
		var nd := INF
		for f in game.fighters():
			if f != self and f.alive and f.team != team and f.global_position.distance_to(global_position) < nd:
				nd = f.global_position.distance_to(global_position)
				near = f
		if near:
			var d3 := near.global_position - global_position
			d3.y = 0
			_auto_dir = d3.normalized().rotated(Vector3.UP, randf_range(-0.6, 0.6))
			_yaw = atan2(-_auto_dir.x, -_auto_dir.z)
	if best:
		var to: Vector3 = best.chest() - eye()
		_yaw = atan2(-to.x, -to.z)
		_pitch = atan2(to.y, Vector2(to.x, to.z).length())
		_auto_fire = true


func _blocked_above() -> bool:
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0, _height, 0), global_position + Vector3(0, STAND_H + 0.1, 0), 1)
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()


# --------------------------------------------------------------------------------------
# Weapon
# --------------------------------------------------------------------------------------

func _weapon(delta: float, on: bool) -> void:
	var d := def()
	var want_ads := on and (Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) or Input.is_physical_key_pressed(KEY_E) \
		or Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT) > 0.4) and not sprinting and reloading <= 0.0 and switching <= 0.0
	ads = move_toward(ads, 1.0 if want_ads else 0.0, delta / float(d.ads_time))
	if game._args.has("force_ads"):
		ads = float(game._args.force_ads)
	cam.fov = lerpf(FOV, float(d.ads_fov), ads)
	if vm_cam:
		vm_cam.fov = lerpf(56.0, 42.0, ads)
	_shot_t -= delta
	_bolt_t -= delta
	if switching > 0.0:
		switching -= delta
		return
	if reloading > 0.0:
		reloading -= delta
		if reloading <= 0.0:
			var a: Array = ammo[weapon_id()]
			var need: int = int(d.mag) - int(a[0])
			var take := mini(need, int(a[1]))
			a[0] += take
			a[1] -= take
			Sfx.play("mag_in", -6.0)
		return
	var pressed := on and ((Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED)
		or Input.is_physical_key_pressed(KEY_F) or Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT) > 0.4 or _auto_fire)
	var hv := Vector2(velocity.x, velocity.z).length()
	var base_spread: float = lerpf(float(d.spread), float(d.ads_spread), ads)
	var move_pen := clampf(hv / SPRINT, 0.0, 1.0) * (2.0 if ads < 0.5 else 0.5) + (2.5 if not is_on_floor() else 0.0)
	spread = move_toward(spread, 0.0, delta * 6.0)
	if pressed and not sprinting and _shot_t <= 0.0 and _bolt_t <= 0.0 and (bool(d.auto) or not _trigger_held):
		var a: Array = ammo[weapon_id()]
		if int(a[0]) <= 0:
			if not _trigger_held:
				Sfx.play("dry", -4.0)
			if int(a[1]) > 0:
				_reload()
		else:
			a[0] -= 1
			_shot_t = 60.0 / float(d.rpm)
			var total := base_spread + move_pen + spread
			if d.kind == "sniper" and ads < 0.95:
				total = float(d.spread) + move_pen
			var dir := _jitter(-cam.global_basis.z, deg_to_rad(total))
			var muzzle: Node3D = _vm_gun.get_node_or_null("Muzzle") if _vm_gun else null
			game.fire(self, cam.global_position, dir, weapon_id(), muzzle)
			var r: float = float(d.recoil) * lerpf(1.0, 0.6, ads) * (0.7 if crouching else 1.0)
			_recoil += Vector2(deg_to_rad(r * randf_range(0.8, 1.2)), deg_to_rad(r * randf_range(-0.45, 0.45)))
			spread = minf(spread + r * 0.35, 4.0)
			_vm_kick = 1.0
			if d.has("bolt"):
				_bolt_t = 60.0 / float(d.rpm)
				get_tree().create_timer(0.35).timeout.connect(func() -> void: Sfx.play("bolt", -8.0))
			if int(a[0]) == 0 and int(a[1]) > 0:
				get_tree().create_timer(0.2).timeout.connect(_reload)
	_trigger_held = pressed


func _jitter(dir: Vector3, ang: float) -> Vector3:
	if ang <= 0.0:
		return dir
	var b := Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT)
	var r := ang * sqrt(randf())
	var t := randf() * TAU
	return (b * Vector3(sin(r) * cos(t), sin(r) * sin(t), -cos(r))).normalized()


func _reload() -> void:
	if reloading > 0.0 or switching > 0.0 or not alive:
		return
	var a: Array = ammo[weapon_id()]
	if int(a[0]) >= int(def().mag) or int(a[1]) <= 0:
		return
	reloading = float(def().reload)
	Sfx.play("mag_out", -6.0)


func _switch(i: int) -> void:
	if i == cur or i < 0 or i >= loadout.size():
		return
	cur = i
	reloading = 0.0
	switching = 0.45
	_equip(i, false)
	Sfx.play("bolt", -12.0, 1.4)


func _equip(i: int, instant: bool) -> void:
	if _vm_root == null or _vm_rig == null:
		return
	if _vm_gun:
		_vm_gun.queue_free()
	_vm_gun = Weapons.build(loadout[i])
	_vm_root.add_child(_vm_gun)
	for mi: VisualInstance3D in _vm_gun.find_children("*", "VisualInstance3D", true, false):
		mi.layers = VM_LAYER
	_vm_gun.get_node("Muzzle").set_meta("vis_layers", VM_LAYER)
	_vm_rig.gun = _vm_gun
	_vm_rig.kind = str(Weapons.DEFS[loadout[i]].kind)
	if not instant:
		_vm_root.position += Vector3(0, -0.3, 0)


func _throw() -> void:
	if grenades <= 0 or not alive:
		return
	grenades -= 1
	Sfx.play("pin", -6.0)
	var dir := -cam.global_basis.z
	game.throw_grenade(self, cam.global_position + dir * 0.6, dir * 17.0 + Vector3(0, 3.5, 0) + velocity * 0.5)


func _viewmodel(delta: float, hs: float) -> void:
	if _vm_gun == null or _vm_rig == null:
		return
	var d := def()
	_vm_body.speed = hs
	_vm_rig.aim = -vm_cam.global_basis.z
	_vm_rig.low_ready = move_toward(_vm_rig.low_ready, 1.0 if sprinting else 0.0, delta * 5.0)
	_vm_rig.reload_k = sin(PI * clampf(1.0 - reloading / float(d.reload), 0.0, 1.0)) if reloading > 0.0 else 0.0
	var mag := _vm_gun.get_node_or_null("Mag")
	if mag:
		mag.visible = _vm_rig.reload_k < 0.6
	# ADS: the sight's position in camera space without our offset -> shift the whole body
	# so the sight lands on the view axis, a few cm ahead of the eye.
	var sight: Node3D = _vm_gun.get_node("Sight")
	var s := vm_cam.global_transform.affine_inverse() * sight.global_position
	var natural := s - _vm_root.position
	var relief := -0.12 if d.kind != "sniper" else -0.06
	var aim_off := Vector3(-natural.x, -natural.y, relief - natural.z)
	var hip := Vector3(0.07, 0.02, -0.2) if d.kind != "pistol" else Vector3(0.0, 0.03, 0.0)
	var pos := hip.lerp(aim_off, ads)
	var bob_amt := (0.012 if not sprinting else 0.03) * (1.0 - ads * 0.9) * clampf(hs / WALK, 0.0, 1.6)
	pos += Vector3(cos(_bob) * bob_amt, absf(sin(_bob)) * bob_amt, 0)
	_vm_kick = move_toward(_vm_kick, 0.0, delta * 12.0)
	pos.z += _vm_kick * 0.04 * (1.0 if d.kind != "sniper" else 2.5)
	_vm_root.position = _vm_root.position.lerp(pos, minf(1.0, delta * 18.0)) if ads < 0.99 else pos
	_vm_root.rotation.x = lerpf(_vm_root.rotation.x, _vm_kick * deg_to_rad(2.5), minf(1.0, delta * 20.0))
	# scoped sniper: hide the model at full ADS (HUD draws the scope)
	_vm_root.visible = alive and not (d.has("scope") and ads > 0.9)
	if vm_viewport and vm_viewport.size != Vector2i(get_viewport().get_visible_rect().size):
		vm_viewport.size = get_viewport().get_visible_rect().size
