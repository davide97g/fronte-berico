extends Node3D
## One match of Fronte Berico: Team Deathmatch in the centro storico of Vicenza.
## LEONI (player's team, west, from Piazza Duomo) vs CORVI (east, from Contrà Santa Corona).
## First team to SCORE_LIMIT kills or best score when the clock runs out.
##
## Owns the shared combat services the fighters call: fighters(), los(), fire(), grenades,
## on_kill(), spawn points, hot spots for the bots, killstreaks (UAV, mortar barrage).
##
## mode: "offline" (single player), "server" (headless, authoritative, bots fill the teams,
## humans are puppets driven by their clients), "client" (local player + puppets for
## everyone else, combat outcomes from the server). Network glue: net.gd.

signal loading(fraction: float, label: String)
signal killfeed(text: String, mine: bool)
signal ended(winner: int)
signal notify(text: String)
signal restarted

const OpenWorld := preload("res://scripts/world/open_world.gd")
const Landmarks := preload("res://scripts/world/landmarks.gd")
const Env := preload("res://scripts/core/vicenza_env.gd")
const Nav := preload("res://scripts/fps/nav.gd")
const Soldier := preload("res://scripts/fps/soldier.gd")
const Player := preload("res://scripts/fps/fps_player.gd")
const Fx := preload("res://scripts/fps/fx.gd")
const FacadeDetail := preload("res://scripts/fps/facade_detail.gd")
const Cover := preload("res://scripts/fps/cover.gd")
const Weapons := preload("res://scripts/fps/weapons.gd")
const Net := preload("res://scripts/fps/net.gd")

const SCORE_LIMIT := 50
const TIME_LIMIT := 600.0
const TEAM_SIZE := 6
const TEAM_NAMES := ["LEONI", "CORVI"]
const SIDE := [Vector3(-95, 0, 45), Vector3(95, 0, -85)]     ## spawn sides (Duomo / Santa Corona)
const NAMES := ["Bepi", "Toni", "Nane", "Gigio", "Marco", "Ivo", "Rino", "Dario", "Ugo", "Sandro", "Piero",
	"Luca", "Ale", "Teo", "Bruno", "Gianni", "Mirko", "Fabio", "Elia", "Nico", "Sara", "Giada", "Marta", "Irene"]

var arena := Rect2(-210, -190, 400, 330)
var ow: Node3D
var env: WorldEnvironment
var nav: Nav
var fx: Node3D
var player: CharacterBody3D
var bots: Array = []
var scores := [0, 0]
var time_left := TIME_LIMIT
var running := false
var uav_t := 0.0                 ## > 0: enemies shown on the minimap
var spectator: Camera3D
var _fighters: Array = []
var _hot: Array = []             ## [pos, t] recent gunfire
var _rng := RandomNumberGenerator.new()
var _args := {}
var _respawn: Array = []         ## [fighter, t]
var _grenades: Array = []        ## [RigidBody3D, fuse, thrower]
var _mortar: Array = []          ## [pos, t, owner]
var _quit_after := -1.0
var _stats_t := 0.0
var shots := [0, 0]
var hits := [0, 0]
var mode := "offline"
var net: Node
var world_seed := 7
var time_of_day := "giorno"
var ready_for_players := false
var running_net := false          ## client: welcomed and spawned
var my_id := ""
var by_id := {}                   ## net id -> fighter
var _bot_seq := 0
var _restart_t := -1.0


func setup(args: Dictionary) -> void:
	_args = args
	mode = str(args.get("mode", "offline"))
	world_seed = int(args.get("seed", 7))
	time_of_day = str(args.get("time", "giorno"))
	_rng.randomize()
	if args.has("seed"):
		_rng.seed = int(args.seed)
	_quit_after = float(args.get("quit_after", -1.0))
	env = Env.new()
	add_child(env)
	ow = OpenWorld.new()
	ow.name = "World"
	add_child(ow)
	ow.loading.connect(func(f: float, l: String) -> void: loading.emit(f * 0.8, l))
	await ow.build(Vector3.ZERO)
	env.world = ow.world
	env.set_time(time_of_day)
	env.set_quality(2)
	_tune_env()
	loading.emit(0.82, "Monumenti")
	var lm := Landmarks.new()
	lm.name = "Landmarks"
	add_child(lm)
	lm.build(ow.world, PackedVector3Array([Vector3.ZERO]))
	_walls()
	fx = Fx.new()
	fx.name = "Fx"
	add_child(fx)
	loading.emit(0.84, "Facciate")
	var fd := FacadeDetail.new()
	fd.name = "Facades"
	add_child(fd)
	fd.build(ow.world, arena.grow(70))
	for i in 2:
		await get_tree().physics_frame
	loading.emit(0.86, "Barricate")
	var cv := Cover.new()
	cv.name = "Cover"
	add_child(cv)
	cv.build(ow.world, arena, get_world_3d().direct_space_state, world_seed)
	loading.emit(0.88, "Ricognizione strade")
	for i in 3:
		await get_tree().physics_frame
	if mode != "client":
		nav = Nav.new()
		nav.build(ow.world, arena, get_world_3d().direct_space_state)
	loading.emit(0.92, "Schieramento")
	if mode == "client":
		_setup_client(args)
		loading.emit(1.0, "Pronti")
		running = true
		return
	var bots_only: bool = args.get("bots_only", false) or mode == "server"
	if not bots_only:
		player = Player.new()
		player.name = "Player"
		player.game = self
		player.team = 0
		player.set_loadout(str(args.get("primary", "ariete")))
		add_child(player)
		_fighters.append(player)
	var names := NAMES.duplicate()
	names.shuffle()
	for t in 2:
		var n := TEAM_SIZE - (1 if t == 0 and not bots_only else 0)
		for i in n:
			var s := Soldier.new()
			s.game = self
			s.team = t
			s.display_name = names.pop_back()
			s.weapon = ["ariete", "ariete", "lince", "ariete", "falco", "lince"][i % 6]
			s.skill = clampf(float(args.get("skill", 0.5)) + _rng.randf_range(-0.2, 0.2), 0.05, 1.0)
			s.name = "Bot_%d_%d" % [t, i]
			s.net_id = "b%d" % _bot_seq
			_bot_seq += 1
			add_child(s)
			bots.append(s)
			_fighters.append(s)
			by_id[s.net_id] = s
	for f in _fighters:
		var sp := spawn_point(f.team, true)
		f.spawn(sp[0], sp[1])
	if player:
		ow.focus = player
		player.cam.make_current()
		env.set_follow(player.cam)
	elif mode == "server":
		ow.focus = self
	else:
		spectator = Camera3D.new()
		spectator.fov = 60
		add_child(spectator)
		spectator.position = Vector3(-120, 90, 160)
		spectator.look_at(Vector3(0, 0, -20))
		spectator.make_current()
		ow.focus = spectator
		env.set_follow(spectator)
	loading.emit(1.0, "Pronti")
	running = true


func _tune_env() -> void:
	var e := env.environment
	e.ssao_enabled = true
	e.ssao_radius = 1.6
	e.ssao_intensity = 2.2
	e.ssil_enabled = false            # half-res SSIL shimmers while moving
	e.volumetric_fog_enabled = false  # same with the reprojected fog: plain depth fog instead
	e.fog_enabled = true
	e.fog_light_color = Color(0.72, 0.76, 0.82)
	e.fog_density = 0.0016
	e.fog_aerial_perspective = 0.4
	e.glow_enabled = true
	e.glow_intensity = 0.4
	e.glow_bloom = 0.05
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.adjustment_enabled = true
	e.adjustment_contrast = 1.08
	e.adjustment_saturation = 0.92
	for n in env.find_children("*", "DirectionalLight3D", true, false):
		var l := n as DirectionalLight3D
		l.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		l.directional_shadow_max_distance = 220.0
		l.shadow_blur = 1.0
		l.directional_shadow_blend_splits = true


func _walls() -> void:
	var body := StaticBody3D.new()
	body.name = "ArenaWalls"
	add_child(body)
	var c := arena.get_center()
	for side in 4:
		var cs := CollisionShape3D.new()
		var b := BoxShape3D.new()
		var horiz := side < 2
		b.size = Vector3(arena.size.x + 4 if horiz else 2, 60, 2 if horiz else arena.size.y + 4)
		cs.shape = b
		var z := arena.position.y - 1 if side == 0 else arena.end.y + 1
		var x := arena.position.x - 1 if side == 2 else arena.end.x + 1
		cs.position = Vector3(c.x, 20, z) if horiz else Vector3(x, 20, c.y)
		body.add_child(cs)


func fighters() -> Array:
	return _fighters


func team_of(t: int) -> Array:
	return _fighters.filter(func(f: Node) -> bool: return f.team == t)


func los(a: Vector3, b: Vector3, exclude: Array) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


# --------------------------------------------------------------------------------------
# Shooting
# --------------------------------------------------------------------------------------

func fire(shooter: Node3D, origin: Vector3, dir: Vector3, weapon: String, muzzle: Node3D) -> void:
	var d: Dictionary = Weapons.DEFS[weapon]
	var to := origin + dir * 650.0
	var q := PhysicsRayQueryParameters3D.create(origin, to, 1 | 2)
	q.exclude = [shooter.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var end := to
	var mine: bool = shooter == player
	shooter.set_meta("last_shot", time_left)
	shots[shooter.team] += 1
	if not hit.is_empty():
		end = hit.position
		var col: Object = hit.collider
		if col != null and col.has_method("take_damage") and col.get("alive"):
			var victim := col as Node3D
			var rel_y: float = end.y - victim.global_position.y
			var head: bool = rel_y > float(victim.head_height()) - 0.12
			var friendly: bool = victim.team == shooter.team
			if not friendly:
				hits[shooter.team] += 1
				var dmg := Weapons.damage(d, origin.distance_to(end), head)
				if mode == "client":
					net.req_hit.rpc_id(1, str(victim.get("net_id")), dmg, head, weapon)
					Sfx.play("hit_head" if head else "hit", -2.0 if head else -6.0)
					notify.emit("hit_head" if head else "hit")
				else:
					var killed: bool = victim.take_damage(dmg, shooter, head, weapon)
					if mine:
						Sfx.play("hit_head" if head else "hit", -2.0 if head else -6.0)
						notify.emit("hit_kill" if killed else ("hit_head" if head else "hit"))
			fx.impact(end, hit.normal, true, false)
		else:
			fx.impact(end, hit.normal, false, true)
			if not mine and randf() < 0.3:
				Sfx.play_at("impact", end, -10.0)
	var n_hit: Vector3 = hit.normal if not hit.is_empty() else Vector3.UP
	var flesh: bool = not hit.is_empty() and hit.collider != null and (hit.collider as Object).has_method("take_damage")
	if mode == "client" and mine:
		net.req_shot.rpc_id(1, origin, end, n_hit, flesh, weapon)
	elif mode == "server":
		net.fx_shot.rpc(str(shooter.get("net_id")), origin, end, n_hit, flesh, weapon)
	# tracer from the muzzle (every shot for bots, 1 in 3 for the player)
	var from := muzzle.global_position if muzzle and is_instance_valid(muzzle) else origin
	if mine and muzzle:
		# the viewmodel muzzle lives in the overlay camera's frame: map it to the world camera
		from = player.cam.global_transform * (player.vm_cam.global_transform.affine_inverse() * muzzle.global_position)
	if not mine or randf() < 0.35:
		fx.tracer(from, end)
	if muzzle and is_instance_valid(muzzle):
		fx.muzzle_flash(muzzle, 1.6 if d.kind == "sniper" else 1.0)
	if mine:
		Sfx.play(str(d.sound), -3.0)
	else:
		var dist := origin.distance_to(player.global_position) if player else 50.0
		Sfx.play_at(str(d.sound) if dist < 120.0 else "shot_far", origin, 2.0)
		# near miss
		if player and player.alive:
			var p: Vector3 = player.eye()
			var t := clampf((p - origin).dot(dir), 0.0, origin.distance_to(end))
			if (origin + dir * t).distance_to(p) < 1.8 and t > 4.0:
				Sfx.play_at("whiz", origin + dir * t, -4.0)
	_hot.append([origin, 0.0])
	if _hot.size() > 30:
		_hot.pop_front()
	for b in bots:
		if b != shooter and b.team != shooter.team:
			b.hear(origin)


func throw_grenade(thrower: Node3D, pos: Vector3, vel: Vector3, visual := false) -> void:
	if mode == "client" and not visual:
		net.req_grenade.rpc_id(1, pos, vel)
		return
	if mode == "server":
		net.grenade_fx.rpc(pos, vel)
	var g := RigidBody3D.new()
	g.collision_layer = 4
	g.collision_mask = 1
	g.mass = 0.4
	g.continuous_cd = true
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.06
	cs.shape = sh
	g.add_child(cs)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.06
	sm.height = 0.13
	mi.mesh = sm
	mi.material_override = Weapons.mat("olive")
	g.add_child(mi)
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.35
	pm.friction = 0.8
	g.physics_material_override = pm
	add_child(g)
	g.global_position = pos
	g.linear_velocity = vel
	g.angular_velocity = Vector3(randf(), randf(), randf()) * 8.0
	if visual:
		get_tree().create_timer(2.6).timeout.connect(g.queue_free)
		return
	_grenades.append([g, 2.6, thrower])


func explosion_visual(pos: Vector3) -> void:
	fx.explosion(pos)
	Sfx.play_at("boom", pos, 10.0)
	if player and player.alive:
		var d2: float = player.global_position.distance_to(pos)
		if d2 < 30.0:
			player.hurt_t = maxf(player.hurt_t, 0.4 * (1.0 - d2 / 30.0))


func explode(pos: Vector3, owner_: Node3D, radius := 7.5, max_dmg := 150.0, weapon := "granata") -> void:
	fx.explosion(pos)
	Sfx.play_at("boom", pos, 10.0)
	if mode == "server":
		net.explosion_fx.rpc(pos)
	for f in _fighters:
		if not f.alive:
			continue
		var d: float = f.chest().distance_to(pos)
		if d > radius:
			continue
		if not los(pos + Vector3(0, 0.4, 0), f.chest(), []):
			continue
		if owner_ and is_instance_valid(owner_) and f.team == owner_.team and f != owner_:
			continue
		var dmg := max_dmg * pow(1.0 - d / radius, 1.3)
		f.take_damage(dmg, owner_, false, weapon)
	if player and player.alive:
		var d2: float = player.global_position.distance_to(pos)
		if d2 < 30.0:
			player.hurt_t = maxf(player.hurt_t, 0.4 * (1.0 - d2 / 30.0))
	_hot.append([pos, 0.0])


# --------------------------------------------------------------------------------------
# Kills, respawn, streaks
# --------------------------------------------------------------------------------------

func on_kill(killer: Node, victim: Node, head: bool, weapon: String) -> void:
	var kname: String = killer.display_name if killer and is_instance_valid(killer) else "?"
	var wname: String = Weapons.DEFS[weapon].name if Weapons.DEFS.has(weapon) else weapon.to_upper()
	if killer and is_instance_valid(killer) and killer != victim:
		killer.kills += 1
		killer.score += 100 + (50 if head else 0)
		scores[killer.team] += 1
		if killer == player:
			player.streak += 1
			Sfx.play("kill", -3.0)
			_check_streak(player)
		elif mode == "server" and killer.get("human"):
			killer.streak += 1
			_check_streak(killer)
	victim.set("streak", 0)
	killfeed.emit("%s  [%s%s]  %s" % [kname, wname, " ✚" if head else "", victim.display_name],
		killer == player or victim == player)
	if mode == "server":
		var k_ok: bool = killer != null and is_instance_valid(killer) and killer.get("net_id") != null
		net.kill_event.rpc({"killer": str(killer.net_id) if k_ok else "", "victim": str(victim.net_id), "head": head,
			"weapon": weapon, "k_kills": killer.kills if k_ok else 0, "k_score": killer.score if k_ok else 0,
			"v_deaths": victim.deaths, "scores": scores})
	_respawn.append([victim, 4.0 if (victim == player or victim.get("human")) else 3.0])
	if scores[0] >= SCORE_LIMIT or scores[1] >= SCORE_LIMIT:
		_end()


func _check_streak(k: Node3D) -> void:
	var names := {3: "DRONE RICOGNIZIONE", 5: "MORTAI", 8: "BOMBARDAMENTO"}
	if not names.has(k.streak):
		return
	if mode == "server":
		net.streak.rpc(k.team, str(names[k.streak]), 30.0 if k.streak == 3 else 0.0, str(k.net_id))
	else:
		notify.emit("streak:" + str(names[k.streak]))
		Sfx.play("streak", -2.0)
	var foe := 1 - int(k.team)
	match k.streak:
		3:
			if mode != "server":
				uav_t = 30.0
		5:
			var enemies := team_of(foe).filter(func(f: Node) -> bool: return f.alive)
			for i in 8:
				var c: Vector3 = enemies[i % enemies.size()].global_position if not enemies.is_empty() else Vector3.ZERO
				var p := c + Vector3(_rng.randf_range(-9, 9), 0, _rng.randf_range(-9, 9))
				p.y = ow.height(p.x, p.z)
				_mortar.append([p, 1.5 + i * 0.45, k])
		8:
			for i in 18:
				var n := nav.pts[nav.random_node(_rng)]
				var p := n
				var enemies := team_of(foe).filter(func(f: Node) -> bool: return f.alive)
				if i % 2 == 0 and not enemies.is_empty():
					p = enemies[i % enemies.size()].global_position
				_mortar.append([p, 2.0 + i * 0.3, k])


## [position, facing] for a fighter of team t: a graph node far from enemies, out of their
## sight, on the team's side when possible.
func spawn_point(t: int, initial := false) -> Array:
	var enemies := team_of(1 - t).filter(func(f: Node) -> bool: return f.alive and f.is_inside_tree())
	var best := Vector3.ZERO
	var best_s := -INF
	var side: Vector3 = SIDE[t]
	for _i in 40:
		var id := nav.random_node(_rng)
		var p := nav.pts[id]
		var s := 0.0
		if initial:
			s = -p.distance_to(side) + _rng.randf() * 20.0
		else:
			var dmin := 999.0
			for e in enemies:
				dmin = minf(dmin, p.distance_to(e.global_position))
			s = minf(dmin, 90.0) - p.distance_to(side) * 0.15 + _rng.randf() * 10.0
			if dmin < 25.0:
				s -= 200.0
			for e in enemies:
				if p.distance_to(e.global_position) < 70.0 and los(e.eye(), p + Vector3(0, 1.5, 0), []):
					s -= 80.0
					break
		if s > best_s:
			best_s = s
			best = p
	var facing := (Vector3(0, 0, -30) - best)
	facing.y = 0
	return [best + Vector3(0, 0.1, 0), facing.normalized() if facing.length() > 1 else Vector3.FORWARD]


## Where a bot with nothing to do should head: recent gunfire, else the enemy side, else roam.
func hotspot(t: int, rng: RandomNumberGenerator) -> Vector3:
	var r := rng.randf()
	if _args.has("hunt"):     # tests: bots go straight for the human players
		var hs := team_of(1 - t).filter(func(f: Node) -> bool: return f.alive and f.get("human"))
		if not hs.is_empty():
			return (hs[rng.randi() % hs.size()] as Node3D).global_position
	if r < 0.45 and not _hot.is_empty():
		var h: Array = _hot[rng.randi() % _hot.size()]
		return h[0]
	if r < 0.85:
		var foes := team_of(1 - t).filter(func(f: Node) -> bool: return f.alive)
		if not foes.is_empty():
			var f: Node3D = foes[rng.randi() % foes.size()]
			return f.global_position + Vector3(rng.randf_range(-25, 25), 0, rng.randf_range(-25, 25))
		var s: Vector3 = SIDE[1 - t]
		return s + Vector3(rng.randf_range(-40, 40), 0, rng.randf_range(-40, 40))
	return nav.pts[nav.random_node(rng)]


func _end() -> void:
	if not running:
		return
	running = false
	var w := 0 if scores[0] > scores[1] else (1 if scores[1] > scores[0] else -1)
	print("match over: %s %d - %d %s" % [TEAM_NAMES[0], scores[0], scores[1], TEAM_NAMES[1]])
	_print_stats()
	ended.emit(w)
	if mode == "server":
		net.match_end.rpc(w)
		_restart_t = 15.0


func _print_stats() -> void:
	print("  shots %s hits %s" % [shots, hits])
	for f in _fighters:
		print("  %-8s team %d  K %2d  D %2d  score %d  pos %s" % [f.display_name, f.team, f.kills, f.deaths, f.score, f.global_position.round()])


func _process(delta: float) -> void:
	# --bots-only --follow N: spectator over the shoulder of bot N (watch / capture the AI)
	if spectator and _args.has("follow"):
		var b: Node3D = bots[int(_args.follow) % bots.size()]
		var back := b.global_basis.z
		var want := b.global_position + back * 2.6 + b.global_basis.x * 0.9 + Vector3(0, 1.9, 0)
		spectator.global_position = spectator.global_position.lerp(want, minf(1.0, delta * 5.0))
		spectator.look_at(b.global_position + Vector3(0, 1.4, 0) - back * 6.0)


func _physics_process(delta: float) -> void:
	if _restart_t > 0.0:
		_restart_t -= delta
		if _restart_t <= 0.0:
			_server_restart()
	if not running:
		return
	if OS.has_environment("FB_DEBUG") and int(time_left) % 10 == 0 and int(time_left) != int(time_left + delta):
		for f in _fighters:
			if f == player or f.get("human"):
				print("dbg %s %s t=%d pos=%s alive=%s layer=%d seen=%s" % [mode, f.display_name, int(time_left), f.global_position.round(), f.alive, f.collision_layer, f.get("_net_seen")])
				if mode == "server":
					var nb: Node3D = null
					var nd := INF
					for b in bots:
						if b.team != f.team and b.alive and b.global_position.distance_to(f.global_position) < nd:
							nd = b.global_position.distance_to(f.global_position)
							nb = b
					if nb:
						print("   nearest bot %s %.0f m target=%s los=%s path=%d/%d" % [nb.display_name, nd, nb._target, los(nb.eye(), f.chest(), []), nb._pi, nb._path.size()])
	if mode == "client":
		time_left = maxf(0.0, time_left - delta)
		uav_t = maxf(0.0, uav_t - delta)
		return
	time_left -= delta
	if time_left <= 0.0:
		time_left = 0.0
		_end()
		return
	uav_t = maxf(0.0, uav_t - delta)
	for h: Array in _hot:
		h[1] += delta
	_hot = _hot.filter(func(h: Array) -> bool: return h[1] < 20.0)
	for i in range(_respawn.size() - 1, -1, -1):
		var r: Array = _respawn[i]
		r[1] -= delta
		if r[1] <= 0.0:
			var f: Node = r[0]
			_respawn.remove_at(i)
			if not is_instance_valid(f) or not _fighters.has(f):
				continue
			var sp := spawn_point(f.team)
			f.spawn(sp[0], sp[1])
			if mode == "server":
				if f.get("human"):
					f.set_net(sp[0], atan2(-sp[1].x, -sp[1].z), sp[1], 16)
				net.respawn.rpc(str(f.net_id), sp[0], sp[1])
	for i in range(_grenades.size() - 1, -1, -1):
		var g: Array = _grenades[i]
		g[1] -= delta
		if g[1] <= 0.0:
			var body: RigidBody3D = g[0]
			explode(body.global_position, g[2])
			body.queue_free()
			_grenades.remove_at(i)
	for i in range(_mortar.size() - 1, -1, -1):
		var m: Array = _mortar[i]
		m[1] -= delta
		if m[1] <= 0.0:
			explode(m[0], m[2], 9.0, 200.0, "mortaio")
			_mortar.remove_at(i)
	if _quit_after > 0.0:
		_stats_t += delta
		if _stats_t > _quit_after:
			print("quit-after: %s %d - %d %s, %.0f s left" % [TEAM_NAMES[0], scores[0], scores[1], TEAM_NAMES[1], time_left])
			_print_stats()
			get_tree().quit()


# --------------------------------------------------------------------------------------
# Network: server side
# --------------------------------------------------------------------------------------

func _entry(f: Node) -> Dictionary:
	return {"id": str(f.net_id), "name": str(f.display_name), "team": int(f.team), "weapon": _weapon_of(f),
		"human": bool(f.get("human")) or f == player, "kills": int(f.kills), "deaths": int(f.deaths),
		"score": int(f.score), "alive": bool(f.alive), "pos": f.global_position}


func _weapon_of(f: Node) -> String:
	if f == player:
		return player.weapon_id()
	return str(f.weapon)


func roster() -> Array:
	var out: Array = []
	for f in _fighters:
		out.append(_entry(f))
	return out


func _humans(t: int) -> int:
	var n := 0
	for f in _fighters:
		if f.get("human") and f.team == t:
			n += 1
	return n


## A human joins: takes the place of a bot in the team with fewer humans.
func add_human(peer: int, player_name: String, primary: String) -> Dictionary:
	var t := 0 if _humans(0) <= _humans(1) else 1
	var replaced := ""
	var victim: Node = null
	for b in bots:
		if b.team == t and not b.alive:
			victim = b
			break
	if victim == null:
		for b in bots:
			if b.team == t:
				victim = b
				break
	if victim:
		replaced = str(victim.net_id)
		_drop(victim)
	var s := _make_soldier("p%d" % peer, player_name, t, primary if Weapons.DEFS.has(primary) else "ariete", true)
	s.human = true
	s.peer = peer
	s.alive = false
	s.visible = false
	s.collision_layer = 0
	var e := _entry(s)
	e["replaced"] = replaced
	return e


func remove_human(peer: int) -> Dictionary:
	var f: Node = by_id.get("p%d" % peer)
	if f == null:
		return {}
	var t: int = f.team
	_drop(f)
	var s := _make_soldier("b%d" % _bot_seq, NAMES[_rng.randi() % NAMES.size()], t, ["ariete", "lince", "falco"][_rng.randi() % 3], false)
	_bot_seq += 1
	s.skill = clampf(float(_args.get("skill", 0.5)) + _rng.randf_range(-0.2, 0.2), 0.05, 1.0)
	var sp := spawn_point(t)
	s.spawn(sp[0], sp[1])
	return _entry(s)


func _drop(f: Node) -> void:
	_fighters.erase(f)
	bots.erase(f)
	by_id.erase(str(f.net_id))
	for r: Array in _respawn:
		if r[0] == f:
			_respawn.erase(r)
			break
	f.queue_free()


func _make_soldier(id: String, n: String, t: int, weapon: String, puppet_: bool) -> Node3D:
	var s := Soldier.new()
	s.game = self
	s.team = t
	s.display_name = n
	s.weapon = weapon
	s.net_id = id
	s.puppet = puppet_
	s.name = "F_" + id
	add_child(s)
	_fighters.append(s)
	by_id[id] = s
	if not puppet_:
		bots.append(s)
	return s


func human_ready(peer: int) -> void:
	var f: Node = by_id.get("p%d" % peer)
	if f == null:
		return
	var sp := spawn_point(f.team)
	f.spawn(sp[0], sp[1])
	f.set_net(sp[0], atan2(-sp[1].x, -sp[1].z), sp[1], 16)
	net.respawn.rpc(str(f.net_id), sp[0], sp[1])


func human_state(peer: int, pos: Vector3, yaw: float, aim: Vector3, flags: int, _weapon: String) -> void:
	var f: Node = by_id.get("p%d" % peer)
	if f == null or not f.alive:
		return
	if not arena.grow(5).has_point(Vector2(pos.x, pos.z)):
		return
	f.set_net(pos, yaw, aim, flags)


## A client says it hit someone: sanity checks, then the server applies it.
func human_hit(peer: int, victim_id: String, dmg: float, head: bool, weapon: String) -> void:
	var s: Node = by_id.get("p%d" % peer)
	var v: Node = by_id.get(victim_id)
	if s == null or v == null or not s.alive or not v.alive or s.team == v.team or not Weapons.DEFS.has(weapon):
		return
	var d: Dictionary = Weapons.DEFS[weapon]
	dmg = minf(dmg, float(d.dmg) * (float(d.head) if head else 1.0) * 1.05)
	if s.global_position.distance_to(v.global_position) > 480.0:
		return
	hits[s.team] += 1
	v.take_damage(dmg, s, head, weapon)


func human_shot(peer: int, origin: Vector3, _end: Vector3) -> void:
	var s: Node = by_id.get("p%d" % peer)
	if s == null:
		return
	s.set_meta("last_shot", time_left)
	shots[s.team] += 1
	_hot.append([origin, 0.0])
	for b in bots:
		if b.team != s.team:
			b.hear(origin)


func human_grenade(peer: int, pos: Vector3, vel: Vector3) -> void:
	var s: Node = by_id.get("p%d" % peer)
	if s and s.alive:
		throw_grenade(s, pos, vel)


func snapshot() -> Array:
	var out: Array = []
	for f in _fighters:
		var aim: Vector3 = -f.global_basis.z
		var flags := 0
		if f.get("human"):
			aim = f.net_aim
			flags = int(f.net_flags) & ~Net.F_ALIVE
		else:
			if f._target and is_instance_valid(f._target):
				aim = (f._target.chest() - f.eye()).normalized()
			var hv := Vector2(f.velocity.x, f.velocity.z).length()
			flags = Net.pack_flags(f._crouch, f._target == null and hv > 3.0, false, f._reload_t > 0.0, false)
		if f.alive:
			flags |= Net.F_ALIVE
		out.append([str(f.net_id), f.global_position, f.rotation.y, aim, flags])
	return out


func _server_restart() -> void:
	scores = [0, 0]
	time_left = TIME_LIMIT
	shots = [0, 0]
	hits = [0, 0]
	_respawn.clear()
	_mortar.clear()
	for f in _fighters:
		f.kills = 0
		f.deaths = 0
		f.score = 0
		f.streak = 0
		var sp := spawn_point(f.team, true)
		f.spawn(sp[0], sp[1])
		if f.get("human"):
			f.set_net(sp[0], atan2(-sp[1].x, -sp[1].z), sp[1], 16)
		net.respawn.rpc(str(f.net_id), sp[0], sp[1])
	running = true
	net.match_restart.rpc()
	print("match restarted")


# --------------------------------------------------------------------------------------
# Network: client side
# --------------------------------------------------------------------------------------

func _setup_client(args: Dictionary) -> void:
	my_id = str(args.my_id)
	scores = args.get("scores", [0, 0]).duplicate()
	time_left = float(args.get("time_left", TIME_LIMIT))
	for e: Dictionary in args.roster:
		net_roster_add(e)
	ow.focus = player
	player.cam.make_current()
	env.set_follow(player.cam)


func net_roster_add(e: Dictionary) -> void:
	var id := str(e.id)
	if by_id.has(id):
		return
	if id == my_id:
		player = Player.new()
		player.name = "Player"
		player.game = self
		player.team = int(e.team)
		player.display_name = str(e.name)
		player.set("net_id", id)
		player.set_loadout(str(_args.get("primary", e.weapon)))
		add_child(player)
		_fighters.append(player)
		by_id[id] = player
		var side: Vector3 = SIDE[player.team]
		player.spawn(Vector3(side.x, ow.height(side.x, side.z) + 0.2, side.z), Vector3.FORWARD)
		return
	var s := _make_soldier(id, str(e.name), int(e.team), str(e.weapon), true)
	s.human = bool(e.human)
	s.kills = int(e.get("kills", 0))
	s.deaths = int(e.get("deaths", 0))
	s.score = int(e.get("score", 0))
	var pos: Vector3 = e.get("pos", Vector3.ZERO)
	s.global_position = pos
	if not bool(e.get("alive", true)):
		s.alive = false
		s.visible = false
		s.collision_layer = 0


func net_roster_remove(id: String) -> void:
	var f: Node = by_id.get(id)
	if f and f != player:
		_drop(f)


func net_state(data: Array, t_left: float, sc: Array) -> void:
	time_left = t_left
	scores = sc
	for row: Array in data:
		var id: String = row[0]
		if id == my_id:
			continue
		var f: Node = by_id.get(id)
		if f == null:
			continue
		var flags: int = row[4]
		f.set_net(row[1], row[2], row[3], flags)
		f.net_set_alive((flags & Net.F_ALIVE) != 0)


func net_fx_shot(shooter_id: String, origin: Vector3, end: Vector3, normal: Vector3, flesh: bool, weapon: String) -> void:
	var f: Node = by_id.get(shooter_id)
	var d: Dictionary = Weapons.DEFS.get(weapon, Weapons.DEFS.ariete)
	var muzzle: Node3D = null
	if f and f.get("gun"):
		muzzle = f.gun.get_node_or_null("Muzzle")
		f.set_meta("last_shot", time_left)
		if f.body:
			f.body.speed = f.body.speed
	var from := muzzle.global_position if muzzle else origin
	fx.tracer(from, end)
	if muzzle:
		fx.muzzle_flash(muzzle, 1.6 if d.kind == "sniper" else 1.0)
	fx.impact(end, normal, flesh, not flesh)
	var dist := origin.distance_to(player.global_position) if player else 50.0
	Sfx.play_at(str(d.sound) if dist < 120.0 else "shot_far", origin, 2.0)
	if player and player.alive:
		var dir := (end - origin).normalized()
		var p: Vector3 = player.eye()
		var t := clampf((p - origin).dot(dir), 0.0, origin.distance_to(end))
		if (origin + dir * t).distance_to(p) < 1.8 and t > 4.0:
			Sfx.play_at("whiz", origin + dir * t, -4.0)


func net_kill(ev: Dictionary) -> void:
	var k: Node = by_id.get(str(ev.killer))
	var v: Node = by_id.get(str(ev.victim))
	scores = ev.scores
	if k:
		k.kills = int(ev.k_kills)
		k.score = int(ev.k_score)
	if v:
		v.deaths = int(ev.v_deaths)
	var wname: String = Weapons.DEFS[ev.weapon].name if Weapons.DEFS.has(ev.weapon) else str(ev.weapon).to_upper()
	killfeed.emit("%s  [%s%s]  %s" % [k.display_name if k else "?", wname, " ✚" if ev.head else "", v.display_name if v else "?"],
		k == player or v == player)
	if k == player and v != player:
		player.streak += 1
		Sfx.play("kill", -3.0)
		notify.emit("hit_kill")
	if v == player:
		player.net_die()
	elif v:
		v.net_set_alive(false)


func net_respawn(id: String, pos: Vector3, facing: Vector3) -> void:
	if id == my_id:
		player.spawn(pos, facing)
		running_net = true
		return
	var f: Node = by_id.get(id)
	if f:
		f.global_position = pos
		f.set_net(pos, atan2(-facing.x, -facing.z), facing, 16)
		f.net_set_alive(true)


func net_streak(team: int, kind: String, uav_time: float, owner_id: String) -> void:
	if owner_id == my_id:
		notify.emit("streak:" + kind)
		Sfx.play("streak", -2.0)
	if uav_time > 0.0 and player and team == player.team:
		uav_t = uav_time


func net_end(winner: int) -> void:
	running = false
	ended.emit(winner)


func net_restart() -> void:
	running = true
	scores = [0, 0]
	time_left = TIME_LIMIT
	for f in _fighters:
		f.kills = 0
		f.deaths = 0
		f.score = 0
	if player:
		player.streak = 0
	restarted.emit()
