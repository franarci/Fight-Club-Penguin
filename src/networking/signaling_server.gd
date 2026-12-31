extends Node

## Minimal WebSocket signaling server for WebRTCMultiplayerPeer. It only handles
## room codes and relays SDP/ICE setup messages; gameplay packets stay peer-to-peer.

enum Message { JOIN, ID, PEER_CONNECT, PEER_DISCONNECT, OFFER, ANSWER, CANDIDATE, ERROR }

const MAX_PLAYERS_PER_ROOM := 4
const ROOM_CODE_LENGTH := 6
const ROOM_CODE_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const DEFAULT_PORT := 9080

class SignalingPeer extends RefCounted:
	var connection_id: int
	var network_id := 0
	var room_code := ""
	var socket := WebSocketPeer.new()

	func _init(p_connection_id: int, stream: StreamPeer) -> void:
		connection_id = p_connection_id
		socket.accept_stream(stream)

	func send_message(message_type: int, sender_id: int, data: String = "") -> void:
		if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			socket.send_text(JSON.stringify({"type": message_type, "id": sender_id, "data": data}))


class Room extends RefCounted:
	var host_connection_id: int
	var clients: Dictionary = {}

	func _init(p_host_connection_id: int) -> void:
		host_connection_id = p_host_connection_id


var _tcp_server := TCPServer.new()
var _peers: Dictionary = {}
var _rooms: Dictionary = {}
var _random := RandomNumberGenerator.new()
var _next_network_id := 2
var _port := DEFAULT_PORT


func _ready() -> void:
	if OS.has_feature("web"):
		push_error("The signaling server must run as a native/headless Godot process.")
		return
	_port = int(ProjectSettings.get_setting("online/signaling_port", DEFAULT_PORT))
	_random.randomize()
	var error := _tcp_server.listen(_port)
	if error == ERR_ALREADY_IN_USE:
		print("A local signaling server is already listening on port %d" % _port)
		set_process(false)
		return
	if error != OK:
		push_error("Could not listen on signaling port %d (error %d)." % [_port, error])
		return
	print("WebRTC signaling server listening on port %d" % _port)


func _exit_tree() -> void:
	_tcp_server.stop()
	for peer: SignalingPeer in _peers.values():
		peer.socket.close(1001, "Signaling server stopped")
	_peers.clear()
	_rooms.clear()


func _process(_delta: float) -> void:
	if not _tcp_server.is_listening():
		return
	if _tcp_server.is_connection_available():
		var connection_id := _random.randi_range(100000, 2147483646)
		while _peers.has(connection_id):
			connection_id = _random.randi_range(100000, 2147483646)
		_peers[connection_id] = SignalingPeer.new(connection_id, _tcp_server.take_connection())
	var closed_connections: Array[int] = []
	for peer: SignalingPeer in _peers.values():
		peer.socket.poll()
		while peer.socket.get_ready_state() == WebSocketPeer.STATE_OPEN and peer.socket.get_available_packet_count() > 0:
			if not _handle_packet(peer, peer.socket.get_packet().get_string_from_utf8()):
				peer.socket.close(1008, "Invalid signaling message")
				break
		if peer.socket.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			closed_connections.append(peer.connection_id)
	for connection_id in closed_connections:
		_remove_peer(connection_id)


func _handle_packet(peer: SignalingPeer, packet: String) -> bool:
	var parsed: Variant = JSON.parse_string(packet)
	if not (parsed is Dictionary):
		return false
	var message: Dictionary = parsed
	if not message.has("type") or not message.has("id") or not message.has("data"):
		return false
	var message_type := int(message["type"])
	var destination_id := int(message["id"])
	var data := str(message["data"])
	if message_type == Message.JOIN:
		return _join_room(peer, data)
	if peer.room_code.is_empty() or not _rooms.has(peer.room_code):
		return false
	if message_type not in [Message.OFFER, Message.ANSWER, Message.CANDIDATE]:
		return false
	var room: Room = _rooms[peer.room_code]
	var destination := _find_room_peer(room, destination_id)
	if destination == null:
		peer.send_message(Message.ERROR, 0, "Destino no disponible en esta sala.")
		return true
	destination.send_message(message_type, peer.network_id, data)
	return true


func _join_room(peer: SignalingPeer, requested_code: String) -> bool:
	if not peer.room_code.is_empty():
		peer.send_message(Message.ERROR, 0, "Esta conexión ya pertenece a una sala.")
		return true
	var code := requested_code.strip_edges().to_upper()
	var is_new_room := code.is_empty()
	if is_new_room:
		code = _create_room_code()
		_rooms[code] = Room.new(peer.connection_id)
	else:
		if not _is_valid_room_code(code) or not _rooms.has(code):
			peer.send_message(Message.ERROR, 0, "No se encontró una sala con ese código.")
			return true
	var room: Room = _rooms[code]
	if room.clients.size() >= MAX_PLAYERS_PER_ROOM:
		peer.send_message(Message.ERROR, 0, "La sala está completa.")
		return true
	peer.room_code = code
	peer.network_id = 1 if is_new_room else _allocate_network_id()
	room.clients[peer.connection_id] = peer
	peer.send_message(Message.ID, peer.network_id, "")
	peer.send_message(Message.JOIN, 0, code)
	if not is_new_room:
		var host: SignalingPeer = _peers.get(room.host_connection_id)
		if host == null or host.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
			peer.socket.close(1011, "Room host unavailable")
			return true
		host.send_message(Message.PEER_CONNECT, peer.network_id)
		peer.send_message(Message.PEER_CONNECT, 1)
	return true


func _create_room_code() -> String:
	var code := ""
	while code.is_empty() or _rooms.has(code):
		code = ""
		for _i in ROOM_CODE_LENGTH:
			code += ROOM_CODE_ALPHABET[_random.randi_range(0, ROOM_CODE_ALPHABET.length() - 1)]
	return code


func _is_valid_room_code(code: String) -> bool:
	if code.length() != ROOM_CODE_LENGTH:
		return false
	for character in code:
		if ROOM_CODE_ALPHABET.find(character) < 0:
			return false
	return true


func _allocate_network_id() -> int:
	var result := _next_network_id
	_next_network_id += 1
	if _next_network_id >= 2147483646:
		_next_network_id = 2
	return result


func _find_room_peer(room: Room, network_id: int) -> SignalingPeer:
	for peer: SignalingPeer in room.clients.values():
		if peer.network_id == network_id:
			return peer
	return null


func _remove_peer(connection_id: int) -> void:
	if not _peers.has(connection_id):
		return
	var peer: SignalingPeer = _peers[connection_id]
	if not peer.room_code.is_empty() and _rooms.has(peer.room_code):
		var room: Room = _rooms[peer.room_code]
		if peer.network_id == 1:
			for other: SignalingPeer in room.clients.values():
				if other.connection_id != connection_id:
					other.socket.close(1001, "El anfitrión salió de la sala.")
			_rooms.erase(peer.room_code)
		else:
			room.clients.erase(connection_id)
			var host: SignalingPeer = _peers.get(room.host_connection_id)
			if host != null:
				host.send_message(Message.PEER_DISCONNECT, peer.network_id)
	_peers.erase(connection_id)
