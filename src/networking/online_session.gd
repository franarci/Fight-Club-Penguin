extends Node

## Browser-first room connection. WebSocket is used only for room discovery and
## WebRTC signaling; game traffic uses WebRTCMultiplayerPeer.

signal state_changed(state: State)
signal room_joined(room_code: String, local_peer_id: int, is_host: bool)
signal room_members_changed(peer_ids: Array)
signal player_roster_changed(roster: Array)
signal character_selection_requested
signal match_start_requested
signal game_peer_connected(peer_id: int)
signal game_peer_disconnected(peer_id: int)
signal game_input_received(peer_id: int, frame: Dictionary)
signal game_snapshot_received(snapshot: Array)
signal connection_failed(reason: String)

enum State { DISCONNECTED, CONNECTING, IN_ROOM, FAILED }
enum Message { JOIN, ID, PEER_CONNECT, PEER_DISCONNECT, OFFER, ANSWER, CANDIDATE, ERROR }

const SIGNALING_URL_SETTING := "online/signaling_url"
const DEFAULT_SIGNALING_URL := "ws://127.0.0.1:9080"
const NATIVE_WEBRTC_EXTENSION_PATH := "res://webrtc/webrtc.gdextension"
const DEFAULT_ICE_SERVERS := [{"urls": ["stun:stun.l.google.com:19302"]}]
const SIGNALING_TIMEOUT_MSEC := 10000
const CHARACTER_KEYS := ["Gunner", "Demolisher", "Scout", "Hunter"]

var state := State.DISCONNECTED
var room_code := ""
var local_peer_id := 0
var is_host := false
var room_members: Array[int] = []
var player_roster: Array[Dictionary] = []
var selection_started := false
var match_started := false

var _signaling := WebSocketPeer.new()
var _old_signaling_state := WebSocketPeer.STATE_CLOSED
var _join_requested_room := ""
var _join_sent := false
var _connect_started_msec := 0
var _rtc_peer: MultiplayerPeer
var _local_signaling_server: Node


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not OS.has_feature("web") and FileAccess.file_exists(NATIVE_WEBRTC_EXTENSION_PATH):
		if not GDExtensionManager.is_extension_loaded(NATIVE_WEBRTC_EXTENSION_PATH):
			var extension_result := GDExtensionManager.load_extension(NATIVE_WEBRTC_EXTENSION_PATH)
			if extension_result != GDExtensionManager.LOAD_STATUS_OK:
				push_warning("Could not load the native WebRTC extension: %s" % extension_result)
	multiplayer.peer_connected.connect(_on_game_peer_connected)
	multiplayer.peer_disconnected.connect(_on_game_peer_disconnected)


func host_room() -> Error:
	return _connect_to_signaling("")


func join_room(code: String) -> Error:
	var normalized_code := code.strip_edges().to_upper()
	if normalized_code.length() != 6:
		return ERR_INVALID_PARAMETER
	return _connect_to_signaling(normalized_code)


func _connect_to_signaling(requested_room: String) -> Error:
	disconnect_from_room()
	var signaling_url := str(ProjectSettings.get_setting(SIGNALING_URL_SETTING, DEFAULT_SIGNALING_URL)).strip_edges()
	if not signaling_url.begins_with("ws://") and not signaling_url.begins_with("wss://"):
		return ERR_INVALID_PARAMETER
	var start_local_server := _start_local_signaling_server_if_needed(signaling_url)
	_join_requested_room = requested_room
	_join_sent = false
	_connect_started_msec = Time.get_ticks_msec()
	_old_signaling_state = WebSocketPeer.STATE_CLOSED
	_set_state(State.CONNECTING)
	if start_local_server:
		call_deferred("_connect_signaling_socket", signaling_url)
		return OK
	return _connect_signaling_socket(signaling_url)


func _connect_signaling_socket(signaling_url: String) -> Error:
	var error := _signaling.connect_to_url(signaling_url)
	if error != OK:
		_fail("No se pudo iniciar la conexión con el servicio de salas (%s)." % error)
		return error
	return OK


func _start_local_signaling_server_if_needed(signaling_url: String) -> bool:
	if OS.has_feature("web"):
		return false
	var port := int(ProjectSettings.get_setting("online/signaling_port", 9080))
	if not _signaling_url_targets_local_machine(signaling_url, port) or is_instance_valid(_local_signaling_server):
		return false
	var server_scene := load("res://src/networking/SignalingServer.tscn") as PackedScene
	if server_scene == null:
		push_error("Could not load the local signaling server scene.")
		return false
	_local_signaling_server = server_scene.instantiate()
	_local_signaling_server.name = "LocalSignalingServer"
	get_tree().root.call_deferred("add_child", _local_signaling_server)
	return true


func _signaling_url_targets_local_machine(signaling_url: String, server_port: int) -> bool:
	var separator := signaling_url.find("://")
	if separator < 0:
		return false
	var scheme := signaling_url.substr(0, separator).to_lower()
	if scheme != "ws":
		return false
	var authority := signaling_url.substr(separator + 3).split("/", false, 1)[0]
	var host := ""
	var url_port := 80
	if authority.begins_with("["):
		var bracket_end := authority.find("]")
		if bracket_end < 0:
			return false
		host = authority.substr(1, bracket_end - 1)
		var port_suffix := authority.substr(bracket_end + 1)
		if not port_suffix.is_empty():
			if not port_suffix.begins_with(":") or not port_suffix.substr(1).is_valid_int():
				return false
			url_port = int(port_suffix.substr(1))
	else:
		var port_separator := authority.rfind(":")
		if port_separator >= 0:
			host = authority.substr(0, port_separator)
			var port_text := authority.substr(port_separator + 1)
			if not port_text.is_valid_int():
				return false
			url_port = int(port_text)
		else:
			host = authority
	if url_port != server_port:
		return false
	if host in ["localhost", "127.0.0.1", "::1"]:
		return true
	return IP.get_local_addresses().has(host)


func disconnect_from_room() -> void:
	if _rtc_peer != null and multiplayer.multiplayer_peer == _rtc_peer:
		multiplayer.multiplayer_peer = null
	if _rtc_peer != null:
		_rtc_peer.close()
	_rtc_peer = null
	_signaling.close()
	_old_signaling_state = WebSocketPeer.STATE_CLOSED
	_join_requested_room = ""
	_join_sent = false
	room_code = ""
	local_peer_id = 0
	is_host = false
	room_members.clear()
	room_members_changed.emit(room_members.duplicate())
	player_roster.clear()
	player_roster_changed.emit([])
	selection_started = false
	match_started = false
	_set_state(State.DISCONNECTED)


func _process(_delta: float) -> void:
	_signaling.poll()
	var ready_state := _signaling.get_ready_state()
	if ready_state == WebSocketPeer.STATE_OPEN and not _join_sent:
		_join_sent = true
		_send_message(Message.JOIN, 1, _join_requested_room)
	while ready_state == WebSocketPeer.STATE_OPEN and _signaling.get_available_packet_count() > 0:
		if not _parse_signaling_message(_signaling.get_packet().get_string_from_utf8()):
			if state != State.FAILED:
				_fail("El servicio de salas envió un mensaje inválido.")
			return
	if state == State.CONNECTING and not _join_sent and Time.get_ticks_msec() - _connect_started_msec > SIGNALING_TIMEOUT_MSEC:
		_fail("El servicio de salas no respondió a tiempo.")
		return
	if ready_state == WebSocketPeer.STATE_CLOSED and _old_signaling_state != WebSocketPeer.STATE_CLOSED:
		if state != State.DISCONNECTED and state != State.FAILED:
			_fail("Se perdió la conexión con el servicio de salas.")
	_old_signaling_state = ready_state


func _parse_signaling_message(packet: String) -> bool:
	var parsed: Variant = JSON.parse_string(packet)
	if not (parsed is Dictionary):
		return false
	var message: Dictionary = parsed
	var message_type := int(message.get("type", -1))
	var sender_id := int(message.get("id", 0))
	var data := str(message.get("data", ""))
	match message_type:
		Message.ID:
			if sender_id < 1:
				return false
			local_peer_id = sender_id
			is_host = sender_id == 1
			if not _start_webrtc_peer():
				return false
		Message.JOIN:
			room_code = data
			_set_state(State.IN_ROOM)
			if is_host:
				_set_room_members([1])
			room_joined.emit(room_code, local_peer_id, is_host)
		Message.PEER_CONNECT:
			if sender_id <= 0:
				return false
			_create_webrtc_peer(sender_id)
		Message.PEER_DISCONNECT:
			if _rtc_peer != null and _rtc_peer.has_method("has_peer") and _rtc_peer.call("has_peer", sender_id):
				_rtc_peer.call("remove_peer", sender_id)
		Message.OFFER:
			_set_remote_description(sender_id, "offer", data)
		Message.ANSWER:
			_set_remote_description(sender_id, "answer", data)
		Message.CANDIDATE:
			_add_ice_candidate(sender_id, data)
		Message.ERROR:
			_fail(data if not data.is_empty() else "No se pudo entrar a la sala.")
		_:
			return false
	return true


func _start_webrtc_peer() -> bool:
	if not ClassDB.class_exists("WebRTCMultiplayerPeer"):
		_fail("Este export no incluye WebRTC. La sala necesita la exportación Web.")
		return false
	if not OS.has_feature("web") and ClassDB.get_inheriters_from_class("WebRTCPeerConnectionExtension").is_empty():
		_fail("Este Godot de escritorio no tiene la extensión nativa WebRTC. Instálala para probar el multijugador con varias instancias.")
		return false
	var new_peer: Variant = ClassDB.instantiate("WebRTCMultiplayerPeer")
	if not new_peer is MultiplayerPeer:
		_fail("No se pudo crear el transporte WebRTC.")
		return false
	_rtc_peer = new_peer
	var error: int
	if is_host:
		error = int(_rtc_peer.call("create_server"))
	else:
		error = int(_rtc_peer.call("create_client", local_peer_id))
	if error != OK:
		_fail("No se pudo iniciar WebRTC (%s)." % error)
		return false
	multiplayer.multiplayer_peer = _rtc_peer
	return true


func _create_webrtc_peer(peer_id: int) -> void:
	if _rtc_peer == null or _rtc_peer.call("has_peer", peer_id):
		return
	if not ClassDB.class_exists("WebRTCPeerConnection"):
		_fail("Este export no incluye WebRTC PeerConnection.")
		return
	var peer_connection: Variant = ClassDB.instantiate("WebRTCPeerConnection")
	if peer_connection == null:
		_fail("No se pudo crear la conexión WebRTC.")
		return
	var error := int(peer_connection.call("initialize", {"iceServers": _get_ice_servers()}))
	if error != OK:
		_fail("No se pudo inicializar WebRTC (%s)." % error)
		return
	peer_connection.connect("session_description_created", _on_session_description_created.bind(peer_id))
	peer_connection.connect("ice_candidate_created", _on_ice_candidate_created.bind(peer_id))
	error = int(_rtc_peer.call("add_peer", peer_connection, peer_id))
	if error != OK:
		_fail("No se pudo añadir el participante a WebRTC (%s)." % error)
		return
	# The lower peer ID creates the offer. The host (ID 1) only answers.
	if peer_id < local_peer_id:
		peer_connection.call("create_offer")


func _on_session_description_created(description_type: String, sdp: String, peer_id: int) -> void:
	if _rtc_peer == null or not _rtc_peer.call("has_peer", peer_id):
		return
	var peer_info: Variant = _rtc_peer.call("get_peer", peer_id)
	var connection: Variant = peer_info.get("connection") if peer_info != null else null
	if connection == null:
		return
	connection.call("set_local_description", description_type, sdp)
	var message_type := Message.OFFER if description_type == "offer" else Message.ANSWER
	_send_message(message_type, peer_id, sdp)


func _on_ice_candidate_created(media_id: String, index: int, sdp: String, peer_id: int) -> void:
	var candidate := JSON.stringify({"media_id": media_id, "index": index, "sdp": sdp})
	_send_message(Message.CANDIDATE, peer_id, candidate)


func _set_remote_description(peer_id: int, description_type: String, sdp: String) -> void:
	if _rtc_peer == null or not _rtc_peer.call("has_peer", peer_id):
		return
	var peer_info: Variant = _rtc_peer.call("get_peer", peer_id)
	var connection: Variant = peer_info.get("connection") if peer_info != null else null
	if connection != null:
		connection.call("set_remote_description", description_type, sdp)


func _add_ice_candidate(peer_id: int, candidate_json: String) -> void:
	if _rtc_peer == null or not _rtc_peer.call("has_peer", peer_id):
		return
	var parsed: Variant = JSON.parse_string(candidate_json)
	if not (parsed is Dictionary):
		return
	var peer_info: Variant = _rtc_peer.call("get_peer", peer_id)
	var connection: Variant = peer_info.get("connection") if peer_info != null else null
	if connection != null:
		connection.call("add_ice_candidate", str(parsed.get("media_id", "")), int(parsed.get("index", -1)), str(parsed.get("sdp", "")))


func _send_message(message_type: int, destination_id: int, data: String) -> void:
	if _signaling.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	_signaling.send_text(JSON.stringify({"type": message_type, "id": destination_id, "data": data}))


func _on_game_peer_connected(peer_id: int) -> void:
	game_peer_connected.emit(peer_id)
	if is_host and state == State.IN_ROOM and peer_id > 1 and not room_members.has(peer_id):
		var updated_members := room_members.duplicate()
		updated_members.append(peer_id)
		_set_room_members(updated_members)
		_publish_room_members()


func _on_game_peer_disconnected(peer_id: int) -> void:
	game_peer_disconnected.emit(peer_id)
	if is_host and room_members.has(peer_id):
		var updated_members := room_members.duplicate()
		updated_members.erase(peer_id)
		_set_room_members(updated_members)
		_publish_room_members()


func _set_room_members(peer_ids: Array) -> void:
	var normalized: Array[int] = []
	for peer_id_value in peer_ids:
		var peer_id := int(peer_id_value)
		if peer_id > 0 and not normalized.has(peer_id):
			normalized.append(peer_id)
	if room_members == normalized:
		return
	room_members = normalized
	room_members_changed.emit(room_members.duplicate())
	if is_host and state == State.IN_ROOM:
		_sync_player_roster_membership()


@rpc("authority", "call_local", "reliable")
func _apply_room_members(peer_ids: Array) -> void:
	_set_room_members(peer_ids)


func _sync_player_roster_membership() -> void:
	var existing_by_peer: Dictionary = {}
	var used_slots: Array[int] = []
	for player_data in player_roster:
		var peer_id := int(player_data.get("peer_id", 0))
		var slot := int(player_data.get("slot", -1))
		if room_members.has(peer_id) and slot >= 0 and slot < PlayerManager.MAX_PLAYERS:
			existing_by_peer[peer_id] = player_data.duplicate(true)
			used_slots.append(slot)
	var next_roster: Array[Dictionary] = []
	for peer_id in room_members:
		if existing_by_peer.has(peer_id):
			next_roster.append(existing_by_peer[peer_id])
			continue
		var free_slot := -1
		for candidate_slot in range(PlayerManager.MAX_PLAYERS):
			if not used_slots.has(candidate_slot):
				free_slot = candidate_slot
				break
		if free_slot < 0:
			continue
		used_slots.append(free_slot)
		next_roster.append({
			"peer_id": peer_id,
			"slot": free_slot,
			"character_key": "",
			"ready": false,
		})
	next_roster.sort_custom(func(first: Dictionary, second: Dictionary) -> bool:
		return int(first["slot"]) < int(second["slot"]))
	if next_roster != player_roster:
		_publish_player_roster(next_roster)


func _publish_room_members() -> void:
	if is_host and multiplayer.multiplayer_peer == _rtc_peer and _rtc_peer != null:
		_apply_room_members.rpc(room_members)


func _publish_player_roster(next_roster: Array[Dictionary]) -> void:
	if is_host and multiplayer.multiplayer_peer == _rtc_peer and _rtc_peer != null:
		_apply_player_roster.rpc(next_roster)


@rpc("authority", "call_local", "reliable")
func _apply_player_roster(next_roster: Array) -> void:
	var normalized: Array[Dictionary] = []
	for player_value in next_roster:
		if player_value is Dictionary:
			normalized.append(player_value.duplicate(true))
	player_roster = normalized
	player_roster_changed.emit(player_roster.duplicate(true))


func submit_character_choice(character_key: String, ready: bool) -> bool:
	if state != State.IN_ROOM or not selection_started or local_peer_id <= 0:
		return false
	if is_host:
		_update_player_choice(local_peer_id, character_key, ready)
	else:
		_request_character_choice.rpc_id(1, character_key, ready)
	return true


func _get_ice_servers() -> Array:
	var configured_servers: Variant = ProjectSettings.get_setting("online/ice_servers", DEFAULT_ICE_SERVERS)
	if configured_servers is Array and not configured_servers.is_empty():
		return configured_servers
	return DEFAULT_ICE_SERVERS


@rpc("any_peer", "reliable")
func _request_character_choice(character_key: String, ready: bool) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id > 1:
		_update_player_choice(sender_id, character_key, ready)


func _update_player_choice(peer_id: int, character_key: String, ready: bool) -> void:
	if not room_members.has(peer_id):
		return
	if not character_key.is_empty() and character_key not in CHARACTER_KEYS:
		return
	if ready and character_key.is_empty():
		return
	var next_roster: Array[Dictionary] = player_roster.duplicate(true)
	for index in range(next_roster.size()):
		if int(next_roster[index].get("peer_id", 0)) != peer_id:
			continue
		next_roster[index]["character_key"] = character_key
		next_roster[index]["ready"] = ready
		_publish_player_roster(next_roster)
		return


func request_character_selection() -> bool:
	if not is_host or state != State.IN_ROOM or room_members.size() < 2 or selection_started:
		return false
	_begin_character_selection.rpc()
	return true


func request_match_start() -> bool:
	if not is_host or state != State.IN_ROOM or not selection_started or match_started:
		return false
	if not _are_all_room_players_ready():
		return false
	_start_online_match.rpc()
	return true


func send_game_input_frame(frame: Dictionary) -> void:
	if state != State.IN_ROOM or not match_started or frame.is_empty():
		return
	if is_host:
		_broadcast_game_input_frame.rpc(local_peer_id, frame)
	else:
		_submit_game_input_frame.rpc_id(1, frame)


@rpc("any_peer", "call_remote", "reliable", 1)
func _submit_game_input_frame(frame: Dictionary) -> void:
	if not is_host or state != State.IN_ROOM or not match_started:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 1 or not room_members.has(sender_id):
		return
	game_input_received.emit(sender_id, frame)
	_broadcast_game_input_frame.rpc(sender_id, frame)


@rpc("authority", "call_remote", "reliable", 1)
func _broadcast_game_input_frame(peer_id: int, frame: Dictionary) -> void:
	if state != State.IN_ROOM or not match_started or peer_id <= 0 or frame.is_empty():
		return
	game_input_received.emit(peer_id, frame)


func send_authoritative_snapshot(snapshot: Array) -> void:
	if not is_host or state != State.IN_ROOM or not match_started or snapshot.is_empty():
		return
	_receive_game_snapshot.rpc(snapshot)


@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _receive_game_snapshot(snapshot: Array) -> void:
	if state == State.IN_ROOM and match_started:
		game_snapshot_received.emit(snapshot)


func _are_all_room_players_ready() -> bool:
	if room_members.size() < 2 or player_roster.size() < room_members.size():
		return false
	for peer_id in room_members:
		var found_player := false
		for player_data in player_roster:
			if int(player_data.get("peer_id", 0)) != peer_id:
				continue
			found_player = true
			if not bool(player_data.get("ready", false)) or str(player_data.get("character_key", "")).is_empty():
				return false
			break
		if not found_player:
			return false
	return true


@rpc("authority", "call_local", "reliable")
func _begin_character_selection() -> void:
	selection_started = true
	match_started = false
	character_selection_requested.emit()


@rpc("authority", "call_local", "reliable")
func _start_online_match() -> void:
	if match_started or state != State.IN_ROOM or not selection_started:
		return
	match_started = true
	match_start_requested.emit()


func _fail(reason: String) -> void:
	if _rtc_peer != null and multiplayer.multiplayer_peer == _rtc_peer:
		multiplayer.multiplayer_peer = null
	if _rtc_peer != null:
		_rtc_peer.close()
		_rtc_peer = null
	_signaling.close()
	_set_state(State.FAILED)
	connection_failed.emit(reason)


func _set_state(next_state: State) -> void:
	if state == next_state:
		return
	state = next_state
	state_changed.emit(state)
