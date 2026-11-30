extends Node
## Multiplayer for Fronte Berico (Godot high-level multiplayer over WebSocket: the homelab
## publishes only HTTP(S) through the Cloudflare tunnel, so ws:// locally, wss:// in prod).
##
## Server (headless, authoritative for health, kills, respawns, scores, bots, grenades):
##   runs the match with 12 bots; a joining human takes a bot's place in the smaller team and
##   gets back to a bot when leaving.
## Client: owns its own movement (sends its state at 30 Hz) and detects its own hits (asks
##   the server, which checks and applies them); everyone else is a puppet (soldier.gd with
##   puppet = true) following the server's snapshots at 20 Hz.
##
## Lives at /root/Main/Net on both sides (RPC paths must match); `game` is the match.

signal welcomed(info: Dictionary)
signal failed(reason: String)

const PORT := 8090
const BUFFER := 1 << 20            ## per-peer WebSocket buffers (snapshots of 12 fighters at 20 Hz)
const HANDSHAKE := 15.0            ## s: TLS through Cloudflare's tunnel can take a while
const VERSION := 1
const STATE_HZ := 20.0
const CLIENT_HZ := 30.0
## flags
const F_CROUCH := 1
const F_SPRINT := 2
const F_ADS := 4
const F_RELOAD := 8
const F_ALIVE := 16

var game: Node                     ## match.gd once built
var is_server := false
var my_id := ""                    ## client: "p<peer>"
var _peer_names := {}              ## server: peer id -> name
var _pending := {}                 ## server: peer id -> hello data waiting for the match
var _send_t := 0.0
var _queued: Array = []            ## client: roster / kill / respawn events received while loading


# --------------------------------------------------------------------------------------
# Setup
# --------------------------------------------------------------------------------------

func host(port: int) -> int:
	var p := WebSocketMultiplayerPeer.new()
	p.inbound_buffer_size = BUFFER
	p.outbound_buffer_size = BUFFER
	p.handshake_timeout = HANDSHAKE
	var err := p.create_server(port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = p
	is_server = true
	multiplayer.peer_connected.connect(func(id: int) -> void: print("net: peer %d connected" % id))
	multiplayer.peer_disconnected.connect(_on_peer_gone)
	print("net: server on port %d" % port)
	return OK


func join(url: String) -> int:
	var p := WebSocketMultiplayerPeer.new()
	p.inbound_buffer_size = BUFFER
	p.outbound_buffer_size = BUFFER
	p.handshake_timeout = HANDSHAKE
	var err := p.create_client(url)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = p
	multiplayer.connected_to_server.connect(func() -> void:
		my_id = "p%d" % multiplayer.get_unique_id())
	multiplayer.connection_failed.connect(func() -> void: failed.emit("Connessione non riuscita"))
	multiplayer.server_disconnected.connect(func() -> void: failed.emit("Server disconnesso"))
	return OK


func say_hello(player_name: String, primary: String) -> void:
	hello.rpc_id(1, player_name, primary, VERSION)


func leave() -> void:
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null


static func pack_flags(crouch: bool, sprint: bool, ads: bool, reload: bool, alive: bool) -> int:
	return (F_CROUCH if crouch else 0) | (F_SPRINT if sprint else 0) | (F_ADS if ads else 0) \
		| (F_RELOAD if reload else 0) | (F_ALIVE if alive else 0)


# --------------------------------------------------------------------------------------
# Server side
# --------------------------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func hello(player_name: String, primary: String, version: int) -> void:
	if not is_server:
		return
	var peer := multiplayer.get_remote_sender_id()
	if version != VERSION:
		refused.rpc_id(peer, "Versione diversa dal server: aggiorna il gioco")
		return
	player_name = player_name.strip_edges().left(16)
	if player_name.is_empty():
		player_name = "Recluta %d" % (peer % 1000)
	_peer_names[peer] = player_name
	if game == null or not game.ready_for_players:
		_pending[peer] = [player_name, primary]
		return
	_admit(peer, player_name, primary)


func flush_pending() -> void:
	for peer: int in _pending.keys():
		_admit(peer, _pending[peer][0], _pending[peer][1])
	_pending.clear()


func _admit(peer: int, player_name: String, primary: String) -> void:
	var entry: Dictionary = game.add_human(peer, player_name, primary)
	var info := {"id": entry.id, "team": entry.team, "seed": game.world_seed, "time": game.time_of_day,
		"roster": game.roster(), "scores": game.scores, "time_left": game.time_left, "primary": primary}
	welcome.rpc_id(peer, info)
	for other: int in multiplayer.get_peers():
		if other != peer:
			if str(entry.get("replaced", "")) != "":
				roster_remove.rpc_id(other, str(entry.replaced))
			roster_add.rpc_id(other, entry)
	print("net: %s joined as %s (team %d)" % [player_name, entry.id, entry.team])


func _on_peer_gone(peer: int) -> void:
	_pending.erase(peer)
	_peer_names.erase(peer)
	print("net: peer %d left" % peer)
	if game == null:
		return
	var back: Dictionary = game.remove_human(peer)
	if not back.is_empty():
		roster_remove.rpc("p%d" % peer)
		roster_add.rpc(back)


@rpc("any_peer", "call_remote", "reliable")
func client_ready() -> void:
	if is_server and game:
		game.human_ready(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "unreliable_ordered")
func c_state(pos: Vector3, yaw: float, aim: Vector3, flags: int, weapon: String) -> void:
	if is_server and game:
		game.human_state(multiplayer.get_remote_sender_id(), pos, yaw, aim, flags, weapon)


@rpc("any_peer", "call_remote", "reliable")
func req_hit(victim_id: String, dmg: float, head: bool, weapon: String) -> void:
	if is_server and game:
		game.human_hit(multiplayer.get_remote_sender_id(), victim_id, dmg, head, weapon)


@rpc("any_peer", "call_remote", "unreliable")
func req_shot(origin: Vector3, end: Vector3, normal: Vector3, flesh: bool, weapon: String) -> void:
	if not is_server or game == null:
		return
	var peer := multiplayer.get_remote_sender_id()
	game.human_shot(peer, origin, end)
	for other: int in multiplayer.get_peers():
		if other != peer:
			fx_shot.rpc_id(other, "p%d" % peer, origin, end, normal, flesh, weapon)


@rpc("any_peer", "call_remote", "reliable")
func req_grenade(pos: Vector3, vel: Vector3) -> void:
	if is_server and game:
		game.human_grenade(multiplayer.get_remote_sender_id(), pos, vel)


## Server tick: snapshots of every fighter to every client.
func _physics_process(delta: float) -> void:
	if game == null or multiplayer.multiplayer_peer == null:
		return
	_send_t -= delta
	if is_server:
		if _send_t <= 0.0 and not multiplayer.get_peers().is_empty():
			_send_t = 1.0 / STATE_HZ
			s_state.rpc(game.snapshot(), game.time_left, game.scores)
	elif game.player and game.running_net:
		if _send_t <= 0.0:
			_send_t = 1.0 / CLIENT_HZ
			var p: Node3D = game.player
			c_state.rpc_id(1, p.global_position, p.rotation.y, -p.cam.global_basis.z,
				pack_flags(p.crouching, p.sprinting, p.ads > 0.5, p.reloading > 0.0, p.alive), p.weapon_id())


# --------------------------------------------------------------------------------------
# Client side
# --------------------------------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func refused(reason: String) -> void:
	failed.emit(reason)


@rpc("authority", "call_remote", "reliable")
func welcome(info: Dictionary) -> void:
	my_id = str(info.id)
	welcomed.emit(info)


@rpc("authority", "call_remote", "reliable")
func roster_add(entry: Dictionary) -> void:
	if game:
		game.net_roster_add(entry)
	else:
		_queued.append(["net_roster_add", [entry]])


@rpc("authority", "call_remote", "reliable")
func roster_remove(id: String) -> void:
	if game:
		game.net_roster_remove(id)
	else:
		_queued.append(["net_roster_remove", [id]])


@rpc("authority", "call_remote", "unreliable_ordered")
func s_state(data: Array, time_left: float, scores: Array) -> void:
	if game:
		game.net_state(data, time_left, scores)


@rpc("authority", "call_remote", "unreliable")
func fx_shot(shooter_id: String, origin: Vector3, end: Vector3, normal: Vector3, flesh: bool, weapon: String) -> void:
	if game:
		game.net_fx_shot(shooter_id, origin, end, normal, flesh, weapon)


@rpc("authority", "call_remote", "reliable")
func you_hit(health: float, from_pos: Vector3) -> void:
	if game and game.player:
		game.player.net_damage(health, from_pos)


@rpc("authority", "call_remote", "reliable")
func kill_event(ev: Dictionary) -> void:
	if game:
		game.net_kill(ev)
	else:
		_queued.append(["net_kill", [ev]])


@rpc("authority", "call_remote", "reliable")
func respawn(id: String, pos: Vector3, facing: Vector3) -> void:
	if game:
		game.net_respawn(id, pos, facing)
	else:
		_queued.append(["net_respawn", [id, pos, facing]])


## Client: the match finished loading; replay what arrived meanwhile.
func attach(g: Node) -> void:
	game = g
	for q: Array in _queued:
		g.callv(q[0], q[1])
	_queued.clear()


@rpc("authority", "call_remote", "reliable")
func grenade_fx(pos: Vector3, vel: Vector3) -> void:
	if game:
		game.throw_grenade(null, pos, vel, true)


@rpc("authority", "call_remote", "reliable")
func explosion_fx(pos: Vector3) -> void:
	if game:
		game.explosion_visual(pos)


@rpc("authority", "call_remote", "reliable")
func streak(team: int, kind: String, uav_time: float, owner_id: String) -> void:
	if game:
		game.net_streak(team, kind, uav_time, owner_id)


@rpc("authority", "call_remote", "reliable")
func match_end(winner: int) -> void:
	if game:
		game.net_end(winner)


@rpc("authority", "call_remote", "reliable")
func match_restart() -> void:
	if game:
		game.net_restart()
