extends Control

signal closed

@onready var intro: Label = $Dim/Center/Panel/Margin/Content/Intro
@onready var code_input: LineEdit = $Dim/Center/Panel/Margin/Content/JoinRow/CodeInput
@onready var join_row: HBoxContainer = $Dim/Center/Panel/Margin/Content/JoinRow
@onready var create_button: Button = $Dim/Center/Panel/Margin/Content/CreateRoom
@onready var room_details: VBoxContainer = $Dim/Center/Panel/Margin/Content/RoomDetails
@onready var room_code_label: Label = $Dim/Center/Panel/Margin/Content/RoomDetails/RoomCode
@onready var members_label: Label = $Dim/Center/Panel/Margin/Content/RoomDetails/Members
@onready var start_button: Button = $Dim/Center/Panel/Margin/Content/RoomDetails/StartSelection
@onready var back_button: Button = $Dim/Center/Panel/Margin/Content/Back

var error_text := ""


func _ready() -> void:
	hide()
	create_button.pressed.connect(_create_room)
	$Dim/Center/Panel/Margin/Content/JoinRow/JoinButton.pressed.connect(_join_room)
	start_button.pressed.connect(_start_character_selection)
	back_button.pressed.connect(_close)
	OnlineSession.room_joined.connect(_on_room_joined)
	OnlineSession.room_members_changed.connect(_on_room_members_changed)
	OnlineSession.state_changed.connect(_on_state_changed)
	OnlineSession.connection_failed.connect(_on_connection_failed)
	OnlineSession.game_peer_connected.connect(_on_game_peer_updated)
	OnlineSession.game_peer_disconnected.connect(_on_game_peer_updated)


func open() -> void:
	error_text = ""
	code_input.clear()
	join_row.show()
	create_button.show()
	room_details.hide()
	intro.text = "Create a room or enter a friend's six-character code."
	show()
	create_button.grab_focus()


func _create_room() -> void:
	_begin_connection("Creating a private room…")
	var error := OnlineSession.host_room()
	if error != OK:
		_on_connection_failed("Could not start the room connection (%s)." % error)


func _join_room() -> void:
	var code := code_input.text.strip_edges().to_upper()
	if code.length() != 6:
		_on_connection_failed("Enter the six-character room code.")
		return
	_begin_connection("Joining room %s…" % code)
	var error := OnlineSession.join_room(code)
	if error != OK:
		_on_connection_failed("Could not start the room connection (%s)." % error)


func _begin_connection(message: String) -> void:
	error_text = ""
	intro.text = message
	join_row.hide()
	create_button.hide()
	room_details.hide()
	back_button.text = "CANCEL"


func _on_room_joined(code: String, _peer_id: int, host: bool) -> void:
	join_row.hide()
	create_button.hide()
	room_details.show()
	room_code_label.text = "ROOM CODE: %s" % code
	intro.text = "You are the host." if host else "Connected to the host."
	start_button.visible = host
	back_button.text = "LEAVE ROOM"
	_on_room_members_changed(OnlineSession.room_members)


func _on_room_members_changed(peer_ids: Array) -> void:
	if not visible or OnlineSession.state != OnlineSession.State.IN_ROOM:
		return
	var member_lines: Array[String] = []
	for index in range(peer_ids.size()):
		var peer_id: int = int(peer_ids[index])
		var role := "HOST" if peer_id == 1 else "PLAYER %d" % (index + 1)
		if peer_id == OnlineSession.local_peer_id:
			role += "  (YOU)"
		member_lines.append(role)
	members_label.text = "Players: %d / 4\n%s" % [peer_ids.size(), "\n".join(member_lines)]
	start_button.disabled = peer_ids.size() < 2
	if peer_ids.size() < 2:
		intro.text = "Share the code and wait for a friend."
	else:
		intro.text = "Room connected. Character selection is the next step."


func _on_game_peer_updated(_peer_id: int) -> void:
	_on_room_members_changed(OnlineSession.room_members)


func _start_character_selection() -> void:
	if not OnlineSession.request_character_selection():
		intro.text = "Wait for at least one friend to connect."


func _on_state_changed(next_state: int) -> void:
	if next_state == OnlineSession.State.CONNECTING:
		back_button.text = "CANCEL"
	elif next_state == OnlineSession.State.DISCONNECTED:
		if visible and not error_text.is_empty():
			join_row.show()
			create_button.show()
			room_details.hide()
			intro.text = error_text
			back_button.text = "BACK"


func _on_connection_failed(reason: String) -> void:
	error_text = reason
	join_row.show()
	create_button.show()
	room_details.hide()
	start_button.disabled = true
	intro.text = reason
	back_button.text = "BACK"


func _close() -> void:
	OnlineSession.disconnect_from_room()
	hide()
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		_close()
		get_viewport().set_input_as_handled()
