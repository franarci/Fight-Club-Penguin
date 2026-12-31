extends Control

signal selection_finished

const ControlHints = preload("res://src/ui/shared/control_hints.gd")
const ControlPrompt = preload("res://src/ui/shared/control_prompt.gd")

@onready var players_container: HBoxContainer = $CenterContainer/PlayersContainer
@onready var footer_actions: HBoxContainer = $Footer/Margin/Actions
@onready var minimum_players_hint: Label = $MinimumPlayersHint
@onready var ready_dialog: Control = $ReadyDialog
@onready var ready_prompts: HBoxContainer = $ReadyDialog/Center/Panel/Margin/Content/Prompts
@onready var ready_accept: ActionButton = $ReadyDialog/Center/Panel/Margin/Content/Prompts/Accept
@onready var ready_cancel: ActionButton = $ReadyDialog/Center/Panel/Margin/Content/Prompts/Cancel

@export var player_selection_scene: PackedScene

var player_slots: Array[PlayerSelection] = []
var returning_to_menu := false
var game_starting := false
var dialog_dismissed := false
var dialog_armed := false
var waiting_for_release := false
var joining_inputs: Dictionary = {}
var online_selection_mode := false


func _ready() -> void:
	for child in players_container.get_children():
		if child is PlayerSelection:
			player_slots.append(child)
	for index in range(player_slots.size()):
		var slot := player_slots[index]
		slot.configure_slot(index)
		slot.preview_changed.connect(_update_footer)
		slot.deactivate()
	online_selection_mode = OnlineSession.selection_started and OnlineSession.state == OnlineSession.State.IN_ROOM
	if online_selection_mode:
		OnlineSession.player_roster_changed.connect(_on_online_roster_changed)
		OnlineSession.match_start_requested.connect(_on_online_match_start_requested)
		_apply_online_roster(OnlineSession.player_roster)
	else:
		for player in PlayerManager.players.duplicate():
			var slot_index := int(player["slot"])
			if slot_index >= 0 and slot_index < player_slots.size():
				player_slots[slot_index].activate(int(player["device"]), slot_index)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	ready_accept.pressed.connect(finish_character_selection)
	ready_cancel.pressed.connect(_dismiss_ready_dialog)
	_refresh_selection()


func _process(_delta: float) -> void:
	_release_join_inputs()
	if returning_to_menu or game_starting:
		return
	if online_selection_mode:
		if OnlineSession.is_host and are_all_players_ready():
			var local_player := PlayerManager.get_player_by_peer(OnlineSession.local_peer_id)
			if not local_player.is_empty() and MultiplayerInput.is_action_just_pressed(int(local_player["device"]), "player_join"):
				OnlineSession.request_match_start()
		return
	if ready_dialog.visible:
		if _selection_buttons_released():
			dialog_armed = true
		return
	if waiting_for_release:
		if _selection_buttons_released():
			waiting_for_release = false
			_set_slots_processing(true)
		return

func activate_player_slot(device: int) -> void:
	if returning_to_menu or game_starting or ready_dialog.visible:
		return
	var slot_index := PlayerManager.get_available_slot()
	if slot_index < 0 or slot_index >= player_slots.size() or player_slots[slot_index].active:
		return
	if PlayerManager.join_player(device, slot_index):
		player_slots[slot_index].activate(device, slot_index)
		dialog_dismissed = false
		_refresh_selection()


func are_all_players_ready() -> bool:
	if PlayerManager.players.size() < 2:
		return false
	for player in PlayerManager.players:
		if not player["ready"]:
			return false
	return true


func _on_player_ready_changed() -> void:
	if not returning_to_menu and not game_starting:
		dialog_dismissed = false
		_refresh_selection()


func _participant_devices() -> Array:
	var devices: Array = []
	for player in PlayerManager.players:
		devices.append(player["device"])
	return devices


func _available_devices() -> Array:
	var devices: Array = [-1]
	for device in Input.get_connected_joypads():
		if MultiplayerInput.device_actions.has(device):
			devices.append(device)
	return devices


func _refresh_selection() -> void:
	if PlayerManager.get_available_slot() < 0:
		minimum_players_hint.text = "ALL PLAYER SLOTS ARE ASSIGNED"
		minimum_players_hint.visible = true
	elif PlayerManager.players.size() < 2:
		minimum_players_hint.text = "AT LEAST 2 PLAYERS TO START"
		minimum_players_hint.visible = true
	elif PlayerManager.players.size() >= player_slots.size():
		minimum_players_hint.text = "ALL PLAYER SLOTS ARE ASSIGNED"
		minimum_players_hint.visible = true
	else:
		minimum_players_hint.visible = false
	if ready_dialog.visible and not are_all_players_ready():
		_close_ready_dialog()
	_update_footer()
	if online_selection_mode:
		ready_dialog.hide()
		minimum_players_hint.text = "ALL FIGHTERS READY" if are_all_players_ready() else "WAITING FOR ALL PLAYERS TO CHOOSE"
		minimum_players_hint.visible = true
		return
	if are_all_players_ready() and not dialog_dismissed and not ready_dialog.visible:
		_open_ready_dialog.call_deferred()


func _update_footer() -> void:
	_clear_children(footer_actions)
	if online_selection_mode:
		var local_player := PlayerManager.get_player_by_peer(OnlineSession.local_peer_id)
		if are_all_players_ready():
			if OnlineSession.is_host and not local_player.is_empty():
				_add_prompt(footer_actions, "Start match", [int(local_player["device"])], ["player_join"])
			else:
				_add_prompt(footer_actions, "Waiting for host to start", [], [])
		elif local_player.is_empty():
			_add_prompt(footer_actions, "Waiting for your player slot", [], [])
		elif bool(local_player.get("ready", false)):
			_add_prompt(footer_actions, "Change character", [int(local_player["device"])], ["selection_cancel"])
			_add_prompt(footer_actions, "Waiting for everyone", [], [])
		else:
			_add_prompt(footer_actions, "Select character", [int(local_player["device"])], ["selection_accept"])
		return
	var choosing: Array = []
	var can_select: Array = []
	for player in PlayerManager.players:
		if not player["ready"]:
			choosing.append(player["device"])
			var card := player_slots[player["slot"]]
			if card.characters[card.selected_character].selectable:
				can_select.append(player["device"])
	if not can_select.is_empty():
		_add_prompt(footer_actions, "Select character", can_select, ["selection_accept"])
	var participants := _participant_devices()
	if not participants.is_empty():
		_add_prompt(footer_actions, "Change character" if choosing.is_empty() else "Back", participants, ["selection_cancel"])
	else:
		_add_prompt(footer_actions, "Main menu", _available_devices(), ["selection_cancel"])
	if are_all_players_ready():
		_add_prompt(footer_actions, "Start match", participants, ["player_join"])
	else:
		var unjoined: Array = []
		for device in _available_devices():
			var assigned_slot := PlayerManager.get_available_slot()
			if not PlayerManager.is_device_joined(device) and assigned_slot >= 0 and assigned_slot < player_slots.size() and not player_slots[assigned_slot].active:
				unjoined.append(device)
		if not unjoined.is_empty():
			_add_prompt(footer_actions, "Join: any key or button", [], [])


func _add_prompt(parent: Node, caption: String, devices: Array, actions: Array) -> void:
	var prompt := ControlPrompt.new()
	prompt.configure(caption, devices, actions)
	parent.add_child(prompt)


func _clear_children(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


func _open_ready_dialog() -> void:
	if returning_to_menu or game_starting or not are_all_players_ready() or ready_dialog.visible or dialog_dismissed:
		return
	dialog_armed = false
	_set_slots_processing(false)
	ready_accept.configure("Let's play", _participant_devices(), ["menu_confirm"])
	ready_cancel.configure("Keep choosing", _participant_devices(), ["selection_cancel"])
	ready_dialog.show()


func _close_ready_dialog() -> void:
	ready_dialog.hide()
	dialog_armed = false
	waiting_for_release = true


func _dismiss_ready_dialog() -> void:
	dialog_dismissed = true
	_close_ready_dialog()
	_update_footer()


func _selection_buttons_released() -> bool:
	for device in _participant_devices():
		if device >= 0 and not MultiplayerInput.device_actions.has(device):
			continue
		for action in ["selection_accept", "selection_cancel", "player_join"]:
			if MultiplayerInput.is_action_pressed(device, action):
				return false
	return true


func _set_slots_processing(enabled: bool) -> void:
	for slot in player_slots:
		slot.set_process(enabled)


func finish_character_selection() -> void:
	if online_selection_mode:
		return
	if returning_to_menu or game_starting or not ready_dialog.visible or not are_all_players_ready():
		return
	game_starting = true
	set_process(false)
	_set_slots_processing(false)
	hide()
	selection_finished.emit()


func _input(event: InputEvent) -> void:
	if online_selection_mode:
		return
	if returning_to_menu or game_starting or not is_visible_in_tree() or event.is_echo():
		return
	var device := -1
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		if event is InputEventJoypadMotion and (event.axis not in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT] or event.axis_value < 0.75):
			return
		device = event.device
		if not MultiplayerInput.device_actions.has(device):
			return
	elif not event is InputEventKey:
		return
	if joining_inputs.has(device) or waiting_for_release:
		return
	var cancel: StringName = MultiplayerInput.get_action_name(device, "selection_cancel")
	if not PlayerManager.is_device_joined(device) and (event.is_pressed() or event is InputEventJoypadMotion):
		if PlayerManager.players.is_empty() and event.is_action_pressed(cancel):
			get_viewport().set_input_as_handled()
			_return_to_menu()
			return
		if ready_dialog.visible:
			_close_ready_dialog()
		activate_player_slot(device)
		var player := PlayerManager.get_player_by_device(device)
		if not player.is_empty():
			player_slots[int(player["slot"])].join_blocked = true
			joining_inputs[device] = {"event": event.duplicate(), "frame": Engine.get_process_frames()}
		get_viewport().set_input_as_handled()
		return
	if ready_dialog.visible:
		get_viewport().set_input_as_handled()
		if not dialog_armed or PlayerManager.get_player_by_device(device).is_empty():
			return
		if event.is_action_pressed(cancel):
			_dismiss_ready_dialog()
		elif event.is_action_pressed(MultiplayerInput.get_action_name(device, ControlHints.confirmation_action(device))):
			finish_character_selection()
	elif PlayerManager.players.is_empty():
		if event.is_action_pressed(cancel):
			get_viewport().set_input_as_handled()
			_return_to_menu()
	elif are_all_players_ready() and not PlayerManager.get_player_by_device(device).is_empty():
		if event.is_action_pressed(MultiplayerInput.get_action_name(device, "player_join")):
			get_viewport().set_input_as_handled()
			dialog_dismissed = false
			_open_ready_dialog()


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if returning_to_menu or game_starting:
		return
	if ready_dialog.visible:
		_close_ready_dialog()
	if not connected:
		for slot in player_slots:
			if slot.active and slot.device == device:
				slot.deactivate()
				dialog_dismissed = false
	_refresh_selection()


func _return_to_menu() -> void:
	if returning_to_menu:
		return
	returning_to_menu = true
	set_process(false)
	PlayerManager.clear_players()
	get_tree().change_scene_to_file.call_deferred("res://src/ui/home/Home.tscn")


func _on_online_roster_changed(roster: Array) -> void:
	if online_selection_mode and not returning_to_menu and not game_starting:
		_apply_online_roster(roster)


func _on_online_match_start_requested() -> void:
	if not online_selection_mode or returning_to_menu or game_starting:
		return
	game_starting = true
	set_process(false)
	_set_slots_processing(false)
	hide()
	selection_finished.emit()


func _apply_online_roster(roster: Array) -> void:
	var character_lookup: Dictionary = {}
	for character_data in player_slots[0].characters:
		character_lookup[character_data.key] = character_data
	PlayerManager.apply_online_roster(roster, OnlineSession.local_peer_id, character_lookup)
	var players_by_slot: Dictionary = {}
	for player in roster:
		if player is Dictionary:
			players_by_slot[int(player.get("slot", -1))] = player
	for slot_index in range(player_slots.size()):
		var slot := player_slots[slot_index]
		if not players_by_slot.has(slot_index):
			if slot.active:
				slot.deactivate()
			continue
		var player: Dictionary = players_by_slot[slot_index]
		var peer_id := int(player.get("peer_id", 0))
		var local_controlled := peer_id == OnlineSession.local_peer_id
		var device := -1 if local_controlled else -10000 - peer_id
		var character_key := str(player.get("character_key", ""))
		var is_ready := bool(player.get("ready", false))
		if not slot.active or slot.network_peer_id != peer_id:
			slot.activate(device, slot_index, local_controlled, character_key, is_ready, peer_id)
		else:
			slot.apply_online_state(character_key, is_ready)
	_refresh_selection()

func _release_join_inputs() -> void:
	for device in joining_inputs.keys():
		var pending: Dictionary = joining_inputs[device]
		if Engine.get_process_frames() <= int(pending["frame"]) + 1:
			continue
		var event: InputEvent = pending["event"]
		var held := false
		if event is InputEventKey:
			held = Input.is_physical_key_pressed(event.physical_keycode) if event.physical_keycode != 0 else Input.is_key_pressed(event.keycode)
		elif event is InputEventJoypadButton:
			held = Input.is_joy_button_pressed(device, event.button_index)
		elif event is InputEventJoypadMotion:
			held = Input.get_joy_axis(device, event.axis) > 0.5
		if held:
			continue
		var player := PlayerManager.get_player_by_device(device)
		if not player.is_empty():
			player_slots[int(player["slot"])].join_blocked = false
		joining_inputs.erase(device)
