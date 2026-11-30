extends Node
## Rifle rig check: one soldier per pose in a row, lit, camera at 3/4 front. Off-screen window:
##   godot --path . --position -5000,-5000 --resolution 1600x900 -- --rig-test out.png [--side]

const Soldier := preload("res://scripts/fps/soldier.gd")

const POSES := [["ariete", "aim", 0.0], ["ariete", "aim_up", 0.0], ["ariete", "ready", 1.0],
	["ariete", "reload", 0.0], ["lince", "aim", 0.0], ["falco", "aim", 0.0], ["vipera", "aim", 0.0]]


var out := "build/shots/rig.png"
var side := false


func _ready() -> void:
	var root := Node3D.new()
	add_child(root)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.6, 0.66)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.7, 0.7, 0.72)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	root.add_child(sun)
	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 40)
	floor_mi.mesh = pm
	root.add_child(floor_mi)
	var soldiers: Array = []
	for i in POSES.size():
		var s := Soldier.new()
		s.weapon = POSES[i][0]
		s.team = i % 2
		root.add_child(s)
		s.position = Vector3((i - 3) * 1.5, 0, 0)
		soldiers.append(s)
	var cam := Camera3D.new()
	root.add_child(cam)
	if side:
		cam.position = Vector3(-9, 1.6, -2.5)
		cam.look_at(Vector3(-1, 1.1, 0))
	else:
		cam.position = Vector3(2.5, 1.9, -7.5)
		cam.look_at(Vector3(0, 1.0, 0))
	cam.fov = 50
	cam.make_current()
	for f in 40:
		for i in soldiers.size():
			var s: Node3D = soldiers[i]
			if s.rig == null:
				continue
			var pose: String = POSES[i][1]
			s.rig.aim = Vector3(0, 0.45 if pose == "aim_up" else 0.0, -1).normalized()
			s.rig.low_ready = POSES[i][2]
			s.rig.reload_k = 1.0 if pose == "reload" else 0.0
			s.set_process(false)
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out)
	print("rig shot: ", out)
	get_tree().quit()
