extends Node3D
## A real person of Le Alte: Quaternius' Universal Base Characters (CC0), dressed by
## tools/blender/people/build_people.py (top, sleeves, trousers, shoes, cap, hairstyles) and
## animated with the Universal Animation Library (same skeleton). Each look tints the clothes,
## the skin and the hair, and picks sleeves / cap / hairstyle.
##
##   var p := Person.new(); p.look = Person.random_look(rng); add_child(p)
##   every frame: p.speed = horizontal m/s; p.set_state("walk"|"air"|"spray"|"punch"|"down"|"dance"|"talk")
##
## Feet at y = 0, facing -Z.

const SCENES := {"male": "res://assets/people/people_male.glb", "female": "res://assets/people/people_female.glb"}
const ANIMS := "res://assets/people/ual1.glb"

## Skin tones (keys of SKIN_TINT: multipliers on the medium-tan base texture, >1 lightens).
const SKIN := ["#f0d6c2", "#e2bd9c", "#d9b08f", "#b98863", "#94633f", "#6e4529", "#4d2f1c"]
const SKIN_TINT := {"#f0d6c2": Vector3(1.42, 1.32, 1.26), "#e2bd9c": Vector3(1.28, 1.18, 1.1),
	"#d9b08f": Vector3(1.12, 1.04, 0.98), "#b98863": Vector3(1.0, 1.0, 1.0), "#94633f": Vector3(0.78, 0.72, 0.68),
	"#6e4529": Vector3(0.58, 0.52, 0.48), "#4d2f1c": Vector3(0.42, 0.37, 0.34), "#ffffff": Vector3(1.0, 1.0, 1.0)}
const SKIN_SHADER := """shader_type spatial;
uniform sampler2D tex : source_color, filter_linear_mipmap;
uniform sampler2D nrm : hint_normal, filter_linear_mipmap;
uniform vec3 tint = vec3(1.0);
void fragment() {
	ALBEDO = min(texture(tex, UV).rgb * tint, vec3(1.0));
	NORMAL_MAP = texture(nrm, UV).rgb;
	ROUGHNESS = 0.62;
}"""
static var _skin_shader: Shader
const TOPS := ["#151517", "#f2f2f0", "#c9252c", "#1d3f8f", "#2f7a3e", "#e8b21c", "#6b2a86", "#ff6a1a",
	"#2b2b30", "#8c8f96", "#0f6f74", "#d94c8a", "#3d2b1f", "#556b2f"]
const PANTS := ["#16171a", "#2a2c31", "#3b4456", "#4b5d7a", "#6b5a3e", "#1e2a44", "#7d7f84", "#2e3a2a", "#8aa0b8"]
const SHOES := ["#f4f4f2", "#111112", "#f4f4f2", "#c9252c", "#e8b21c", "#f4f4f2", "#2a5bd7", "#6b5a3e"]
const HAIR := ["#120d0a", "#2a1a10", "#4a2e1a", "#8a6a3a", "#c9a46a", "#1b1b1d", "#9a9a9a"]
const HAIRSTYLES := {"male": ["Hair_Buzzed", "Hair_SimpleParted", "Hair_Beard", "none"],
	"female": ["Hair_Long", "Hair_Buns", "Hair_BuzzedFemale"]}

var look := {}
var speed := 0.0
var state := "walk"
var action_t := 0.0
var sprint := false

var _model: Node3D
var _anim: AnimationPlayer
var _skel: Skeleton3D
var _can: Node3D
var _cur := ""
static var _lib: AnimationLibrary
static var _scenes := {}
static var _mats := {}


static func random_look(rng: RandomNumberGenerator) -> Dictionary:
	var sex := "male" if rng.randf() < 0.58 else "female"
	var styles: Array = HAIRSTYLES[sex]
	return {
		"sex": sex,
		"skin": SKIN[rng.randi() % SKIN.size()],
		"top": TOPS[rng.randi() % TOPS.size()],
		"top2": TOPS[rng.randi() % TOPS.size()],
		"pants": PANTS[rng.randi() % PANTS.size()],
		"shoes": SHOES[rng.randi() % SHOES.size()],
		"hair": HAIR[rng.randi() % HAIR.size()],
		"hairstyle": styles[rng.randi() % styles.size()],
		"hat": ["cap", "none", "none", "cap", "none"][rng.randi() % 5],
		"hoodie": rng.randf() < 0.65,
		"height": rng.randf_range(0.95, 1.04),
	}


## Older looks (procedural era) -> fill what is missing.
static func normalize(l: Dictionary) -> Dictionary:
	var o := l.duplicate()
	if not o.has("sex"):
		o["sex"] = "male"
	if not o.has("hairstyle"):
		o["hairstyle"] = "Hair_Buzzed" if o.sex == "male" else "Hair_Long"
	var hat: String = str(o.get("hat", "none"))
	o["hat"] = "cap" if hat.begins_with("cap") or hat == "beanie" or hat == "durag" else "none"
	var skin_map := {"#f1d3b8": "#f0d6c2", "#e0b48f": "#d9b08f", "#c68f63": "#b98863", "#a0663f": "#94633f",
		"#7a4a2c": "#6e4529", "#5a3520": "#6e4529", "#3d2416": "#4d2f1c", "#ffffff": "#d9b08f"}
	o["skin"] = skin_map.get(str(o.get("skin", "#ffffff")), str(o.get("skin", "#ffffff")))
	o["height"] = clampf(float(o.get("height", 1.0)), 0.92, 1.06)
	return o


static func _library() -> AnimationLibrary:
	if _lib:
		return _lib
	_lib = AnimationLibrary.new()
	var s: Node = (load(ANIMS) as PackedScene).instantiate()
	var ap := s.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if ap:
		for n in ap.get_animation_list():
			var a: Animation = ap.get_animation(n).duplicate()
			if n.ends_with("_Loop") or n in ["Sword_Idle"]:
				a.loop_mode = Animation.LOOP_LINEAR
			_lib.add_animation(n, a)
	s.free()
	return _lib


static func _mat(kind: String, hex: String, src: Material = null) -> Material:
	var k := kind + hex
	if _mats.has(k):
		return _mats[k]
	var m: StandardMaterial3D
	if src is StandardMaterial3D:
		m = (src as StandardMaterial3D).duplicate()
	else:
		m = StandardMaterial3D.new()
		m.roughness = 0.92 if kind != "shoes" else 0.55
	m.albedo_color = Color(hex)
	_mats[k] = m
	return m


func _ready() -> void:
	if look.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		look = random_look(rng)
	look = normalize(look)
	var path: String = SCENES.get(look.sex, SCENES.male)
	if not _scenes.has(path):
		_scenes[path] = load(path)
	_model = (_scenes[path] as PackedScene).instantiate()
	_model.rotation.y = PI      # the model faces +Z
	_model.scale = Vector3.ONE * float(look.get("height", 1.0))
	add_child(_model)
	_dress()
	_skel = _model.find_child("Skeleton3D", true, false) as Skeleton3D
	_anim = AnimationPlayer.new()
	_anim.name = "Anim"
	_model.add_child(_anim)
	_anim.root_node = NodePath("..")
	_anim.add_animation_library("", _library())
	_anim.playback_default_blend_time = 0.22
	if _skel:
		var att := BoneAttachment3D.new()
		att.bone_name = "hand_r"
		_skel.add_child(att)
		_can = Node3D.new()
		att.add_child(_can)
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.032
		cm.bottom_radius = 0.032
		cm.height = 0.19
		mi.mesh = cm
		var m := StandardMaterial3D.new()
		m.albedo_color = Color("#d8d8dc")
		m.metallic = 0.8
		m.roughness = 0.3
		mi.material_override = m
		mi.position = Vector3(0, 0.08, 0.03)
		_can.add_child(mi)
		_can.visible = false
	_play("Idle", 1.0)
	_anim.seek(randf() * 2.0, true)


func _dress() -> void:
	var sleeves: bool = bool(look.get("hoodie", true))
	var style: String = str(look.get("hairstyle", "none"))
	var cap_on: bool = look.get("hat", "none") == "cap"
	for mi: MeshInstance3D in _model.find_children("*", "MeshInstance3D", true, false):
		var n := str(mi.name)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if n in ["Body", "Top", "Pants"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 120.0
		match n:
			"Body":
				mi.material_override = _skin(str(look.skin), mi.mesh.surface_get_material(0))
			"Top":
				mi.material_override = _mat("top", str(look.top))
			"Sleeves":
				mi.visible = sleeves
				mi.material_override = _mat("top", str(look.top))
			"Pants":
				mi.material_override = _mat("pants", str(look.pants))
			"Shoes":
				mi.material_override = _mat("shoes", str(look.shoes))
			"Cap":
				mi.visible = cap_on
				mi.material_override = _mat("cap", str(look.top2))
			"Eyes":
				mi.visibility_range_end = 14.0
			"Eyebrows":
				mi.visibility_range_end = 25.0
				mi.material_override = _mat("hair", str(look.hair), mi.mesh.surface_get_material(0))
			_:
				if n.begins_with("Hair_"):
					mi.visible = n == style and not (cap_on and n != "Hair_Beard")
					mi.visibility_range_end = 50.0
					mi.material_override = _mat("hair", str(look.hair), mi.mesh.surface_get_material(0))


static func _skin(key: String, src: Material) -> Material:
	var k := "skin" + key
	if _mats.has(k):
		return _mats[k]
	if _skin_shader == null:
		_skin_shader = Shader.new()
		_skin_shader.code = SKIN_SHADER
	var m := ShaderMaterial.new()
	m.shader = _skin_shader
	if src is StandardMaterial3D:
		m.set_shader_parameter("tex", (src as StandardMaterial3D).albedo_texture)
		m.set_shader_parameter("nrm", (src as StandardMaterial3D).normal_texture)
	m.set_shader_parameter("tint", SKIN_TINT.get(key, Vector3.ONE))
	_mats[k] = m
	return m


func _play(name: String, spd := 1.0, blend := -1.0) -> void:
	if _anim == null:
		return
	if name != _cur:
		_cur = name
		_anim.play(name, blend)
	_anim.speed_scale = spd


func set_state(st: String) -> void:
	if st != state:
		state = st
		action_t = 0.0


func _process(delta: float) -> void:
	action_t += delta
	if _anim == null:
		return
	if _can:
		_can.visible = state == "spray"
	match state:
		"air":
			_play("Jump", 1.0, 0.15)
		"punch":
			_play("Punch_Jab", 1.5, 0.08)
		"spray":
			_play("Spell_Simple_Idle", 1.0)
		"down":
			if _cur != "Death01":
				_play("Death01", 1.4, 0.1)
		"dance":
			_play("Dance", 1.0)
		"talk":
			_play("Idle_Talking", 1.0)
		"sit":
			_play("Sitting_Idle", 1.0)
		"aim":
			_play("Pistol_Idle", 1.0, 0.12)
		"shoot":
			_play("Pistol_Shoot", 2.2, 0.05)
		"reload":
			_play("Pistol_Reload", 1.1, 0.1)
		"crouch":
			_play("Crouch_Fwd" if speed > 0.4 else "Crouch_Idle", clampf(speed / 1.4, 0.7, 1.4) if speed > 0.4 else 1.0)
		_:
			var v := speed
			if v < 0.25:
				_play("Idle", 1.0)
			elif v < 2.6:
				_play("Walk", clampf(v / 1.45, 0.6, 1.6))
			elif v < 6.4:
				_play("Jog_Fwd", clampf(v / 3.6, 0.75, 1.5))
			else:
				_play("Sprint", clampf(v / 6.8, 0.8, 1.35))
