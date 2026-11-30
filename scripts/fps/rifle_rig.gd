extends SkeletonModifier3D
## Procedural "holding a gun" upper body for the Quaternius rig (UE-mannequin bone names),
## layered over any locomotion clip (idle / walk / jog / crouch drive the legs):
##   1. spine: pitch toward the aim + the rifle stance twist (left shoulder forward)
##   2. gun: butt in the right shoulder pocket, barrel along the aim (or low low_ready while
##      running), pistol held out at arm's length on the centre line
##   3. arms: analytic two-bone IK to the gun's GripR / GripL markers, elbow poles down/out
##   4. hands: fingers wrapped around grip and handguard
## Used by the soldiers (world) and by the player's first-person body (viewmodel layer).

var gun: Node3D                   ## weapons.gd model: Muzzle, Sight, GripR, GripL, Mag markers
var kind := "ar"                  ## weapons.gd kind
var aim := Vector3.FORWARD        ## world aim direction
var low_ready := 0.0                  ## 0 = shouldered, 1 = low low_ready (running)
var reload_k := 0.0               ## 0..1 bump: support hand goes to the magazine
var twist := deg_to_rad(28.0)     ## stance: chest turned right of the aim
var hide_head := false            ## first person: collapse head + neck
var place_gun := true
var shoulder_fwd := 0.07          ## butt pocket ahead of the shoulder joint (m)

var _b := {}


func _bone(n: String) -> int:
	if not _b.has(n):
		_b[n] = get_skeleton().find_bone(n)
	return _b[n]


func _process_modification_with_delta(_delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or gun == null or not is_instance_valid(gun):
		return
	var xf := sk.global_transform
	var inv := xf.affine_inverse()
	var aim_w := aim.normalized()
	# body frame in model space: the Quaternius model faces +Z
	var fwd_m := Vector3(0, 0, 1)
	var up_m := Vector3.UP
	var aim_m := (inv.basis * aim_w).normalized()
	var pitch := asin(clampf(aim_m.y, -0.95, 0.95)) * (1.0 - low_ready * 0.7)
	var yaw := atan2(aim_m.x, aim_m.z)
	# 1. spine (3 bones share pitch, yaw and stance twist)
	var right_m := fwd_m.cross(up_m).normalized()
	for n in ["spine_01", "spine_02", "spine_03"]:
		var i := _bone(n)
		if i < 0:
			continue
		var g := sk.get_bone_global_pose(i)
		var r := Basis(up_m, (yaw - twist * (1.0 - low_ready * 0.5)) / 3.0) * Basis(right_m, -pitch / 3.0)
		sk.set_bone_global_pose(i, Transform3D(r * g.basis, g.origin))
	if hide_head:
		for n in ["neck_01", "Head"]:
			var i := _bone(n)
			if i >= 0:
				var g := sk.get_bone_global_pose(i)
				sk.set_bone_global_pose(i, Transform3D(g.basis.scaled_local(Vector3.ONE * 0.01), g.origin))
	# 2. gun
	var ur := _bone("upperarm_r")
	var ul := _bone("upperarm_l")
	if ur < 0 or ul < 0:
		return
	if place_gun:
		var s_r := xf * sk.get_bone_global_pose(ur).origin
		var s_l := xf * sk.get_bone_global_pose(ul).origin
		var body_fwd := (xf.basis * fwd_m).normalized()
		var low := (body_fwd * cos(0.6) + Vector3.DOWN * sin(0.6)).rotated(Vector3.UP, 0.45).normalized()
		var d := aim_w.slerp(low, low_ready).normalized()
		var side := d.cross(Vector3.UP).normalized()
		var gup := side.cross(d).normalized()
		var o: Vector3
		if kind == "pistol":
			var mid := (s_r + s_l) * 0.5
			o = mid + d * 0.46 - gup * 0.12
		else:
			var butt: float = gun.get_meta("butt", 0.28)
			o = s_r + d * (shoulder_fwd + butt) - gup * 0.035 - side * 0.03
		gun.global_transform = Transform3D(Basis(side, gup, -d), o)
	# 3. arms
	var gr := gun.get_node_or_null("GripR") as Node3D
	var gl := gun.get_node_or_null("GripL") as Node3D
	if gr == null or gl == null:
		return
	var gb := gun.global_basis.orthonormalized()
	var g_side := gb.x
	var g_up := gb.y
	var tr := inv * gr.global_position
	var tl := inv * gl.global_position
	if reload_k > 0.0:
		var mag := gun.get_node_or_null("Mag") as Node3D
		var mp := inv * ((mag.global_position if mag else gl.global_position) - g_up * 0.12)
		tl = tl.lerp(mp, reload_k)
	var sh_r := sk.get_bone_global_pose(ur).origin
	var sh_l := sk.get_bone_global_pose(ul).origin
	var down_m := Vector3.DOWN
	var side_m := (inv.basis * g_side).normalized()
	_ik(sk, "upperarm_r", "lowerarm_r", "hand_r", tr, sh_r + side_m * 0.25 + down_m * 0.5)
	_ik(sk, "upperarm_l", "lowerarm_l", "hand_l", tl, sh_l - side_m * 0.15 + down_m * 0.6)
	# 4. hands: fingers across the grip (right) / around the handguard (left)
	var up_ms := (inv.basis * g_up).normalized()
	_point_hand(sk, "hand_r", "middle_01_r", (-side_m * 0.75 - up_ms * 0.65).normalized())
	_point_hand(sk, "hand_l", "middle_01_l", (side_m * 0.7 + up_ms * 0.55).normalized() if kind != "pistol" else (side_m * 0.8 - up_ms * 0.3).normalized())


## Two-bone IK in model space: a (root), b (middle), c (end) -> end on t, elbow toward pole.
func _ik(sk: Skeleton3D, root_n: String, mid_n: String, end_n: String, t: Vector3, pole: Vector3) -> void:
	var ia := _bone(root_n)
	var ib := _bone(mid_n)
	var ic := _bone(end_n)
	if ia < 0 or ib < 0 or ic < 0:
		return
	var a := sk.get_bone_global_pose(ia).origin
	var b := sk.get_bone_global_pose(ib).origin
	var c := sk.get_bone_global_pose(ic).origin
	var l1 := a.distance_to(b)
	var l2 := b.distance_to(c)
	var to_t := t - a
	var d := clampf(to_t.length(), absf(l1 - l2) + 0.001, l1 + l2 - 0.001)
	var dir := to_t.normalized()
	var p := pole - a
	var perp := (p - dir * p.dot(dir))
	if perp.length() < 0.001:
		perp = Vector3.DOWN - dir * Vector3.DOWN.dot(dir)
	perp = perp.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var elbow := a + dir * cos_a * l1 + perp * sqrt(1.0 - cos_a * cos_a) * l1
	_aim_bone(sk, ia, b - a, elbow - a)
	b = sk.get_bone_global_pose(ib).origin
	c = sk.get_bone_global_pose(ic).origin
	_aim_bone(sk, ib, c - b, (a + dir * d) - b)


func _aim_bone(sk: Skeleton3D, i: int, from: Vector3, to: Vector3) -> void:
	if from.length() < 0.0001 or to.length() < 0.0001:
		return
	var q := Quaternion(from.normalized(), to.normalized())
	var g := sk.get_bone_global_pose(i)
	sk.set_bone_global_pose(i, Transform3D(Basis(q) * g.basis, g.origin))


func _point_hand(sk: Skeleton3D, hand: String, finger: String, want: Vector3) -> void:
	var ih := _bone(hand)
	var f := _bone(finger)
	if ih < 0 or f < 0:
		return
	var h := sk.get_bone_global_pose(ih).origin
	var fp := sk.get_bone_global_pose(f).origin
	_aim_bone(sk, ih, fp - h, want)
