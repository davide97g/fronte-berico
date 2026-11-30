extends RefCounted
## Weapon stats and procedural models (no asset files): every gun is built from boxes and
## cylinders with gunmetal / polymer / wood PBR materials. Same model for the first-person
## viewmodel (scale 1, muzzle on -Z) and the soldiers' guns.
##
## Names are original: Ariete (assault rifle), Lince (SMG), Falco (bolt sniper), Vipera (pistol).

const DEFS := {
	"ariete": {"name": "ARIETE AR-9", "kind": "ar", "dmg": 31.0, "head": 1.6, "rpm": 690.0, "mag": 30, "reserve": 150,
		"reload": 2.1, "spread": 0.9, "ads_spread": 0.12, "recoil": 1.15, "range": 70.0, "min_dmg": 21.0,
		"ads_fov": 52.0, "ads_time": 0.24, "move": 0.95, "auto": true, "sound": "shot_ar", "slot": 0},
	"lince": {"name": "LINCE SMG-5", "kind": "smg", "dmg": 24.0, "head": 1.4, "rpm": 900.0, "mag": 32, "reserve": 192,
		"reload": 1.8, "spread": 1.2, "ads_spread": 0.3, "recoil": 0.75, "range": 30.0, "min_dmg": 14.0,
		"ads_fov": 58.0, "ads_time": 0.17, "move": 1.05, "auto": true, "sound": "shot_smg", "slot": 0},
	"falco": {"name": "FALCO .338", "kind": "sniper", "dmg": 98.0, "head": 2.0, "rpm": 48.0, "mag": 5, "reserve": 30,
		"reload": 2.9, "spread": 6.0, "ads_spread": 0.0, "recoil": 4.5, "range": 400.0, "min_dmg": 90.0,
		"ads_fov": 16.0, "ads_time": 0.36, "move": 0.88, "auto": false, "sound": "shot_sniper", "slot": 0, "scope": true, "bolt": true},
	"vipera": {"name": "VIPERA P-17", "kind": "pistol", "dmg": 28.0, "head": 1.5, "rpm": 400.0, "mag": 15, "reserve": 60,
		"reload": 1.4, "spread": 1.0, "ads_spread": 0.25, "recoil": 1.3, "range": 22.0, "min_dmg": 16.0,
		"ads_fov": 62.0, "ads_time": 0.14, "move": 1.08, "auto": false, "sound": "shot_pistol", "slot": 1},
}

const PRIMARIES := ["ariete", "lince", "falco"]

static var _mats := {}


static func damage(def: Dictionary, dist: float, head: bool) -> float:
	var d: float = def.dmg
	if dist > def.range:
		d = lerpf(def.dmg, def.min_dmg, clampf((dist - def.range) / def.range, 0.0, 1.0))
	return d * (def.head if head else 1.0)


static func mat(kind: String) -> StandardMaterial3D:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	match kind:
		"metal":
			m.albedo_color = Color(0.2, 0.205, 0.21)
			m.metallic = 0.7
			m.roughness = 0.42
		"metal2":
			m.albedo_color = Color(0.34, 0.34, 0.35)
			m.metallic = 0.85
			m.roughness = 0.3
		"polymer":
			m.albedo_color = Color(0.17, 0.17, 0.16)
			m.roughness = 0.68
		"tan":
			m.albedo_color = Color(0.48, 0.41, 0.3)
			m.roughness = 0.75
		"olive":
			m.albedo_color = Color(0.25, 0.27, 0.18)
			m.roughness = 0.8
		"glass":
			m.albedo_color = Color(0.15, 0.3, 0.35, 0.5)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.6
			m.roughness = 0.05
		"glove":
			m.albedo_color = Color(0.28, 0.25, 0.2)
			m.roughness = 0.85
		"sleeve":
			m.albedo_color = Color(0.36, 0.37, 0.26)
			m.roughness = 0.95
		"dot":
			m.albedo_color = Color(1.0, 0.1, 0.05)
			m.emission_enabled = true
			m.emission = Color(1.0, 0.1, 0.05)
			m.emission_energy_multiplier = 4.0
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats[kind] = m
	return m


static func _box(parent: Node3D, size: Vector3, pos: Vector3, kind: String, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.rotation_degrees = rot
	mi.material_override = mat(kind)
	parent.add_child(mi)
	return mi


static func _cyl(parent: Node3D, r: float, h: float, pos: Vector3, kind: String, axis_z := true, r2 := -1.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r if r2 < 0.0 else r2
	cm.height = h
	cm.radial_segments = 14
	mi.mesh = cm
	mi.position = pos
	if axis_z:
		mi.rotation_degrees = Vector3(90, 0, 0)
	mi.material_override = mat(kind)
	parent.add_child(mi)
	return mi


## The gun model, muzzle toward -Z, grip around the origin. Returns the root; its "Muzzle"
## child marks the barrel tip, "Mag" the magazine (animated on reload), "Sight" the eye point
## for aiming down sights (local position the camera lines up with).
static func build(id: String, shadows := false) -> Node3D:
	var path := "res://assets/guns/%s.glb" % id
	if ResourceLoader.exists(path):
		return _from_glb(id, path, shadows)
	return _procedural(id, shadows)


static var _glbs := {}


## Blender-built model (tools/blender/guns/build_guns.py): Body + Mag meshes, marker empties.
static func _from_glb(id: String, path: String, shadows: bool) -> Node3D:
	if not _glbs.has(path):
		_glbs[path] = load(path)
	var scene: Node3D = (_glbs[path] as PackedScene).instantiate()
	scene.name = id
	var kind: String = DEFS[id].kind
	var butt := scene.find_child("Butt", true, false) as Node3D
	scene.set_meta("butt", butt.position.z if butt else float(GRIPS[kind].butt))
	scene.set_meta("kind", kind)
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if m and m.resource_name == "glass":
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				m.albedo_color.a = 0.25
			elif m and m.resource_name == "dot":
				m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				m.albedo_color = Color(1.0, 0.1, 0.05)
	# empties come in as Node3D named like the markers; keep them as direct children
	for n in ["Muzzle", "Sight", "GripR", "GripL", "Mag"]:
		var node := scene.find_child(n, true, false)
		if node and node.get_parent() != scene:
			node.reparent(scene)
	return scene


static func _procedural(id: String, shadows := false) -> Node3D:
	var root := Node3D.new()
	root.name = id
	var def: Dictionary = DEFS[id]
	var mag: Node3D
	var muzzle := Node3D.new()
	muzzle.name = "Muzzle"
	var sight := Node3D.new()
	sight.name = "Sight"
	match str(def.kind):
		"ar":
			_box(root, Vector3(0.055, 0.075, 0.36), Vector3(0, 0.02, -0.12), "metal")          # receiver
			_box(root, Vector3(0.06, 0.06, 0.26), Vector3(0, 0.03, -0.42), "tan")              # handguard
			for i in 5:
				_box(root, Vector3(0.064, 0.012, 0.03), Vector3(0, 0.065, -0.32 - i * 0.05), "metal")  # rail
			_cyl(root, 0.012, 0.22, Vector3(0, 0.035, -0.66), "metal")                          # barrel
			_cyl(root, 0.02, 0.07, Vector3(0, 0.035, -0.79), "metal2")                          # flash hider
			_box(root, Vector3(0.05, 0.1, 0.06), Vector3(0, -0.05, -0.02), "polymer", Vector3(-18, 0, 0))  # grip
			mag = _box(root, Vector3(0.035, 0.16, 0.07), Vector3(0, -0.08, -0.18), "polymer", Vector3(12, 0, 0))
			_box(root, Vector3(0.045, 0.07, 0.22), Vector3(0, 0.01, 0.15), "tan")               # stock
			_box(root, Vector3(0.05, 0.11, 0.04), Vector3(0, -0.01, 0.27), "polymer")           # butt
			# red-dot optic
			_box(root, Vector3(0.04, 0.035, 0.09), Vector3(0, 0.083, -0.12), "metal")
			_cyl(root, 0.022, 0.03, Vector3(0, 0.115, -0.15), "metal", true)
			_cyl(root, 0.022, 0.03, Vector3(0, 0.115, -0.09), "metal", true)
			_box(root, Vector3(0.002, 0.002, 0.002), Vector3(0, 0.115, -0.16), "dot")
			muzzle.position = Vector3(0, 0.035, -0.84)
			sight.position = Vector3(0, 0.115, -0.05)
		"smg":
			_box(root, Vector3(0.05, 0.08, 0.3), Vector3(0, 0.02, -0.1), "polymer")
			_box(root, Vector3(0.054, 0.05, 0.14), Vector3(0, 0.03, -0.3), "metal")
			_cyl(root, 0.018, 0.16, Vector3(0, 0.035, -0.42), "metal2")                         # suppressor-ish
			_box(root, Vector3(0.045, 0.1, 0.05), Vector3(0, -0.05, -0.0), "polymer", Vector3(-14, 0, 0))
			mag = _box(root, Vector3(0.03, 0.18, 0.045), Vector3(0, -0.1, -0.15), "metal")
			_box(root, Vector3(0.02, 0.02, 0.2), Vector3(0, 0.04, 0.12), "metal")               # wire stock
			_box(root, Vector3(0.04, 0.09, 0.02), Vector3(0, 0.0, 0.22), "metal")
			_box(root, Vector3(0.012, 0.03, 0.012), Vector3(0, 0.075, -0.33), "metal")         # front post
			_box(root, Vector3(0.03, 0.025, 0.02), Vector3(0, 0.07, 0.02), "metal")            # rear sight
			muzzle.position = Vector3(0, 0.035, -0.5)
			sight.position = Vector3(0, 0.09, 0.08)
		"sniper":
			_box(root, Vector3(0.06, 0.08, 0.4), Vector3(0, 0.01, -0.12), "olive")              # chassis
			_box(root, Vector3(0.05, 0.06, 0.3), Vector3(0, 0.015, -0.45), "olive")
			_cyl(root, 0.015, 0.55, Vector3(0, 0.035, -0.75), "metal", true, 0.018)
			_cyl(root, 0.024, 0.08, Vector3(0, 0.035, -1.05), "metal2")                         # brake
			_box(root, Vector3(0.05, 0.11, 0.06), Vector3(0, -0.055, 0.02), "polymer", Vector3(-18, 0, 0))
			mag = _box(root, Vector3(0.04, 0.08, 0.09), Vector3(0, -0.05, -0.16), "metal")
			_box(root, Vector3(0.05, 0.09, 0.28), Vector3(0, -0.005, 0.2), "olive")             # stock
			_box(root, Vector3(0.05, 0.13, 0.04), Vector3(0, -0.01, 0.34), "polymer")
			_cyl(root, 0.006, 0.07, Vector3(0.05, 0.05, -0.04), "metal2", false).rotation_degrees = Vector3(0, 0, 90)  # bolt handle
			# scope
			_cyl(root, 0.022, 0.32, Vector3(0, 0.11, -0.12), "metal")
			_cyl(root, 0.032, 0.07, Vector3(0, 0.11, -0.3), "metal", true, 0.024)
			_cyl(root, 0.028, 0.05, Vector3(0, 0.11, 0.04), "metal")
			_cyl(root, 0.027, 0.002, Vector3(0, 0.11, -0.337), "glass")
			_box(root, Vector3(0.03, 0.04, 0.02), Vector3(0, 0.07, -0.2), "metal")
			_box(root, Vector3(0.03, 0.04, 0.02), Vector3(0, 0.07, -0.04), "metal")
			muzzle.position = Vector3(0, 0.035, -1.1)
			sight.position = Vector3(0, 0.11, 0.1)
		"pistol":
			_box(root, Vector3(0.032, 0.035, 0.19), Vector3(0, 0.03, -0.07), "metal2")          # slide
			_box(root, Vector3(0.03, 0.025, 0.17), Vector3(0, 0.0, -0.06), "polymer")           # frame
			_box(root, Vector3(0.03, 0.11, 0.05), Vector3(0, -0.055, 0.0), "polymer", Vector3(-14, 0, 0))
			mag = _box(root, Vector3(0.022, 0.04, 0.035), Vector3(0, -0.12, 0.012), "metal", Vector3(-14, 0, 0))
			_box(root, Vector3(0.006, 0.01, 0.006), Vector3(0, 0.052, -0.155), "metal")
			_box(root, Vector3(0.02, 0.01, 0.006), Vector3(0, 0.052, 0.015), "metal")
			muzzle.position = Vector3(0, 0.03, -0.17)
			sight.position = Vector3(0, 0.058, 0.06)
	if mag:
		mag.name = "Mag"
	root.add_child(muzzle)
	root.add_child(sight)
	_markers(root, str(def.kind))
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


const GRIPS := {
	"ar": {"r": Vector3(0, -0.045, 0.0), "l": Vector3(0, -0.015, -0.4), "butt": 0.29},
	"smg": {"r": Vector3(0, -0.045, 0.0), "l": Vector3(0, -0.02, -0.29), "butt": 0.23},
	"sniper": {"r": Vector3(0, -0.05, 0.02), "l": Vector3(0, -0.035, -0.44), "butt": 0.36},
	"pistol": {"r": Vector3(0, -0.055, 0.005), "l": Vector3(-0.012, -0.075, 0.02), "butt": 0.0},
}


## Hand targets for the IK rig (rifle_rig.gd) + stock length.
static func _markers(root: Node3D, kind: String) -> void:
	var g: Dictionary = GRIPS[kind]
	for k in ["r", "l"]:
		var m := Node3D.new()
		m.name = "GripR" if k == "r" else "GripL"
		m.position = g[k]
		root.add_child(m)
	root.set_meta("butt", g.butt)
	root.set_meta("kind", kind)


## First-person arms holding the gun: forearms + gloved hands, in the gun's frame.
static func arms(id: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Arms"
	var kind: String = DEFS[id].kind
	# right hand on the grip, forearm running back and down-right out of the screen
	_box(root, Vector3(0.075, 0.1, 0.11), Vector3(0.012, -0.06, 0.0), "glove", Vector3(-18, 0, 0))
	var fr := _cyl(root, 0.042, 0.34, Vector3(0.07, -0.16, 0.16), "sleeve", false, 0.048)
	fr.rotation_degrees = Vector3(62, 0, -28)
	# left hand under the handguard (or cupping the right hand for the pistol)
	var lz := -0.36 if kind == "ar" else (-0.28 if kind == "smg" else (-0.4 if kind == "sniper" else -0.02))
	var ly := -0.035 if kind != "pistol" else -0.09
	_box(root, Vector3(0.075, 0.06, 0.12), Vector3(-0.01, ly, lz), "glove")
	var fl := _cyl(root, 0.042, 0.46, Vector3(-0.12, ly - 0.12, lz + 0.18), "sleeve", false, 0.05)
	fl.rotation_degrees = Vector3(60, 0, 38)
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root
