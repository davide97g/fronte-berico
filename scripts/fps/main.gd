extends Node
## Fronte Berico entry point: title menu (loadout, time of day, difficulty) -> loading ->
## match with HUD and viewmodel overlay; Esc pauses, Enter after the end restarts.
##
## Command line (after `--`):
##   --play                  skip the menu
##   --bots-only             6 v 6 bots, spectator camera (headless tests)
##   --quit-after SECONDS    print the scoreboard and quit
##   --primary ariete|lince|falco   --time giorno|tramonto|notte   --skill 0..1   --seed N
##   --server [--port 8090]  headless multiplayer server (bots fill the teams)
##   --connect URL [--name N] join a server (ws://127.0.0.1:8090, wss://fronte.davideghiotto.it)
##   --autopilot             the local player aims and fires by itself (network tests)

const Match := preload("res://scripts/fps/match.gd")
const Hud := preload("res://scripts/fps/hud.gd")
const Weapons := preload("res://scripts/fps/weapons.gd")
const Net := preload("res://scripts/fps/net.gd")
const DEFAULT_SERVER := "wss://fronte.davideghiotto.it/ws"
const FONT_UI := preload("res://assets/fonts/RussoOne-Regular.ttf")
const FONT_MONO := preload("res://assets/fonts/ShareTechMono-Regular.ttf")

var opts := {"primary": "ariete", "time": "giorno", "skill": 0.5}
var game: Node3D
var _menu: Control
var _loading: Control
var _bar: ProgressBar
var _label: Label
var _overlay: CanvasLayer
var _pause: Control
var _args := {}
var net: Node
var _status: Label


func _ready() -> void:
	_args = _parse(OS.get_cmdline_user_args())
	opts.merge(_args, true)
	if _args.has("rig_test"):
		var t: Node = load("res://tests/rig_shot.gd").new()
		t.out = str(_args.rig_test)
		t.side = _args.has("side")
		add_child(t)
		return
	if _args.has("server"):
		_serve()
		return
	if _args.has("connect"):
		_join(str(_args.connect), str(_args.get("name", "Soldato")))
		return
	if _args.has("play") or _args.has("bots_only"):
		_start()
	else:
		_build_menu()


func _parse(a: PackedStringArray) -> Dictionary:
	var d := {}
	var i := 0
	while i < a.size():
		var k := a[i].trim_prefix("--").replace("-", "_")
		if i + 1 < a.size() and not a[i + 1].begins_with("--"):
			var v := a[i + 1]
			d[k] = float(v) if v.is_valid_float() else v
			i += 2
		else:
			d[k] = true
			i += 1
	return d


# --------------------------------------------------------------------------------------
# Menu
# --------------------------------------------------------------------------------------

func _theme() -> Theme:
	var t := Theme.new()
	t.default_font = FONT_UI
	t.default_font_size = 22
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.11, 0.1, 0.85)
	sb.border_color = Color(0.75, 0.7, 0.5, 0.5)
	sb.set_border_width_all(2)
	sb.set_content_margin_all(12)
	var hov := sb.duplicate() as StyleBoxFlat
	hov.bg_color = Color(0.32, 0.3, 0.18, 0.95)
	hov.border_color = Color(1, 0.85, 0.4)
	var pr := hov.duplicate() as StyleBoxFlat
	pr.bg_color = Color(0.55, 0.45, 0.15, 1)
	for n in ["normal", "focus"]:
		t.set_stylebox(n, "Button", sb)
	t.set_stylebox("hover", "Button", hov)
	t.set_stylebox("pressed", "Button", pr)
	t.set_color("font_color", "Button", Color(0.92, 0.9, 0.82))
	return t


func _build_menu() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var layer := CanvasLayer.new()
	add_child(layer)
	_menu = Control.new()
	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.theme = _theme()
	layer.add_child(_menu)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.055, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(bg)
	var stripes := Control.new()
	stripes.set_anchors_preset(Control.PRESET_FULL_RECT)
	stripes.draw.connect(func() -> void:
		var s := stripes.size
		for i in 40:
			var x := -s.y + i * 90.0
			stripes.draw_line(Vector2(x, s.y), Vector2(x + s.y, 0), Color(1, 0.9, 0.6, 0.025), 30)
		stripes.draw_rect(Rect2(0, s.y - 6, s.x, 6), Color(0.8, 0.65, 0.25)))
	_menu.add_child(stripes)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.position = Vector2(-330, -330)
	box.custom_minimum_size = Vector2(660, 0)
	box.add_theme_constant_override("separation", 14)
	_menu.add_child(box)
	var title := Label.new()
	title.text = "FRONTE BERICO"
	title.add_theme_font_size_override("font_size", 78)
	title.add_theme_color_override("font_color", Color(0.95, 0.88, 0.62))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var sub := Label.new()
	sub.text = "Team Deathmatch · Vicenza, centro storico · 6 contro 6"
	sub.add_theme_font_override("font", FONT_MONO)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)
	box.add_child(_spacer(18))
	box.add_child(_choice("ARMA PRINCIPALE", "primary", [["ariete", "ARIETE · fucile d'assalto"], ["lince", "LINCE · mitraglietta"], ["falco", "FALCO · cecchino"]]))
	box.add_child(_choice("ORARIO", "time", [["giorno", "GIORNO"], ["tramonto", "TRAMONTO"], ["notte", "NOTTE"]]))
	box.add_child(_choice("NEMICI", "skill", [[0.3, "RECLUTE"], [0.55, "VETERANI"], [0.85, "ÉLITE"]]))
	box.add_child(_spacer(14))
	var go := Button.new()
	go.text = "SCHIERATI"
	go.add_theme_font_size_override("font_size", 34)
	go.custom_minimum_size = Vector2(0, 74)
	go.pressed.connect(func() -> void:
		Sfx.play("ui")
		_start())
	box.add_child(go)
	go.call_deferred("grab_focus")       # keyboard / pad: Enter or A starts
	box.add_child(_spacer(6))
	var ml := Label.new()
	ml.text = "MULTIGIOCATORE"
	ml.add_theme_font_size_override("font_size", 15)
	ml.add_theme_color_override("font_color", Color(0.85, 0.75, 0.45))
	box.add_child(ml)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	var name_in := LineEdit.new()
	name_in.placeholder_text = "Nome"
	name_in.text = str(opts.get("name", ""))
	name_in.max_length = 16
	name_in.custom_minimum_size = Vector2(170, 0)
	row.add_child(name_in)
	var url_in := LineEdit.new()
	url_in.text = str(opts.get("server_url", DEFAULT_SERVER))
	url_in.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(url_in)
	var join_b := Button.new()
	join_b.text = "ENTRA"
	join_b.pressed.connect(func() -> void:
		Sfx.play("ui")
		opts["name"] = name_in.text
		opts["server_url"] = url_in.text
		_join(url_in.text.strip_edges(), name_in.text.strip_edges()))
	row.add_child(join_b)
	_status = Label.new()
	_status.text = str(opts.get("status", ""))
	_status.add_theme_color_override("font_color", Color(1, 0.55, 0.4))
	_status.add_theme_font_size_override("font_size", 15)
	box.add_child(_status)
	var help := Label.new()
	help.text = "WASD muovi · Shift scatto · C/Ctrl accovacciati (in scatto: scivolata) · Spazio salta · R ricarica · G granata\nMouse: guarda, sx spara, dx mira, rotella arma  ·  Senza mouse: frecce guardano, F spara, E mira, Q cambia arma\nGamepad: stick, R2 spara, L2 mira, A salta, B accovacciati, X ricarica, Y arma, R1 granata · Tab punteggi · Esc pausa"
	help.add_theme_font_override("font", FONT_MONO)
	help.add_theme_font_size_override("font_size", 16)
	help.add_theme_color_override("font_color", Color(1, 1, 1, 0.55))
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(help)
	var credit := Label.new()
	credit.text = "Mappa © OpenStreetMap contributors (ODbL) · personaggi Quaternius (CC0)"
	credit.add_theme_font_size_override("font_size", 13)
	credit.add_theme_color_override("font_color", Color(1, 1, 1, 0.35))
	credit.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	credit.position = Vector2(20, -34)
	_menu.add_child(credit)


func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _choice(label: String, key: String, items: Array) -> Control:
	var v := VBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", Color(0.85, 0.75, 0.45))
	v.add_child(l)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	v.add_child(h)
	var group := ButtonGroup.new()
	for it: Array in items:
		var b := Button.new()
		b.text = str(it[1])
		b.toggle_mode = true
		b.button_group = group
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 17)
		b.button_pressed = str(opts.get(key)) == str(it[0])
		var val: Variant = it[0]
		b.pressed.connect(func() -> void:
			opts[key] = val
			Sfx.play("ui"))
		h.add_child(b)
	return v


# --------------------------------------------------------------------------------------
# Match
# --------------------------------------------------------------------------------------

func _start() -> void:
	if _menu:
		_menu.get_parent().queue_free()
		_menu = null
	_show_loading()
	game = Match.new()
	game.name = "Match"
	add_child(game)
	game.net = net
	game.loading.connect(func(f: float, l: String) -> void:
		if _bar:
			_bar.value = f * 100.0
			_label.text = l)
	game.ended.connect(func(_w: int) -> void: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE)
	await game.setup(opts)
	if opts.has("shot") and game.player == null:
		_shoot_screens()
	_loading.get_parent().queue_free()
	_loading = null
	_overlay = CanvasLayer.new()
	_overlay.layer = 1
	add_child(_overlay)
	if game.player:
		game.player.setup_viewmodel(_overlay, game.env.environment)
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var hud := Hud.new()
	hud.game = game
	var hl := CanvasLayer.new()
	hl.layer = 2
	add_child(hl)
	hl.add_child(hud)
	if opts.has("flick") and game.player:
		_flicker_test(hl, _overlay)
		return
	if opts.has("zf") and game.player:
		_zfight_test(hl, _overlay)
		return
	if opts.has("shot") and game.player:
		_shoot_screens()
	if opts.has("pose") and game.player:
		var v := str(opts.pose).split(",")
		var px := float(v[0])
		var pz := float(v[1])
		var yaw := deg_to_rad(float(v[2])) if v.size() > 2 else 0.0
		game.player.spawn(Vector3(px, game.ow.height(px, pz) + 0.2, pz), Vector3(-sin(yaw), 0, -cos(yaw)))


## --zf out.png --shot-tour x,z,yaw;…: z-fighting probe. Freezes the match, grabs the frame, moves
## the camera 2 cm sideways, grabs again; pixels that change a lot for a 2 cm move are surfaces
## fighting for the same depth. Prints the count and writes a red mask per pose.
## --flick out.png --walk --shot-tour …: shimmer probe while walking. Three consecutive frames:
## a pixel that goes bright-dark-bright (or the reverse) by > 0.1 is flickering; smooth motion
## only drifts one way. Prints the share of flickering samples, writes a red mask.
func _flicker_test(hud_layer: CanvasLayer, vm_layer: CanvasLayer) -> void:
	hud_layer.visible = false
	vm_layer.visible = false
	var poses: PackedStringArray = str(opts.get("shot_tour", "0,0,0")).split(";")
	var i := 0
	var total := 0.0
	for pose in poses:
		var v := pose.split(",")
		var px := float(v[0])
		var pz := float(v[1])
		game.player.spawn(Vector3(px, game.ow.height(px, pz) + 0.2, pz), Vector3(-sin(deg_to_rad(float(v[2]))), 0, -cos(deg_to_rad(float(v[2])))))
		await get_tree().create_timer(1.2).timeout
		var bad := 0
		var n := 0
		var mask: Image
		for rep in 4:
			var fr: Array[Image] = []
			for k in 3:
				await RenderingServer.frame_post_draw
				fr.append(get_viewport().get_texture().get_image())
				if rep == 0 and i == 0:
					var cg: Transform3D = game.player.cam.get_global_transform_interpolated()
					print("  cam frame %d: pos %s yaw %.4f  physics_frames %d" % [k, cg.origin, game.player.rotation.y, Engine.get_physics_frames()])
			if mask == null:
				mask = Image.create(fr[0].get_width(), fr[0].get_height(), false, Image.FORMAT_RGB8)
			for y in range(0, fr[0].get_height(), 3):
				for x in range(0, fr[0].get_width(), 3):
					var a := fr[0].get_pixel(x, y).get_luminance()
					var b := fr[1].get_pixel(x, y).get_luminance()
					var c := fr[2].get_pixel(x, y).get_luminance()
					n += 1
					if (b - a > 0.1 and b - c > 0.1) or (a - b > 0.1 and c - b > 0.1):
						bad += 1
						mask.set_pixel(x, y, Color(1, 0.1, 0.1))
					elif rep == 0:
						mask.set_pixel(x, y, Color(a * 0.4, a * 0.4, a * 0.4))
		var share := 100.0 * bad / maxf(n, 1)
		total += share
		var out := str(opts.flick).replace(".png", "_%d.png" % i)
		mask.save_png(out)
		print("flicker pose %d: %.2f%% samples -> %s" % [i, share, out])
		i += 1
	print("flicker mean: %.2f%%" % (total / maxf(poses.size(), 1)))
	get_tree().quit()


func _zfight_test(hud_layer: CanvasLayer, vm_layer: CanvasLayer) -> void:
	game.running = false
	hud_layer.visible = false
	vm_layer.visible = false
	var poses: PackedStringArray = str(opts.get("shot_tour", "0,0,0")).split(";")
	var i := 0
	for pose in poses:
		var v := pose.split(",")
		var px := float(v[0])
		var pz := float(v[1])
		game.player.spawn(Vector3(px, game.ow.height(px, pz) + 0.2, pz), Vector3(-sin(deg_to_rad(float(v[2]))), 0, -cos(deg_to_rad(float(v[2])))))
		await get_tree().create_timer(1.5).timeout
		var cam: Camera3D = game.player.cam
		await RenderingServer.frame_post_draw
		var a := get_viewport().get_texture().get_image()
		cam.position.x += float(opts.get("zf_move", 0.02))
		for k in 3:
			await RenderingServer.frame_post_draw
		var b := get_viewport().get_texture().get_image()
		cam.position.x -= float(opts.get("zf_move", 0.02))
		var mask := Image.create(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8)
		var bad := 0
		for y in range(0, a.get_height(), 2):
			for x in range(0, a.get_width(), 2):
				var d := absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
				if d > 0.12:
					bad += 1
					mask.set_pixel(x, y, Color(1, 0.1, 0.1))
				else:
					var l := a.get_pixel(x, y).get_luminance() * 0.4
					mask.set_pixel(x, y, Color(l, l, l))
		var out := str(opts.zf).replace(".png", "_%d.png" % i)
		mask.save_png(out)
		print("zf pose %d: %d flickering samples -> %s" % [i, bad, out])
		i += 1
	get_tree().quit()


## --shot out.png [--shot-after s]: grab the screen (HUD included) and quit. Several poses
## with --shot-tour x,z,yaw;x,z,yaw…  -> out_0.png, out_1.png …
func _shoot_screens() -> void:
	var out := str(opts.shot)
	var poses: Array = [null]
	if opts.has("shot_tour"):
		poses = str(opts.shot_tour).split(";")
	var i := 0
	for pose: Variant in poses:
		if pose != null and game.player:
			var v := str(pose).split(",")
			var px := float(v[0])
			var pz := float(v[1])
			var yaw := deg_to_rad(float(v[2]))
			game.player.spawn(Vector3(px, game.ow.height(px, pz) + 0.2, pz), Vector3(-sin(yaw), 0, -cos(yaw)))
			if v.size() > 3:
				game.player._pitch = deg_to_rad(float(v[3]))
		await get_tree().create_timer(float(opts.get("shot_after", 4.0))).timeout
		if opts.has("seq"):     # N consecutive frames (flicker hunting)
			for k in int(opts.seq):
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png(out.replace(".png", "_f%02d.png" % k))
			print("seq: ", out)
			get_tree().quit()
			return
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := out if poses.size() == 1 else out.replace(".png", "_%d.png" % i)
		img.save_png(path)
		print("shot: ", path)
		i += 1
	get_tree().quit()


# --------------------------------------------------------------------------------------
# Multiplayer
# --------------------------------------------------------------------------------------

func _serve() -> void:
	net = Net.new()
	net.name = "Net"
	add_child(net)
	var port := int(_args.get("port", Net.PORT))
	if net.host(port) != OK:
		push_error("cannot listen on %d" % port)
		get_tree().quit(1)
		return
	opts["mode"] = "server"
	game = Match.new()
	game.name = "Match"
	add_child(game)
	game.net = net
	await game.setup(opts)
	net.game = game
	game.ready_for_players = true
	net.flush_pending()
	print("server ready: seed %d, %s" % [game.world_seed, game.time_of_day])


func _join(url: String, player_name: String) -> void:
	if url.is_empty():
		return
	if net:
		net.leave()
		net.queue_free()
	net = Net.new()
	net.name = "Net"
	add_child(net)
	net.welcomed.connect(_on_welcome)
	net.failed.connect(_on_net_failed)
	multiplayer.connected_to_server.connect(func() -> void:
		net.say_hello(player_name, str(opts.primary)), CONNECT_ONE_SHOT)
	if _status:
		_status.text = "Connessione a %s…" % url
	if net.join(url) != OK:
		_on_net_failed("Indirizzo non valido")


func _on_welcome(info: Dictionary) -> void:
	opts["mode"] = "client"
	opts["my_id"] = info.id
	opts["roster"] = info.roster
	opts["seed"] = info.seed
	opts["time"] = info.time
	opts["scores"] = info.scores
	opts["time_left"] = info.time_left
	await _start()
	game.net = net
	net.attach(game)
	net.client_ready.rpc_id(1)
	if _args.has("quit_after"):
		get_tree().create_timer(float(_args.quit_after)).timeout.connect(func() -> void:
			var p: Node = game.player
			print("client %s: team %d K %d D %d score %d alive %s, scores %s, %d fighters, %.0f s left" % [
				net.my_id, p.team, p.kills, p.deaths, p.score, p.alive, game.scores, game.fighters().size(), game.time_left])
			get_tree().quit())


func _on_net_failed(reason: String) -> void:
	print("net: ", reason)
	if _args.has("connect") and _args.has("quit_after"):
		get_tree().quit(1)
		return
	opts["status"] = reason
	_restart(false)


func _show_loading() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	_loading = ColorRect.new()
	(_loading as ColorRect).color = Color(0.05, 0.055, 0.05)
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_loading)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.position = Vector2(-300, -40)
	v.custom_minimum_size = Vector2(600, 0)
	_loading.add_child(v)
	_label = Label.new()
	_label.text = "Caricamento"
	_label.add_theme_font_override("font", FONT_UI)
	_label.add_theme_font_size_override("font_size", 24)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_label)
	_bar = ProgressBar.new()
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(600, 10)
	v.add_child(_bar)


func _unhandled_input(e: InputEvent) -> void:
	if game == null or game.player == null:
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k := (e as InputEventKey).physical_keycode
		if not game.running and game.time_left < game.TIME_LIMIT and game.mode != "client":
			if k == KEY_ENTER or k == KEY_KP_ENTER:
				_restart(true)
			elif k == KEY_ESCAPE:
				_restart(false)
			return
		if k == KEY_ESCAPE:
			_toggle_pause()
	elif e is InputEventJoypadButton and e.pressed and (e as InputEventJoypadButton).button_index == JOY_BUTTON_START:
		if game.running:
			_toggle_pause()
	elif e is InputEventMouseButton and e.pressed and _pause == null and game.running:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _toggle_pause() -> void:
	if _pause:
		_pause.get_parent().queue_free()
		_pause = null
		get_tree().paused = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		game.player.input_enabled = true
		return
	get_tree().paused = game.mode != "client"     # online the world keeps going
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	game.player.input_enabled = false
	var layer := CanvasLayer.new()
	layer.layer = 5
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	_pause = ColorRect.new()
	(_pause as ColorRect).color = Color(0, 0, 0, 0.6)
	_pause.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause.theme = _theme()
	layer.add_child(_pause)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.position = Vector2(-180, -100)
	v.custom_minimum_size = Vector2(360, 0)
	v.add_theme_constant_override("separation", 12)
	_pause.add_child(v)
	var items: Array = [["RIPRENDI", _toggle_pause], ["RICOMINCIA", func() -> void: _restart(true)], ["MENU", func() -> void: _restart(false)]]
	if game.mode == "client":
		items = [["RIPRENDI", _toggle_pause], ["ESCI DALLA PARTITA", func() -> void: _restart(false)]]
	for it: Array in items:
		var b := Button.new()
		b.text = it[0]
		b.custom_minimum_size = Vector2(0, 56)
		b.pressed.connect(it[1])
		v.add_child(b)
		if v.get_child_count() == 1:
			b.call_deferred("grab_focus")


func _restart(play: bool) -> void:
	get_tree().paused = false
	if net:
		net.leave()
		net = null
		for k in ["mode", "my_id", "roster", "scores", "time_left"]:
			opts.erase(k)
	for c in get_children():
		c.queue_free()
	game = null
	_pause = null
	await get_tree().process_frame
	if play:
		_start()
	else:
		_build_menu()
