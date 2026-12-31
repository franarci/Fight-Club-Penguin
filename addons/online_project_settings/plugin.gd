@tool
extends EditorPlugin

const DEFAULT_ICE_SERVERS := [{"urls": ["stun:stun.l.google.com:19302"]}]


func _enter_tree() -> void:
	_register_setting("online/signaling_url", TYPE_STRING, "ws://127.0.0.1:9080")
	_register_setting("online/signaling_port", TYPE_INT, 9080, PROPERTY_HINT_RANGE, "1,65535,1")
	_register_setting("online/ice_servers", TYPE_ARRAY, DEFAULT_ICE_SERVERS)


func _register_setting(setting_name: String, value_type: int, default_value: Variant, hint: int = PROPERTY_HINT_NONE, hint_string: String = "") -> void:
	if not ProjectSettings.has_setting(setting_name):
		ProjectSettings.set_setting(setting_name, default_value)
	ProjectSettings.add_property_info({
		"name": setting_name,
		"type": value_type,
		"hint": hint,
		"hint_string": hint_string,
	})
	ProjectSettings.set_initial_value(setting_name, default_value)
	ProjectSettings.set_as_basic(setting_name, true)
