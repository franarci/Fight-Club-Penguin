extends RefCounted
class_name PlayerInputSource

## Input facade owned by one player character. Local players read their assigned
## keyboard/controller; network code can feed the same actions as input frames.

const NETWORK_ACTIONS: Array[StringName] = [&"attack", &"dash"]
const NETWORK_EDGE_LIFETIME := 0.12

var device_id: int = -1
var _network_driven := false
var _network_direction := Vector2.ZERO
var _network_held_actions: Dictionary = {}
var _network_just_pressed: Dictionary = {}
var _network_just_released: Dictionary = {}
var _network_edge_time_left := 0.0


func _init(p_device_id: int = -1) -> void:
	device_id = p_device_id


func set_local_device(p_device_id: int) -> void:
	device_id = p_device_id
	_network_driven = false
	_clear_network_state()


## Returns a compact, serializable input frame for a network transport.
func capture_network_frame() -> Dictionary:
	if _network_driven:
		return {}
	var held_actions: Array[String] = []
	var just_pressed_actions: Array[String] = []
	var just_released_actions: Array[String] = []
	for action in NETWORK_ACTIONS:
		if is_action_pressed(action):
			held_actions.append(String(action))
		if is_action_just_pressed(action):
			just_pressed_actions.append(String(action))
		if is_action_just_released(action):
			just_released_actions.append(String(action))
	return {
		"direction": get_direction_vector(),
		"held_actions": held_actions,
		"just_pressed_actions": just_pressed_actions,
		"just_released_actions": just_released_actions,
	}


## Applies one received input frame. Edge events are latched briefly so several
## frames received together cannot erase a tap before movement or a weapon reads it.
func apply_network_frame(frame: Dictionary) -> void:
	_network_driven = true
	var direction: Variant = frame.get("direction", Vector2.ZERO)
	if direction is Vector2:
		_network_direction = direction.limit_length(1.0)
	else:
		_network_direction = Vector2.ZERO
	_network_held_actions.clear()
	for action in frame.get("held_actions", []):
		_network_held_actions[StringName(action)] = true
	for action in frame.get("just_pressed_actions", []):
		_network_just_pressed[StringName(action)] = true
	for action in frame.get("just_released_actions", []):
		_network_just_released[StringName(action)] = true
	if not frame.get("just_pressed_actions", []).is_empty() or not frame.get("just_released_actions", []).is_empty():
		_network_edge_time_left = NETWORK_EDGE_LIFETIME


func advance_network_frame(delta: float) -> void:
	if not _network_driven or _network_edge_time_left <= 0.0:
		return
	_network_edge_time_left = maxf(0.0, _network_edge_time_left - delta)
	if _network_edge_time_left == 0.0:
		clear_network_edges()


func get_direction_vector() -> Vector2:
	if _network_driven:
		return _network_direction
	return MultiplayerInput.get_vector(device_id, "left", "right", "up", "down")


func is_action_pressed(action: StringName) -> bool:
	if _network_driven:
		return _network_held_actions.has(action)
	return MultiplayerInput.is_action_pressed(device_id, action)


func is_action_just_pressed(action: StringName) -> bool:
	if _network_driven:
		var was_pressed := _network_just_pressed.has(action)
		_network_just_pressed.erase(action)
		return was_pressed
	return MultiplayerInput.is_action_just_pressed(device_id, action)


func is_action_just_released(action: StringName) -> bool:
	if _network_driven:
		var was_released := _network_just_released.has(action)
		_network_just_released.erase(action)
		return was_released
	return MultiplayerInput.is_action_just_released(device_id, action)


func clear_network_edges() -> void:
	_network_just_pressed.clear()
	_network_just_released.clear()
	_network_edge_time_left = 0.0


func _clear_network_state() -> void:
	_network_direction = Vector2.ZERO
	_network_held_actions.clear()
	clear_network_edges()
