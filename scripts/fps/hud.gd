extends Control
## In-match HUD, all drawn in _draw(): crosshair, hit markers, scope, ammo, score/clock,
## killfeed, streak banner, damage vignette + direction arrows, rotating minimap, death
## screen, scoreboard (Tab), end screen.

const Weapons := preload("res://scripts/fps/weapons.gd")
const FONT_UI := preload("res://assets/fonts/RussoOne-Regular.ttf")
const FONT_MONO := preload("res://assets/fonts/ShareTechMono-Regular.ttf")
const FRIEND := Color(0.35, 0.75, 1.0)
const FOE := Color(1.0, 0.3, 0.25)
const MAP_R := 110.0
const MAP_SCALE := 0.62          ## px per metre

var game: Node
var _feed: Array = []            ## [text, mine, t]
var _hit_t := 0.0
var _hit_kind := ""
var _banner := ""
var _banner_t := 0.0
var _segs := PackedVector2Array()
var _end_winner := -2
var _killer := ""


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	game.killfeed.connect(func(t: String, mine: bool) -> void:
		_feed.append([t, mine, 6.0])
		if _feed.size() > 6:
			_feed.pop_front())
	game.notify.connect(_on_notify)
	game.ended.connect(func(w: int) -> void: _end_winner = w)
	game.restarted.connect(func() -> void: _end_winner = -2)
	for r in game.ow.world.roads:
		if r.dead or r.water:
			continue
		for i in r.pts.size() - 1:
			var a: Vector2 = r.pts[i]
			var b: Vector2 = r.pts[i + 1]
			if game.arena.grow(60).has_point(a):
				_segs.append(a)
				_segs.append(b)


func _on_notify(t: String) -> void:
	if t.begins_with("streak:"):
		_banner = t.substr(7)
		_banner_t = 3.0
	elif t.begins_with("hit"):
		_hit_t = 0.25 if t != "hit_kill" else 0.45
		_hit_kind = t


func _process(delta: float) -> void:
	size = get_viewport_rect().size
	position = Vector2.ZERO
	_hit_t = maxf(0.0, _hit_t - delta)
	_banner_t = maxf(0.0, _banner_t - delta)
	for f: Array in _feed:
		f[2] -= delta
	_feed = _feed.filter(func(f: Array) -> bool: return f[2] > 0.0)
	queue_redraw()


func _text(s: String, pos: Vector2, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, font: Font = FONT_UI, width := -1.0) -> void:
	draw_string_outline(font, pos, s, align, width, size, 4, Color(0, 0, 0, 0.6 * col.a))
	draw_string(font, pos, s, align, width, size, col)


func _draw() -> void:
	var sz := size
	var c := sz * 0.5
	var p: CharacterBody3D = game.player
	if p == null:
		_draw_score(sz)
		_draw_feed(sz)
		return
	var d: Dictionary = p.def()
	# damage vignette
	var low := clampf(1.0 - p.health / 100.0, 0.0, 1.0)
	var vig := maxf(p.hurt_t * 0.6, low * 0.75)
	if vig > 0.01:
		for i in 12:
			var k := float(i) / 12.0
			var col := Color(0.55, 0.0, 0.0, vig * 0.09 * (1.0 - k))
			draw_rect(Rect2(Vector2.ZERO, Vector2(sz.x, sz.y * 0.12 * (1.0 - k))), col)
			draw_rect(Rect2(Vector2(0, sz.y * (1.0 - 0.12 * (1.0 - k))), Vector2(sz.x, sz.y * 0.12 * (1.0 - k))), col)
			draw_rect(Rect2(Vector2.ZERO, Vector2(sz.x * 0.1 * (1.0 - k), sz.y)), col)
			draw_rect(Rect2(Vector2(sz.x * (1.0 - 0.1 * (1.0 - k)), 0), Vector2(sz.x * 0.1 * (1.0 - k), sz.y)), col)
	# damage direction arrows
	for h: Array in p.hit_dirs:
		var dir: Vector3 = h[0]
		var local := p.global_basis.inverse() * dir
		var ang := atan2(local.x, -local.z)
		var a := clampf(float(h[1]), 0.0, 1.0)
		var r := 150.0
		var tip := c + Vector2(sin(ang), -cos(ang)) * (r + 26)
		var l := c + Vector2(sin(ang - 0.12), -cos(ang - 0.12)) * r
		var rr := c + Vector2(sin(ang + 0.12), -cos(ang + 0.12)) * r
		draw_colored_polygon(PackedVector2Array([tip, l, rr]), Color(0.9, 0.1, 0.05, 0.75 * a))
	if p.alive:
		# scope
		if d.has("scope") and p.ads > 0.9:
			var rad := sz.y * 0.46
			var black := Color(0, 0, 0, 1)
			draw_rect(Rect2(0, 0, c.x - rad, sz.y), black)
			draw_rect(Rect2(c.x + rad, 0, sz.x - c.x - rad, sz.y), black)
			draw_arc(c, rad + 60, 0, TAU, 96, black, 120)
			draw_line(Vector2(c.x - rad, c.y), Vector2(c.x + rad, c.y), Color(0, 0, 0, 0.9), 1.5)
			draw_line(Vector2(c.x, c.y - rad), Vector2(c.x, c.y + rad), Color(0, 0, 0, 0.9), 1.5)
			draw_line(Vector2(c.x - rad, c.y), Vector2(c.x - 40, c.y), Color(0, 0, 0, 1), 5)
			draw_line(Vector2(c.x + 40, c.y), Vector2(c.x + rad, c.y), Color(0, 0, 0, 1), 5)
			draw_line(Vector2(c.x, c.y + 40), Vector2(c.x, c.y + rad), Color(0, 0, 0, 1), 5)
			for i in range(1, 5):
				draw_line(Vector2(c.x - 6, c.y + i * 18), Vector2(c.x + 6, c.y + i * 18), Color(0, 0, 0, 0.9), 1.5)
		elif p.ads < 0.5 and not p.sprinting:
			var gap: float = 8.0 + (float(d.spread) + p.spread) * 7.0 + Vector2(p.velocity.x, p.velocity.z).length() * 2.2
			var col := Color(1, 1, 1, 0.85 * (1.0 - p.ads * 2.0))
			for v: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
				draw_line(c + v * gap, c + v * (gap + 10), Color(0, 0, 0, col.a * 0.5), 4)
				draw_line(c + v * gap, c + v * (gap + 10), col, 2)
		# hit marker
		if _hit_t > 0.0:
			var col := Color(1, 1, 1, _hit_t * 4.0) if _hit_kind == "hit" else (Color(1, 0.85, 0.2, 1) if _hit_kind == "hit_head" else Color(1, 0.2, 0.15, 1))
			for v: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_line(c + v * 7, c + v * 15, col, 2.5)
		# ammo
		var a: Array = p.ammo[p.weapon_id()]
		var br := Vector2(sz.x - 40, sz.y - 40)
		_text(str(d.name), br + Vector2(-360, -62), 22, Color(1, 1, 1, 0.8), HORIZONTAL_ALIGNMENT_RIGHT, FONT_UI, 360)
		_text("%d" % a[0], br + Vector2(-360, -8), 54, Color(1, 0.35, 0.3) if int(a[0]) <= int(d.mag) / 4 else Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, FONT_MONO, 260)
		_text("/ %d" % a[1], br + Vector2(-96, -10), 26, Color(1, 1, 1, 0.7), HORIZONTAL_ALIGNMENT_LEFT, FONT_MONO)
		for i in p.grenades:
			draw_circle(br + Vector2(-12 - i * 22, -100), 7, Color(0.75, 0.8, 0.6))
		if p.reloading > 0.0:
			_text("RICARICA", c + Vector2(-100, 70), 20, Color(1, 1, 1, 0.9), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, 200)
		elif int(a[0]) == 0 and int(a[1]) == 0:
			_text("SENZA MUNIZIONI — premi 2", c + Vector2(-200, 70), 20, Color(1, 0.4, 0.3), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, 400)
		elif int(a[0]) <= int(d.mag) / 4:
			_text("R  ricarica", c + Vector2(-100, 70), 18, Color(1, 0.8, 0.4, 0.9), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, 200)
		# health bar
		draw_rect(Rect2(40, sz.y - 46, 260, 8), Color(0, 0, 0, 0.45))
		draw_rect(Rect2(40, sz.y - 46, 260 * p.health / 100.0, 8), Color(1, 1, 1, 0.85) if p.health > 35 else Color(1, 0.3, 0.25))
		_text("STRISCIA %d" % p.streak, Vector2(40, sz.y - 58), 16, Color(1, 1, 1, 0.7))
	else:
		draw_rect(Rect2(Vector2.ZERO, sz), Color(0.25, 0, 0, 0.35))
		_text("SEI STATO ABBATTUTO", Vector2(0, c.y - 30), 44, Color(1, 1, 1), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, sz.x)
		_text("rientro in azione…", Vector2(0, c.y + 14), 20, Color(1, 1, 1, 0.75), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, sz.x)
	_draw_score(sz)
	_draw_feed(sz)
	_draw_map(p)
	if _banner_t > 0.0:
		var al := clampf(_banner_t, 0.0, 1.0)
		_text("SERIE: " + _banner, Vector2(0, sz.y * 0.28), 40, Color(1, 0.85, 0.3, al), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, sz.x)
	if Input.is_physical_key_pressed(KEY_TAB) or _end_winner != -2:
		_draw_board(sz)


func _draw_score(sz: Vector2) -> void:
	var cx := sz.x * 0.5
	var t := int(ceil(game.time_left))
	draw_rect(Rect2(cx - 190, 18, 380, 54), Color(0, 0, 0, 0.45))
	_text(game.TEAM_NAMES[0], Vector2(cx - 180, 52), 18, FRIEND)
	_text(game.TEAM_NAMES[1], Vector2(cx + 100, 52), 18, FOE, HORIZONTAL_ALIGNMENT_RIGHT, FONT_UI, 80)
	_text("%d" % game.scores[0], Vector2(cx - 100, 58), 34, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT, FONT_MONO, 50)
	_text("%d" % game.scores[1], Vector2(cx + 50, 58), 34, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT, FONT_MONO)
	_text("%d:%02d" % [t / 60, t % 60], Vector2(cx - 50, 50), 22, Color(1, 1, 1, 0.85), HORIZONTAL_ALIGNMENT_CENTER, FONT_MONO, 100)
	_text("primi a %d" % game.SCORE_LIMIT, Vector2(cx - 50, 68), 12, Color(1, 1, 1, 0.5), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, 100)


func _draw_feed(sz: Vector2) -> void:
	var y := 40.0
	for f: Array in _feed:
		var al := clampf(float(f[2]), 0.0, 1.0)
		_text(str(f[0]), Vector2(sz.x - 640, y), 17, Color(1, 0.85, 0.35, al) if f[1] else Color(1, 1, 1, al * 0.9), HORIZONTAL_ALIGNMENT_RIGHT, FONT_UI, 600)
		y += 26


func _draw_map(p: CharacterBody3D) -> void:
	var o := Vector2(40 + MAP_R, 40 + MAP_R)
	draw_circle(o, MAP_R + 4, Color(0, 0, 0, 0.55))
	var pp := Vector2(p.global_position.x, p.global_position.z)
	var yaw: float = p.rotation.y
	var to_map := func(w: Vector2) -> Vector2:
		var d := (w - pp) * MAP_SCALE
		return d.rotated(yaw)
	for i in range(0, _segs.size(), 2):
		var a: Vector2 = to_map.call(_segs[i])
		var b: Vector2 = to_map.call(_segs[i + 1])
		if a.length() > MAP_R and b.length() > MAP_R:
			continue
		a = a.limit_length(MAP_R)
		b = b.limit_length(MAP_R)
		draw_line(o + a, o + b, Color(0.8, 0.8, 0.75, 0.35), 2.0)
	var now: float = game.time_left
	for f in game.fighters():
		if f == p or not f.alive:
			continue
		var friend: bool = f.team == p.team
		var shot: float = f.get_meta("last_shot", -100.0)
		if not friend and game.uav_t <= 0.0 and not ((shot - now) < 1.6 and (shot - now) >= 0.0):
			continue
		var m: Vector2 = to_map.call(Vector2(f.global_position.x, f.global_position.z))
		if m.length() > MAP_R:
			continue
		draw_circle(o + m, 4.5, FRIEND if friend else FOE)
	# player arrow
	draw_colored_polygon(PackedVector2Array([o + Vector2(0, -9), o + Vector2(6, 7), o + Vector2(-6, 7)]), Color(1, 0.9, 0.35))
	if game.uav_t > 0.0:
		_text("DRONE %d" % int(game.uav_t), o + Vector2(-MAP_R, MAP_R + 26), 15, Color(1, 0.85, 0.3))
	_text("N", o + Vector2(0, -MAP_R + 14).rotated(yaw) + Vector2(-5, 5), 14, Color(1, 1, 1, 0.6))


func _draw_board(sz: Vector2) -> void:
	var w := 760.0
	var x := (sz.x - w) * 0.5
	var y := sz.y * 0.18
	draw_rect(Rect2(x, y - 50, w, 620), Color(0, 0, 0, 0.72))
	if _end_winner != -2:
		var msg := "PAREGGIO" if _end_winner == -1 else ("VITTORIA" if _end_winner == 0 else "SCONFITTA")
		_text(msg, Vector2(x, y - 8), 40, Color(1, 0.85, 0.3), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, w)
		_text("Invio: nuova partita   ·   Esc: menu", Vector2(x, y + 560), 16, Color(1, 1, 1, 0.7), HORIZONTAL_ALIGNMENT_CENTER, FONT_UI, w)
	y += 30
	for t in 2:
		var list: Array = game.team_of(t)
		list.sort_custom(func(a: Node, b: Node) -> bool: return a.score > b.score)
		_text("%s   %d" % [game.TEAM_NAMES[t], game.scores[t]], Vector2(x + 20, y), 20, FRIEND if t == 0 else FOE)
		_text("U     M     PUNTI", Vector2(x + 460, y), 15, Color(1, 1, 1, 0.6), HORIZONTAL_ALIGNMENT_LEFT, FONT_MONO)
		y += 28
		for f in list:
			var col := Color(1, 0.9, 0.4) if f == game.player else Color(1, 1, 1, 0.9)
			_text(f.display_name, Vector2(x + 30, y), 17, col)
			_text("%-5d %-5d %d" % [f.kills, f.deaths, f.score], Vector2(x + 460, y), 17, col, HORIZONTAL_ALIGNMENT_LEFT, FONT_MONO)
			y += 24
		y += 20
