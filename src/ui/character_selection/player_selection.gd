extends Control
class_name PlayerSelection
var device: int = -99
var player_index: int
var slot_index := -1
@onready var card_panel: PanelContainer = $Card
@onready var player_label: Label = $Card/VBoxContainer/PlayerLabel
@onready var character_container: CenterContainer = $Card/VBoxContainer/CharacterCenter
@onready var preview_area: Control = $PreviewArea
@onready var arena_preview = $PreviewArea/ArenaPreview
@onready var navigation: HBoxContainer = $Card/VBoxContainer/Navigation
@onready var character: TextureRect = $Card/VBoxContainer/CharacterCenter/Character
@onready var border_blink_timer: Timer = $BorderBlinkTimer
@onready var stats_container: VBoxContainer = $Card/VBoxContainer/StatsMargin/StatsContainer
@onready var speed_stat: StatRow = $Card/VBoxContainer/StatsMargin/StatsContainer/SpeedStat
@onready var damage_stat: StatRow = $Card/VBoxContainer/StatsMargin/StatsContainer/StrengthStat
@onready var resistance_stat: StatRow = $Card/VBoxContainer/StatsMargin/StatsContainer/ResistanceStat
@onready var selected_character:int = 0
@onready var select_button: Button = $Card/VBoxContainer/Navigation/Select
@onready var prev_button: Button = $Card/VBoxContainer/Navigation/Prev
@onready var next_button: Button = $Card/VBoxContainer/Navigation/Next
@onready var slot_number: Label = $Card/VBoxContainer/SlotHeader/SlotNumber
@onready var slot_header: PanelContainer = $Card/VBoxContainer/SlotHeader
@onready var empty_state: Control = $Card/VBoxContainer/EmptyState
@onready var ready_badge: Label = $Card/VBoxContainer/ReadyBadge
var is_ready := false

@export var characters: Array[CharacterData] = []
@export var speed_stat_icon: Texture2D
@export var damage_stat_icon: Texture2D
@export var resistance_stat_icon: Texture2D


signal ready_changed
signal preview_changed
var active := false
var local_controlled := true
var network_character_key := ""
var network_peer_id := 0
var join_blocked := false
var border_style: StyleBoxFlat
var player_border_color: Color
var border_visible := true

#func setup(p_device: int, p_index: int) -> void:
	#device = p_device
	#player_index = p_index
#
	#$PlayerLabel.text = "PLAYER %d" % (player_index + 1)
#
	##update_character()
func activate(p_device: int, player_number: int, p_local_controlled: bool = true,
		p_character_key: String = "", p_ready: bool = false, p_peer_id: int = 0) -> void:
	is_ready = p_ready
	active = true
	device = p_device
	local_controlled = p_local_controlled
	network_character_key = p_character_key
	network_peer_id = p_peer_id

	select_button.text = "Select"
	configure_slot(player_number)
	empty_state.hide()
	player_label.show()
	ready_badge.hide()
	character_container.visible = true
	preview_area.show()
	arena_preview.show()
	stats_container.show()
	navigation.visible = local_controlled
	prev_button.visible = local_controlled and not is_ready
	next_button.visible = local_controlled and not is_ready
	select_button.visible = local_controlled
	selected_character = _find_character_index(p_character_key)
	update_character_preview()
	_update_online_ready_badge()
	set_border_visible(true)
	if local_controlled and not is_ready:
		border_blink_timer.start()
	else:
		border_blink_timer.stop()


func apply_online_state(p_character_key: String, p_ready: bool) -> void:
	if not active:
		return
	if local_controlled and not p_ready:
		is_ready = false
		if not p_character_key.is_empty():
			network_character_key = p_character_key
		prev_button.visible = true
		next_button.visible = true
		select_button.visible = true
		update_character_preview()
		_update_online_ready_badge()
		border_blink_timer.start()
		set_border_visible(true)
		return
	var next_index := _find_character_index(p_character_key)
	if next_index >= 0:
		selected_character = next_index
	network_character_key = p_character_key
	is_ready = p_ready
	prev_button.visible = local_controlled and not is_ready
	next_button.visible = local_controlled and not is_ready
	select_button.visible = local_controlled
	update_character_preview()
	_update_online_ready_badge()
	if not local_controlled or is_ready:
		border_blink_timer.stop()
	else:
		border_blink_timer.start()
	set_border_visible(true)


func _find_character_index(character_key: String) -> int:
	if character_key.is_empty():
		return 0
	for index in range(characters.size()):
		if characters[index].key == character_key:
			return index
	return 0


func _update_online_ready_badge() -> void:
	if local_controlled:
		ready_badge.text = "READY"
		ready_badge.visible = is_ready
	else:
		ready_badge.text = "READY" if is_ready else "CHOOSING"
		ready_badge.show()

func deactivate() -> void:
	join_blocked = false
	is_ready = false
	if active and local_controlled and not PlayerManager.online_mode:
		PlayerManager.remove_player(device)
		
	active = false
	device = -99
	local_controlled = true
	network_character_key = ""
	network_peer_id = 0

	player_label.text = "PRESS\nANY KEY"

	empty_state.show()
	player_label.hide()
	ready_badge.hide()
	character_container.visible = false
	preview_area.hide()
	arena_preview.hide()
	arena_preview.clear_character()
	stats_container.hide()
	navigation.visible = false
	border_blink_timer.stop()
	set_border_visible(false)


func _ready() -> void:
	border_style = get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	border_style.draw_center = true

	border_style.content_margin_left = 12
	border_style.content_margin_right = 12
	border_style.content_margin_top = 20
	border_style.content_margin_bottom = 20

	add_theme_stylebox_override("panel", border_style)
	card_panel.add_theme_stylebox_override("panel", border_style)


func next() -> void:
	if not active or is_ready:
		return

	selected_character = (selected_character + 1) % characters.size()
	update_character_preview()

func prev():
	if not active or is_ready:
		return

	selected_character = (selected_character - 1 + characters.size()) % characters.size()
	update_character_preview()

func _process(_delta: float) -> void:
	if not active or not local_controlled or join_blocked:
		return

	if not is_ready:
		if MultiplayerInput.is_action_just_pressed(device, "left"):
			prev()

		if MultiplayerInput.is_action_just_pressed(device, "right"):
			next()

		if MultiplayerInput.is_action_just_pressed(device, "selection_accept"):
			confirm_character()

	if MultiplayerInput.is_action_just_pressed(device, "selection_cancel"):
		cancel_selection()
		
func confirm_character() -> void:
	if not active or is_ready or not characters[selected_character].selectable:
		return
	if PlayerManager.online_mode:
		OnlineSession.submit_character_choice(characters[selected_character].key, true)
		return

	is_ready = true

	PlayerManager.set_character(
		device,
		characters[selected_character]
	)
	PlayerManager.set_ready(device, true)

	prev_button.hide()
	next_button.hide()
	select_button.text = "Change"
	ready_badge.show()

	border_blink_timer.stop()
	set_border_visible(true)

	ready_changed.emit()

func cancel_selection() -> void:
	if not active:
		return
	if PlayerManager.online_mode:
		if local_controlled and is_ready:
			OnlineSession.submit_character_choice(network_character_key, false)
		return

	if is_ready:
		is_ready = false
		ready_badge.hide()
		PlayerManager.set_ready(device, false)

		prev_button.show()
		next_button.show()
		select_button.text = "Select"

		set_border_visible(true)
		border_blink_timer.start()
	else:
		deactivate()

	ready_changed.emit()

func configure_slot(index: int) -> void:
	slot_index = index
	player_index = index
	slot_number.text = "PLAYER %d" % (index + 1)
	set_player_color(PlayerManager.get_player_color(index))


func set_player_color(color: Color) -> void:
	border_style = get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	border_style.draw_center = true
	player_border_color = color
	arena_preview.set_player_color(color)
	border_style.bg_color = Color(0.035, 0.085, 0.16, 0.97)
	var header_style := slot_header.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	header_style.bg_color = color.darkened(0.35)
	header_style.border_width_bottom = 2
	header_style.border_color = color
	slot_header.add_theme_stylebox_override("panel", header_style)
	border_style.border_width_left = 3
	border_style.border_width_top = 3
	border_style.border_width_right = 3
	border_style.border_width_bottom = 3

	add_theme_stylebox_override("panel", border_style)
	card_panel.add_theme_stylebox_override("panel", border_style)
	set_border_visible(border_visible)

func set_border_visible(value: bool) -> void:
	border_visible = value

	if border_style == null:
		return

	if not active:
		border_style.border_color = Color("8398aa")
	elif is_ready:
		border_style.border_color = player_border_color
	elif value:
		border_style.border_color = Color.WHITE
	else:
		border_style.border_color = player_border_color


func _on_border_blink_timer_timeout() -> void:
	if active and not is_ready:
		set_border_visible(not border_visible)

func _on_select_pressed() -> void:
	if not active:
		return

	if is_ready:
		cancel_selection()
	else:
		confirm_character()


func update_character_preview() -> void:
	var data: CharacterData = characters[selected_character]

	player_label.text = "WAITING..." if not local_controlled and network_character_key.is_empty() else data.key
	character.texture = data.Img
	arena_preview.show_character(data.character_scene, player_border_color)
	var portrait_material := character.material as ShaderMaterial
	portrait_material.set_shader_parameter("saturation", 1.0 if data.selectable else 0.0)
	select_button.disabled = not data.selectable
	select_button.text = "Change" if is_ready else ("Select" if data.selectable else "Unavailable")
	var profile := data.get_selection_profile()
	speed_stat.configure(speed_stat_icon, profile["speed"])
	damage_stat.configure(damage_stat_icon, profile["strength"])
	resistance_stat.configure(resistance_stat_icon, profile["resistance"])
	var provisional := data.character_scene == null
	speed_stat.tooltip_text = "Provisional profile" if provisional else "Combines movement speed, dash speed, and weapon attack cadence"
	damage_stat.tooltip_text = "Provisional profile" if provisional else "Damage from one hit, shot, or full burst"
	resistance_stat.tooltip_text = "Provisional profile" if provisional else "Combines health and resistance to knockback"

	preview_changed.emit()
