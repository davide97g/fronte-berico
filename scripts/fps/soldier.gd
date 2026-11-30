extends CharacterBody3D
## An AI soldier: Quaternius body (person.gd) in team kit with a procedural rifle in the right
## hand. Brain at 8 Hz: sees enemies (view cone + line of sight), reacts after a human-ish
## delay, fights (strafe / crouch, bursts with distance-dependent spread, aim that converges),
## otherwise moves along the street graph toward the fight (last known enemy, a random hot
## spot, or the enemy side). Hears gunfire within 60 m.

const Person := preload("res://scripts/world/person.gd")
const Weapons := preload("res://scripts/fps/weapons.gd")
const RifleRig := preload("res://scripts/fps/rifle_rig.gd")

const RUN := 4.6
const WALK := 2.4
const GRAVITY := 18.0
const HEIGHT := 1.8
const VIEW := 95.0              ## m
const FOV_COS := 0.34           ## ~140° view cone

var game: Node                  ## match.gd
var team := 0
var display_name := "Soldato"
var weapon := "ariete"
var skill := 0.5                ## 0..1: reaction, accuracy, aim speed
var health := 100.0
var alive := true
var kills := 0
var deaths := 0
var score := 0
var streak := 0
## Network: a puppet follows snapshots (bots and humans on clients, humans on the server).
var net_id := ""
var puppet := false
var human := false
var peer := 0                    ## server: the owning peer of a human puppet
var net_pos := Vector3.ZERO
var net_yaw := 0.0
var net_aim := Vector3.FORWARD
var net_flags := 0
var _net_seen := false

var body: Node3D
var gun: Node3D
var rig: SkeletonModifier3D
var _path := PackedVector3Array()
var _pi := 0
var _goal := Vector3.ZERO
var _target: Node3D
var _seen_t := 0.0              ## time the current target has been in view
var _lost_t := 99.0
var _last_known := Vector3.INF
var _think := 0.0
var _ammo := 30
var _reload_t := 0.0
var _shot_t := 0.0
var _burst := 0
var _burst_pause := 0.0
var _aim_err := Vector3.ZERO
var _strafe := 0.0
var _strafe_t := 0.0
var _crouch := false
var _stuck_t := 0.0
var _last_pos := Vector3.ZERO
var _rng := RandomNumberGenerator.new()
var _step_t := 0.0
var _down_t := 0.0
var _yaw := 0.0
var _regen_t := 0.0


func _ready() -> void:
	_rng.randomize()
	if net_id != "":
		_rng.seed = hash(net_id)     # same face and kit on every machine
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 0.6
	floor_max_angle = deg_to_rad(50)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = HEIGHT
	cs.shape = cap
	cs.position.y = HEIGHT * 0.5
	add_child(cs)
	body = Person.new()
	body.look = _kit()
	add_child(body)
	_ammo = int(Weapons.DEFS[weapon].mag)
	_attach_gun.call_deferred()


func _kit() -> Dictionary:
	# Team uniforms: Leoni = olive/khaki, Corvi = charcoal/urban grey.
	var tops: Array = ["#4a5236", "#55603e", "#5e5a3e"] if team == 0 else ["#2a2c31", "#3a3d44", "#22252a"]
	var pants: Array = ["#5a5440", "#4d4a36"] if team == 0 else ["#1e2024", "#33363c"]
	var l: Dictionary = Person.random_look(_rng)
	l.sex = "male" if _rng.randf() < 0.8 else "female"
	l.hairstyle = Person.HAIRSTYLES[l.sex][_rng.randi() % Person.HAIRSTYLES[l.sex].size()]
	l.top = tops[_rng.randi() % tops.size()]
	l.top2 = "#3b4129" if team == 0 else "#15161a"     # helmet/cap colour
	l.pants = pants[_rng.randi() % pants.size()]
	l.shoes = "#2b2419" if team == 0 else "#111112"
	l.hat = "cap"
	l.hoodie = true
	return l


func _attach_gun() -> void:
	var skel := body.find_child("Skeleton3D", true, false) as Skeleton3D
	if skel == null:
		return
	gun = Weapons.build(weapon, true)
	add_child(gun)
	rig = RifleRig.new()
	rig.gun = gun
	rig.kind = str(Weapons.DEFS[weapon].kind)
	skel.add_child(rig)


## Rig inputs: aim at the target (or ahead), low ready while running, reload bump.
func _process(delta: float) -> void:
	if rig == null:
		return
	rig.active = alive
	gun.visible = alive or _down_t < 0.4
	if not alive:
		return
	var dir := -global_basis.z
	if puppet:
		dir = net_aim
	elif _target and is_instance_valid(_target):
		dir = (_target.chest() - eye()).normalized()
	rig.aim = dir
	var running := (net_flags & 2) != 0 if puppet else (_target == null and Vector2(velocity.x, velocity.z).length() > 3.0)
	if puppet:
		_reload_t = 1.0 if (net_flags & 8) != 0 else 0.0
	rig.low_ready = move_toward(rig.low_ready, 1.0 if running else 0.0, delta * 4.0)
	var rl: float = float(Weapons.DEFS[weapon].reload) + 0.3
	rig.reload_k = sin(PI * clampf(1.0 - _reload_t / rl, 0.0, 1.0)) if _reload_t > 0.0 else 0.0


func eye() -> Vector3:
	return global_position + Vector3(0, 1.0 if _crouch else 1.6, 0)


func chest() -> Vector3:
	return global_position + Vector3(0, 0.75 if _crouch else 1.2, 0)


func head_height() -> float:
	return 1.15 if _crouch else 1.55


func spawn(pos: Vector3, facing: Vector3) -> void:
	global_position = pos
	_yaw = atan2(-facing.x, -facing.z)
	rotation.y = _yaw
	velocity = Vector3.ZERO
	health = 100.0
	alive = true
	visible = true
	collision_layer = 2
	_target = null
	_last_known = Vector3.INF
	_path = PackedVector3Array()
	_ammo = int(Weapons.DEFS[weapon].mag)
	_crouch = false
	_down_t = 0.0
	if body:
		body.set_state("walk")


## Damage from a shooter (player or soldier). Returns true when this hit killed.
func take_damage(amount: float, from: Node, head: bool, weapon_id: String) -> bool:
	if not alive:
		return false
	health -= amount
	_regen_t = 4.0 if human else 5.0
	if puppet and human and game.mode == "server":
		game.net.you_hit.rpc_id(peer, maxf(health, 0.0), (from as Node3D).global_position if from is Node3D else global_position)
	if from and is_instance_valid(from) and from is Node3D:
		# turn toward whoever is shooting
		_last_known = (from as Node3D).global_position
		if _target == null:
			_target = from
			_seen_t = 0.15
	if health <= 0.0:
		_die(from, head, weapon_id)
		return true
	return false


func _die(from: Node, head: bool, weapon_id: String) -> void:
	alive = false
	deaths += 1
	collision_layer = 0
	velocity = Vector3.ZERO
	body.set_state("down")
	_down_t = 0.0
	game.on_kill(from, self, head, weapon_id)


## Puppet: glide to the last snapshot (teleport when far: respawns).
func _follow_net(delta: float) -> void:
	if not _net_seen:
		return
	var d := global_position.distance_to(net_pos)
	var prev := global_position
	if d > 6.0 or game.mode == "server":
		global_position = net_pos
	else:
		global_position = global_position.lerp(net_pos, 1.0 - exp(-delta * 14.0))
	rotation.y = lerp_angle(rotation.y, net_yaw, 1.0 - exp(-delta * 16.0))
	_crouch = (net_flags & 1) != 0
	var h := Vector2(global_position.x - prev.x, global_position.z - prev.z).length() / maxf(delta, 0.001)
	body.speed = lerpf(body.speed, h, 0.2)
	body.set_state("crouch" if _crouch else "walk")


func set_net(pos: Vector3, yaw: float, aim: Vector3, flags: int) -> void:
	net_pos = pos
	net_yaw = yaw
	net_aim = aim
	net_flags = flags
	if not _net_seen:
		global_position = pos
		_net_seen = true


## Client puppets: the server says this one died / came back.
func net_set_alive(on: bool) -> void:
	if on == alive:
		return
	alive = on
	if on:
		health = 100.0
		visible = true
		collision_layer = 2
		_down_t = 0.0
		body.set_state("walk")
	else:
		collision_layer = 0
		body.set_state("down")
		_down_t = 0.0


func hear(pos: Vector3) -> void:
	if not alive or _target != null:
		return
	if pos.distance_to(global_position) < 60.0:
		_last_known = pos
		_path = PackedVector3Array()


func _physics_process(delta: float) -> void:
	if not alive:
		_down_t += delta
		if _down_t > 6.0:
			visible = false
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
			move_and_slide()
		return
	if game == null or not game.running:
		return
	if _regen_t > 0.0:
		_regen_t -= delta
	else:
		health = minf(100.0, health + (25.0 if human else 20.0) * delta)
	if puppet:
		_follow_net(delta)
		return
	_think -= delta
	if _think <= 0.0:
		_think = 0.12 + _rng.randf() * 0.05
		_brain()
	_combat(delta)
	_move(delta)


# --------------------------------------------------------------------------------------
# Perception and decisions
# --------------------------------------------------------------------------------------

func _brain() -> void:
	var best: Node3D = null
	var best_d := VIEW
	var fwd := -global_basis.z
	for e: Node3D in game.fighters():
		if e == self or not e.alive or e.team == team:
			continue
		var to: Vector3 = e.global_position - global_position
		var d := to.length()
		if d > best_d:
			continue
		var facing := fwd.dot(to.normalized())
		if facing < FOV_COS and d > 6.0 and e != _target:
			continue
		if not game.los(eye(), e.chest(), [self, e]):
			continue
		best = e
		best_d = d
	if best != _target:
		if best != null:
			_seen_t = -lerpf(0.55, 0.18, skill) - _rng.randf() * 0.2   # reaction time
			_aim_err = Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.5, 1), _rng.randf_range(-1, 1)) * lerpf(1.0, 0.35, skill)
		_target = best
	if _target:
		_lost_t = 0.0
		_last_known = _target.global_position
	else:
		_lost_t += 0.14
	if _target == null and (_path.is_empty() or _pi >= _path.size()):
		_plan()


func _plan() -> void:
	var dest: Vector3
	if _last_known != Vector3.INF and _lost_t < 12.0:
		dest = _last_known
		_last_known = Vector3.INF
	else:
		dest = game.hotspot(team, _rng)
	_path = game.nav.path(global_position, dest)
	_pi = 0
	_goal = dest


func _combat(delta: float) -> void:
	var def: Dictionary = Weapons.DEFS[weapon]
	if _reload_t > 0.0:
		_reload_t -= delta
		if _reload_t <= 0.0:
			_ammo = int(def.mag)
		return
	if _target == null or not is_instance_valid(_target) or not _target.alive:
		_target = null if (_target != null and (not is_instance_valid(_target) or not _target.alive)) else _target
		if _ammo < int(def.mag) * 0.4:
			_reload()
		return
	_seen_t += delta
	# aim error shrinks while tracking
	_aim_err = _aim_err.move_toward(Vector3.ZERO, delta * lerpf(0.8, 2.2, skill))
	var to := _target.global_position - global_position
	_yaw = lerp_angle(_yaw, atan2(-to.x, -to.z), minf(1.0, delta * 9.0))
	rotation.y = _yaw
	if _seen_t < 0.0:
		return
	_shot_t -= delta
	if _burst_pause > 0.0:
		_burst_pause -= delta
		return
	if _shot_t > 0.0:
		return
	if _ammo <= 0:
		_reload()
		return
	var dist := to.length()
	_shot_t = 60.0 / float(def.rpm) * (1.0 if def.kind != "sniper" else 1.6)
	if def.kind == "pistol":
		_shot_t *= 1.8
	_ammo -= 1
	_burst += 1
	var max_burst := 3 + int(skill * 4) if dist > 25.0 else 8
	if _burst >= max_burst:
		_burst = 0
		_burst_pause = _rng.randf_range(0.25, 0.6)
	# spread grows with distance, shrinks with skill; moving/strafing adds
	var spread_deg: float = lerpf(1.5, 0.4, skill) + (0.5 if velocity.length() > 1.0 else 0.0) + (0.6 if dist > 50.0 else 0.0)
	var aim_pt: Vector3 = _target.chest() + _aim_err
	if _rng.randf() < 0.08 + skill * 0.1:
		aim_pt = _target.global_position + Vector3(0, _target.head_height() + 0.08, 0)
	var dir := (aim_pt - eye()).normalized()
	dir = _jitter(dir, deg_to_rad(spread_deg))
	game.fire(self, eye(), dir, weapon, gun.get_node_or_null("Muzzle") if gun else null)


func _jitter(dir: Vector3, ang: float) -> Vector3:
	var b := Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT)
	var r := ang * sqrt(_rng.randf())
	var t := _rng.randf() * TAU
	return (b * Vector3(sin(r) * cos(t), sin(r) * sin(t), -cos(r))).normalized()


func _reload() -> void:
	if _reload_t > 0.0:
		return
	_reload_t = float(Weapons.DEFS[weapon].reload) + 0.3
	Sfx.play_at("mag_out", global_position + Vector3(0, 1.2, 0), -10.0)


# --------------------------------------------------------------------------------------
# Movement
# --------------------------------------------------------------------------------------

func _move(delta: float) -> void:
	var want := Vector3.ZERO
	var spd := RUN
	if _target and _seen_t > -0.4:
		# fighting: strafe, sometimes crouch, close in when far
		_strafe_t -= delta
		if _strafe_t <= 0.0:
			_strafe_t = _rng.randf_range(0.6, 1.6)
			_strafe = [-1.0, 0.0, 1.0][_rng.randi() % 3]
			_crouch = _rng.randf() < 0.3 * skill
		var to := _target.global_position - global_position
		to.y = 0
		var side := to.normalized().cross(Vector3.UP)
		want = side * _strafe
		if to.length() > 45.0 and Weapons.DEFS[weapon].kind != "sniper":
			want += to.normalized() * 0.8
		spd = WALK * (0.55 if _crouch else 1.0)
		_path = PackedVector3Array()
	else:
		_crouch = false
		if _pi < _path.size():
			var p := _path[_pi]
			var d := Vector2(p.x - global_position.x, p.z - global_position.z)
			if d.length() < 1.6:
				_pi += 1
			else:
				want = Vector3(d.x, 0, d.y).normalized()
		if want != Vector3.ZERO:
			_yaw = lerp_angle(_yaw, atan2(-want.x, -want.z), minf(1.0, delta * 6.0))
			rotation.y = _yaw
		spd = RUN if _lost_t > 4.0 or _last_known == Vector3.INF else WALK * 1.3
	var hv := want.normalized() * spd if want.length() > 0.05 else Vector3.ZERO
	velocity.x = move_toward(velocity.x, hv.x, delta * 22.0)
	velocity.z = move_toward(velocity.z, hv.z, delta * 22.0)
	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()
	# arena edge
	var a: Rect2 = game.arena
	global_position.x = clampf(global_position.x, a.position.x, a.end.x)
	global_position.z = clampf(global_position.z, a.position.y, a.end.y)
	var h := Vector2(velocity.x, velocity.z).length()
	body.speed = h
	body.set_state("crouch" if _crouch else "walk")
	# stuck detection while travelling
	_stuck_t += delta
	if _stuck_t > 1.5:
		if _target == null and want != Vector3.ZERO and global_position.distance_to(_last_pos) < 0.8:
			_path = PackedVector3Array()
			_pi = 0
			_goal = game.hotspot(team, _rng)
			_path = game.nav.path(global_position, _goal)
		_last_pos = global_position
		_stuck_t = 0.0
	if h > 1.0:
		_step_t -= delta * h
		if _step_t <= 0.0:
			_step_t = 1.6
			Sfx.play_at("step", global_position, -14.0)
