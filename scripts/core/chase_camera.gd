extends Camera3D
## Racing chase camera: low and tight, springs behind the car's *velocity* (so a drift
## shows the car sideways), leans into turns, pulls back and widens FOV with speed,
## kicks on nitro and shakes at very high speed / on hits. C cycles the MODES (name shown on the HUD).

var target: RigidBody3D
var mode := 0                        ## index in MODES
var shake := 0.0

var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _yaw_dir := Vector3.FORWARD
var _fov := 68.0
var _t := 0.0
var _noise := FastNoiseLite.new()

## ahead: how far past the car the camera looks (m, + speed). bonnet: rigid on the car.
const MODES := [
	{"name": "ALTA", "dist": 6.8, "height": 3.1, "look_h": 1.5, "ahead": 9.0, "fov": 68.0},
	{"name": "BASSA", "dist": 5.6, "height": 1.75, "look_h": 1.0, "ahead": 4.0, "fov": 66.0},
	{"name": "LONTANA", "dist": 10.0, "height": 4.4, "look_h": 1.6, "ahead": 12.0, "fov": 62.0},
	{"name": "COFANO", "dist": -0.4, "height": 1.05, "look_h": 1.0, "ahead": 6.0, "fov": 74.0, "bonnet": true},
]


func _ready() -> void:
	_noise.frequency = 2.5
	near = 0.08
	far = 2500.0
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func snap() -> void:
	if target == null:
		return
	_yaw_dir = -target.global_basis.z
	mode = clampi(mode, 0, MODES.size() - 1)
	var m: Dictionary = MODES[mode]
	_pos = target.global_position - _yaw_dir * m["dist"] + Vector3.UP * m["height"]
	_look = target.global_position + _yaw_dir * 6.0
	global_position = _pos
	look_at(_look, Vector3.UP)


func cycle() -> void:
	mode = (mode + 1) % MODES.size()
	snap()


func mode_name() -> String:
	return str(MODES[mode]["name"])


func _process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	_t += delta
	var m: Dictionary = MODES[mode]
	var xf := target.get_global_transform_interpolated()
	var fwd := -xf.basis.z
	var flat_fwd := Vector3(fwd.x, 0, fwd.z).normalized()
	var v := target.linear_velocity
	var spd := v.length()
	var kmh := spd * 3.6
	var nos: bool = target.get("nos_active")
	if m.get("bonnet", false):
		# Bonnet cam: rigid with a little lag in pitch for weight.
		global_transform = xf * Transform3D(Basis(), Vector3(0, m["height"], m["dist"]))
		var tgt_fov: float = m["fov"] + clampf(kmh / 300.0, 0.0, 1.0) * 18.0 + (8.0 if nos else 0.0)
		_fov = lerpf(_fov, tgt_fov, 1.0 - exp(-delta * 4.0))
		fov = _fov
		_apply_shake(delta, kmh)
		return
	# Direction the camera trails: blend heading and velocity (drift shows the side).
	var vel_dir := Vector3(v.x, 0, v.z)
	var dir := flat_fwd
	if vel_dir.length() > 4.0:
		dir = flat_fwd.slerp(vel_dir.normalized(), 0.55).normalized()
	_yaw_dir = _yaw_dir.slerp(dir, 1.0 - exp(-delta * 7.5)).normalized()
	var speed_k := clampf(kmh / 260.0, 0.0, 1.2)
	var dist: float = m["dist"] + speed_k * 1.5 - (0.6 if nos else 0.0)
	var height: float = m["height"] - speed_k * 0.25
	var desired: Vector3 = xf.origin - _yaw_dir * dist + Vector3.UP * height
	# Position spring: tight horizontally, softer vertically (bumps don't jolt).
	var k_h := 1.0 - exp(-delta * 16.0)
	var k_v := 1.0 - exp(-delta * 7.0)
	_pos.x = lerpf(_pos.x, desired.x, k_h)
	_pos.z = lerpf(_pos.z, desired.z, k_h)
	_pos.y = lerpf(_pos.y, desired.y, k_v)
	# Keep a minimum distance to the car (no clipping on hard braking).
	var to_car := xf.origin - _pos
	to_car.y = 0
	if to_car.length() < dist * 0.75:
		var push := -to_car.normalized() * (dist * 0.75 - to_car.length())
		_pos += push
	# Avoid walls: pull in if a ray from the car hits something.
	var space := get_world_3d().direct_space_state
	var from := xf.origin + Vector3.UP * 1.2
	var q := PhysicsRayQueryParameters3D.create(from, _pos)
	q.exclude = [target.get_rid()]
	var h := space.intersect_ray(q)
	var cam_pos := _pos
	if not h.is_empty():
		cam_pos = (h["position"] as Vector3) + (from - _pos).normalized() * 0.3
	global_position = cam_pos
	# Look target ahead of the car, leaning with yaw rate.
	var yaw_rate: float = target.angular_velocity.y
	var side := _yaw_dir.cross(Vector3.UP).normalized()
	var look_t: Vector3 = xf.origin + Vector3.UP * m["look_h"] + _yaw_dir * (float(m["ahead"]) + speed_k * 4.0) - side * yaw_rate * 0.6
	_look = _look.lerp(look_t, 1.0 - exp(-delta * 12.0))
	look_at(_look, Vector3.UP)
	rotate_object_local(Vector3.FORWARD, clampf(-yaw_rate * 0.035, -0.06, 0.06))
	var tgt_fov2: float = m["fov"] + speed_k * 20.0 + (10.0 if nos else 0.0)
	_fov = lerpf(_fov, tgt_fov2, 1.0 - exp(-delta * (6.0 if nos else 3.0)))
	fov = _fov
	_apply_shake(delta, kmh)


func _apply_shake(delta: float, kmh: float) -> void:
	shake = move_toward(shake, 0.0, delta * 2.5)
	var s := clampf((kmh - 150.0) / 200.0, 0.0, 1.0) * 0.006 + shake * 0.05
	if target.get("nos_active"):
		s += 0.004
	if s > 0.0:
		rotate_object_local(Vector3.RIGHT, _noise.get_noise_2d(_t * 40.0, 0.0) * s)
		rotate_object_local(Vector3.UP, _noise.get_noise_2d(0.0, _t * 40.0) * s)
