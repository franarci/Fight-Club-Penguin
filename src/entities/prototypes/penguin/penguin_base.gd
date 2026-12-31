@tool
extends CharacterBody2D
class_name Penguin

const WaterSplash = preload("res://src/entities/prototypes/penguin/water_splash.gd")
const WATER_MASK: Texture2D = preload("res://assets/textures/terrain/water_mask.jpg")
static var water_mask_image: Image

signal squash_finished
signal water_fall_completed

signal health_changed(current: float, maximum: float)
signal eliminated(slot: int)

@export_category("Equipment Colors")
## Shared palette settings. Runtime duplicates the material for each player.
## Expand Shader Parameters to adjust source colors, tolerance and shading.
@export var equipment_palette: ShaderMaterial = preload("res://src/entities/prototypes/penguin/player_palette.tres")
## Only Body and these optional child sprites are recolored. Weapons remain untouched.
@export var equipment_sprite_paths: Array[NodePath] = [NodePath("Arm")]
## Optional editor preview; gameplay always uses the assigned player slot color.
@export var preview_equipment_color: bool = false:
	set(value):
		preview_equipment_color = value
		if Engine.is_editor_hint() and is_node_ready():
			update_equipment_preview()
@export var equipment_preview_color: Color = Color("e74c3c"):
	set(value):
		equipment_preview_color = value
		if Engine.is_editor_hint() and is_node_ready():
			update_equipment_preview()
var player_palette_instance: ShaderMaterial

@export_category("Combat Stats")
## Relative mass: 1 is average. Incoming push speed is divided by mass.
## Does not change movement speed, outgoing damage, or incoming damage.
@export_range(0.1, 5.0, 0.05) var mass: float = 1.0
## Multiplies the equipped melee weapon's damage. 1.2 means 20% more damage.
@export_range(0.0, 3.0, 0.05) var melee_power: float = 1.0
## Divides ranged cooldown. 1.15 means 15% more shots per second.
@export_range(0.1, 3.0, 0.05) var ranged_attack_speed: float = 1.0
## Divides weapon spread. Values above 1 improve accuracy; zero-spread guns stay accurate.
## Reloading is not implemented yet, so this currently affects only spread.
@export_range(0.1, 3.0, 0.05) var ranged_handling: float = 1.0

@export_category("Health")
@export_range(1.0, 10000.0) var max_health: float = 100.0
@export_range(0.01, 10.0) var respawn_delay: float = 0.8
@export_range(1.2, 10.0, 0.1) var water_respawn_delay := 2.0
@export_range(8.0, 80.0, 1.0) var water_landing_clearance := 32.0
@export_range(0.0, 10.0) var respawn_protection: float = 1.0
@export_range(0.05, 2.0, 0.05) var squash_animation_duration := 0.45

@export_category("Field Reward Shield")
@export var shield_damage_sheet: Texture2D = preload("res://assets/field_rewards/escudo_dano.png")
@export_range(1, 16, 1) var shield_damage_columns := 4
@export_range(1, 16, 1) var shield_damage_rows := 4
@export var shield_damage_cell_size := Vector2i(80, 80)
@export var shield_damage_margin := Vector2i.ZERO
@export var shield_damage_separation := Vector2i.ZERO
@export_range(0.5, 3.0, 0.05) var shield_coverage_multiplier := 1.5
## Zero-based sheet index; 4 means the fifth cell starts the breaking animation.
@export_range(1, 255, 1) var shield_break_animation_start_frame := 4
@export var shield_visual_scale := Vector2.ONE
@export var shield_visual_offset := Vector2(0.0, -2.0)
@export_range(0, 64, 1) var shield_visual_z_index := 12
@export_range(1.0, 60.0, 1.0) var shield_break_animation_fps := 14.0
## Shield damage applied by instant hazards such as the orca or falling box.
@export_range(0.0, 1000.0, 1.0) var shield_life_loss_damage := 40.0

@export_category("Shield Audio")
## Per-instance gain for shield impact audio, before the shared FX bus.
@export_range(-24.0, 24.0, 0.5) var shield_hit_volume_db := 14.0
## Per-instance gain for shield break audio, before the shared FX bus.
@export_range(-24.0, 24.0, 0.5) var shield_break_volume_db := 14.0

@onready var respawn_timer: Timer = $RespawnTimer
@onready var original_collision_layer: int = collision_layer
@onready var original_collision_mask: int = collision_mask
@onready var damage_hitbox: Area2D = $Hitbox
@onready var original_damage_hitbox_collision_layer: int = damage_hitbox.collision_layer

var current_health: float
var is_dead := false
var is_eliminated := false
var squash_animation_finished := false
var protection_left := 0.0
var shield_active := false
var _shield_visual_ready := false
var _shield_time_left := 0.0
var _shield_max_health := 100.0
var _shield_health := 0.0
var _shield_visual: AnimatedSprite2D
var _shield_duration_timer: Timer
var _body_alpha_bounds_cache: Dictionary = {}
var hit_animation_active := false
var original_penguin_scale := Vector2.ONE
var water_fall_tween: Tween
var water_splash: Node2D
var water_fall_active := false
var water_fall_modulate := Color.WHITE
var water_landing_position := Vector2.ZERO


@onready var body: AnimatedSprite2D = $Body
@onready var damage_feedback: DamageFeedback = $DamageFeedback
@onready var feet_marker: Marker2D = $FeetMarker
@onready var movement_state_machine: Node = $MovementStateMachine
@onready var player_indicator: Node2D = $PlayerIndicator
@onready var player_label: Label = $PlayerIndicator/Label
@onready var player_arrow: Polygon2D = $PlayerIndicator/Arrow
@onready var weapon_socket: Node2D = $Weapon
@onready var arm: Sprite2D = get_node_or_null("Arm") as Sprite2D
@onready var animation_player: AnimationPlayer = $AnimationPlayer
@onready var dash_audio: AudioStreamPlayer = $DashAudio
@onready var dash_push_audio: AudioStreamPlayer = $DashPushAudio
@onready var death_audio: AudioStreamPlayer = $DeathAudio
@onready var shield_break_audio: AudioStreamPlayer = $ShieldBreakAudio
@onready var shield_hit_audio: AudioStreamPlayer = $ShieldHitAudio
@onready var standing_weapon_position: Vector2 = $Weapon.position
@onready var standing_arm_position: Vector2 = arm.position if arm != null else Vector2.ZERO

var current_weapon: WeaponBase
@export var death_sprite_sheet: Texture2D
var death_animation_active := false
var death_sprite_frames_active := false
var death_visibility_saved := false
var arm_was_visible_before_death := false
var weapon_was_visible_before_death := true
var indicator_was_visible_before_death := true
@export_category("Weapon Attachment")
## Directional hand positions in Weapon socket coordinates. Shared by all equipped weapons.
@export var hand_positions: Resource

func get_weapon_hand_position(direction_name: String) -> Variant:
	return hand_positions.get(direction_name) if hand_positions != null else null

var pending_weapon: WeaponBase
var weapon_change_pending := false
var weapon_attack_ready_at := 0
var empty_weapon_attachment: Node2D

@export_category("Player Identifier")
## Disable to position PlayerIndicator and its children manually.
@export var auto_player_identifier: bool = true
@export_range(12, 48, 1) var identifier_font_size: int = 28
## Space from the top of Body to the triangle tip, in penguin-local pixels.
@export_range(0.0, 50.0, 0.5) var identifier_head_gap: float = 4.0
## Space between the label and triangle, before identifier scaling.
@export_range(0.0, 20.0, 0.5) var identifier_label_gap: float = 2.0
## Fine adjustment in penguin-local coordinates; positive Y moves downward.
@export var identifier_offset := Vector2.ZERO

func _process(_delta: float) -> void:
	update_player_identifier()
	if shield_active:
		_apply_shield_visual_transform()

func update_player_identifier() -> void:
	if not auto_player_identifier or not is_instance_valid(body) or not is_instance_valid(player_indicator):
		return
	var sprite_rect := get_body_display_rect()
	if not sprite_rect.has_area():
		return
	# Both nodes are siblings: Body's transform includes its own scale and offset,
	# while their shared parent scale naturally scales the whole result once.
	var bounds: Rect2 = body.transform * sprite_rect
	if player_arrow.polygon.is_empty():
		return
	if Engine.is_editor_hint() and player_label.text.is_empty():
		player_label.text = "P%d" % (player_index + 1)
	if player_label.get_theme_font_size("font_size") != identifier_font_size:
		player_label.add_theme_font_size_override("font_size", identifier_font_size)
	var label_size := player_label.get_minimum_size()
	var arrow_bounds := Rect2(player_arrow.polygon[0], Vector2.ZERO)
	for vertex in player_arrow.polygon:
		arrow_bounds = arrow_bounds.expand(vertex)
	player_indicator.scale = Vector2.ONE / global_scale.abs().max(Vector2(0.001, 0.001))
	player_indicator.position = Vector2(bounds.get_center().x, bounds.position.y - identifier_head_gap) + identifier_offset
	# Put the triangle tip at the identifier origin, and center the label above it.
	player_arrow.position = Vector2(-arrow_bounds.get_center().x, -arrow_bounds.end.y)
	player_label.size = label_size
	player_label.position = Vector2(-label_size.x * 0.5, -arrow_bounds.size.y - identifier_label_gap - label_size.y)

func get_body_display_rect() -> Rect2:
	if body.sprite_frames == null or not body.sprite_frames.has_animation(body.animation):
		return Rect2()
	var count := body.sprite_frames.get_frame_count(body.animation)
	if count == 0:
		return Rect2()
	var texture := body.sprite_frames.get_frame_texture(body.animation, clampi(body.frame, 0, count - 1))
	if texture == null:
		return Rect2()
	var size := texture.get_size()
	var origin := body.offset - (size * 0.5 if body.centered else Vector2.ZERO)
	if body.flip_h:
		origin.x = -origin.x - size.x
	if body.flip_v:
		origin.y = -origin.y - size.y
	return Rect2(origin, size)


func get_body_art_rect() -> Rect2:
	if body.sprite_frames == null or not body.sprite_frames.has_animation(body.animation):
		return get_body_display_rect()
	var frame_count := body.sprite_frames.get_frame_count(body.animation)
	if frame_count == 0:
		return get_body_display_rect()
	var bounds := Rect2()
	var has_bounds := false
	for frame_index in range(frame_count):
		var texture := body.sprite_frames.get_frame_texture(body.animation, frame_index)
		if texture == null:
			continue
		var frame_size := texture.get_size()
		var origin := body.offset - (frame_size * 0.5 if body.centered else Vector2.ZERO)
		if body.flip_h:
			origin.x = -origin.x - frame_size.x
		if body.flip_v:
			origin.y = -origin.y - frame_size.y
		var alpha_bounds := _get_texture_alpha_bounds(texture)
		var alpha_position := alpha_bounds.position
		if body.flip_h:
			alpha_position.x = frame_size.x - alpha_bounds.end.x
		if body.flip_v:
			alpha_position.y = frame_size.y - alpha_bounds.end.y
		var frame_bounds := Rect2(origin + alpha_position, alpha_bounds.size)
		bounds = frame_bounds if not has_bounds else bounds.merge(frame_bounds)
		has_bounds = true
	return bounds if has_bounds else get_body_display_rect()


func _get_texture_alpha_bounds(texture: Texture2D) -> Rect2:
	if _body_alpha_bounds_cache.has(texture):
		return _body_alpha_bounds_cache[texture]
	var frame_size := texture.get_size()
	var bounds := Rect2(Vector2.ZERO, frame_size)
	var frame_image: Image
	if texture is AtlasTexture:
		var atlas_texture := texture as AtlasTexture
		if atlas_texture.atlas != null:
			var atlas_image := atlas_texture.atlas.get_image()
			if atlas_image != null and not atlas_image.is_empty():
				var region := Rect2i(Vector2i(atlas_texture.region.position), Vector2i(atlas_texture.region.size))
				frame_image = atlas_image.get_region(region)
	else:
		frame_image = texture.get_image()
	if frame_image != null and not frame_image.is_empty():
		var used_rect := frame_image.get_used_rect()
		if used_rect.has_area():
			bounds = Rect2(Vector2(used_rect.position), Vector2(used_rect.size))
	_body_alpha_bounds_cache[texture] = bounds
	return bounds

@export_category("Weapon")
@export var starting_weapon_data: WeaponData
@export var animate_death_on_life_loss: bool = false

var player_index: int
var device: int
var player_input: PlayerInputSource

@export_category("Movement")
@export var base_speed: float = 180.0

# Físicas de hielo
@export var ice_acceleration: float = 400.0
@export var ice_friction: float = 100.0


@export_category("Dash")
@export var dash_speed: float = 650.0
@export var dash_duration: float = 0.18
@export var dash_cooldown: float = 0.8


@export_category("Animation")
@export var p_spriteframes: SpriteFrames:
	set(value):
		p_spriteframes = value
		if Engine.is_editor_hint() and is_node_ready():
			update_editor_preview()
@export var p_autoplay: String:
	set(value):
		p_autoplay = value
		if Engine.is_editor_hint() and is_node_ready():
			update_editor_preview()


var facing: StringName = &"right"

var dash_direction: Vector2 = Vector2.RIGHT
var can_dash := true
var dash_cooldown_left := 0.0
var setup_completed := false
var player_initialized := false
var dash_pose_active := false

func update_editor_preview() -> void:
	if p_spriteframes == null:
		return
	body.sprite_frames = p_spriteframes
	if p_spriteframes.has_animation(p_autoplay):
		body.animation = p_autoplay
	body.stop()

@export_category("Push")
@export var push_speed: float = 470.0
@export var push_friction: float = 600.0
@export_range(0.0, 100.0) var contact_push_speed: float = 72.0
@export_range(0.0, 500.0) var contact_push_acceleration: float = 300.0
@export_range(0.0, 100.0) var respawn_margin: float = 36.0
@export_range(0.0, 150.0) var respawn_clearance: float = 64.0

var is_being_pushed := false
var respawn_position: Vector2
var preferred_respawn_position: Vector2
var spawn_anchors := PackedVector2Array()
var ice_boundary: CollisionPolygon2D
var arena_configured := false


func configure_arena(boundary: CollisionPolygon2D, anchors: PackedVector2Array = PackedVector2Array()) -> void:
	ice_boundary = boundary
	preferred_respawn_position = global_position
	spawn_anchors = anchors
	arena_configured = true
	var safe: Variant = SafeSpawn.find_position(self, boundary, preferred_respawn_position, spawn_anchors, respawn_margin, respawn_clearance)
	if safe != null:
		global_position = safe
		respawn_position = safe
	else:
		respawn_position = preferred_respawn_position
		is_dead = true
		hide()
		respawn_timer.start(0.2)


func play_dash_sound() -> void:
	dash_audio.play()


func play_dash_push_sound() -> void:
	dash_push_audio.play()


func check_arena_bounds() -> void:
	if is_dead or not arena_configured or not is_instance_valid(ice_boundary):
		return

	# Test the penguin's feet against the ice surface in image coordinates.
	# Converting through the polygon also accounts for viewport scaling.
	if Geometry2D.is_point_in_polygon(ice_boundary.to_local(feet_marker.global_position), ice_boundary.polygon):
		return

	lose_life(false, false, false, "fuera_del_hielo", true)

func _ready() -> void:
	original_penguin_scale = scale
	if Engine.is_editor_hint():
		update_editor_preview()
		update_equipment_preview()
		return
	if not body.animation_finished.is_connected(_on_body_animation_finished):
		body.animation_finished.connect(_on_body_animation_finished)
	shield_hit_audio.volume_db = shield_hit_volume_db
	shield_break_audio.volume_db = shield_break_volume_db
	_setup_shield()
	set_health(max_health)
	body.sprite_frames = p_spriteframes
	body.play(p_autoplay)

	movement_state_machine.init(self)
	
	if setup_completed:
		initialize_player()
	update_player_identifier()


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or is_dead:
		return
	if player_input != null:
		player_input.advance_network_frame(delta)

	protection_left = maxf(0.0, protection_left - delta)
	if shield_active:
		_shield_time_left = maxf(0.0, _shield_time_left - delta)
	body.self_modulate.a = 0.5 if protection_left > 0.0 else 1.0
	update_dash_cooldown(delta)

	if is_being_pushed:
		velocity = velocity.move_toward(
			Vector2.ZERO,
			push_friction * delta
		)

		move_and_slide()

		if velocity.length() < 10.0:
			velocity = Vector2.ZERO
			is_being_pushed = false
			movement_state_machine.change_state(&"Idle")
		
		check_arena_bounds()
		return

	movement_state_machine.physics_update(delta)
	

	var is_dashing: bool = (
		movement_state_machine.current_state != null
		and movement_state_machine.current_state.name == &"Dash"
	)

	var intended_velocity := velocity
	move_and_slide()

	if is_dashing:
		check_dash_impact()
	else:
		check_contact_push(intended_velocity, delta)
		
	check_arena_bounds()


func get_input_direction() -> Vector2:
	if player_input == null:
		return Vector2.ZERO
	return player_input.get_direction_vector()


func is_input_action_pressed(action: StringName) -> bool:
	return player_input != null and player_input.is_action_pressed(action)


func is_input_action_just_pressed(action: StringName) -> bool:
	return player_input != null and player_input.is_action_just_pressed(action)


func is_input_action_just_released(action: StringName) -> bool:
	return player_input != null and player_input.is_action_just_released(action)


func capture_network_input_frame() -> Dictionary:
	if player_input == null:
		return {}
	return player_input.capture_network_frame()


func apply_network_input_frame(frame: Dictionary) -> void:
	if player_input == null:
		player_input = PlayerInputSource.new(device)
	player_input.apply_network_frame(frame)


func apply_authoritative_transform(snapshot: Dictionary, locally_controlled: bool) -> void:
	var correction := Vector2.ZERO
	var authoritative_position: Variant = snapshot.get("position", global_position)
	if authoritative_position is Vector2:
		correction = authoritative_position - global_position
		if correction.length() > 180.0:
			global_position = authoritative_position
		else:
			global_position += correction * (0.25 if locally_controlled else 0.7)
	var authoritative_velocity: Variant = snapshot.get("velocity", velocity)
	if authoritative_velocity is Vector2:
		velocity = authoritative_velocity
	var authoritative_facing := StringName(str(snapshot.get("facing", facing)))
	var facing_changed := authoritative_facing != facing
	if facing_changed:
		facing = authoritative_facing
		if arm != null:
			arm.visible = facing == &"right"
	var authoritative_state := StringName(str(snapshot.get("movement_state", "")))
	if not authoritative_state.is_empty() and movement_state_machine.current_state != null:
		var current_state_name := StringName(str(movement_state_machine.current_state.name))
		if current_state_name != authoritative_state and (not locally_controlled or correction.length() > 32.0):
			movement_state_machine.change_state(authoritative_state)
		elif facing_changed:
			play_animation(StringName(String(current_state_name).to_lower()))
	var authoritative_aim: Variant = snapshot.get("aim_direction", Vector2.ZERO)
	if authoritative_aim is Vector2 and authoritative_aim != Vector2.ZERO and is_instance_valid(current_weapon):
		current_weapon.set_aim_direction(authoritative_aim)


# -------------------------
# ICE MOVEMENT
# -------------------------

func apply_ice_movement(input_dir: Vector2, delta: float) -> void:
	var target_velocity := input_dir * base_speed

	velocity = velocity.move_toward(
		target_velocity,
		ice_acceleration * delta
	)


func apply_ice_friction(delta: float) -> void:
	velocity = velocity.move_toward(
		Vector2.ZERO,
		ice_friction * delta
	)


# -------------------------
# DIRECTION / ANIMATION
# -------------------------

func update_facing(input_dir: Vector2) -> void:
	if input_dir == Vector2.ZERO:
		return
	# Keep the penguin and hammer facing together until the swing finishes.
	# Movement still receives input independently of facing.
	if current_weapon is MeleeWeapon and current_weapon.swing_time_left > 0.0:
		return

	# Equal 45-degree sectors also work with analog stick input.
	var sector := posmod(roundi(input_dir.angle() / (PI / 4.0)), 8)
	var directions: Array[StringName] = [
		&"right", &"down_right", &"down", &"down_left",
		&"left", &"up_left", &"up", &"up_right",
	]
	if is_instance_valid(current_weapon):
		# Keep the 8-way artwork, but preserve the analog angle for attacks.
		current_weapon.set_aim_direction(input_dir)
	facing = directions[sector]
	if arm != null:
		arm.visible = facing == &"right"


func has_body_animation(animation_name: String) -> bool:
	return body.sprite_frames.has_animation(animation_name) and body.sprite_frames.get_frame_count(animation_name) > 0


func play_animation(state: StringName) -> void:
	if hit_animation_active and state != &"hit":
		return
	var animation_name := String(state) + "_" + String(facing)
	var requested_animation := animation_name
	# Existing cardinal left animations use right-facing artwork.
	body.flip_h = facing == &"left"
	var direction_name := String(facing)
	if direction_name.contains("_") and not has_body_animation(animation_name):
		var mirrored_direction := direction_name.replace("left", "right") if direction_name.ends_with("left") else direction_name.replace("right", "left")
		var mirrored_animation := String(state) + "_" + mirrored_direction
		if has_body_animation(mirrored_animation):
			animation_name = mirrored_animation
			body.flip_h = true
		else:
			# Keep the same action when diagonal artwork is missing.
			animation_name = String(state) + "_" + direction_name.get_slice("_", 0)
	if not has_body_animation(animation_name):
		if state == &"hit":
			return
		animation_name = p_autoplay
		body.flip_h = false
	if state == &"hit":
		hit_animation_active = true
	var timeline_name := requested_animation if animation_player.has_animation(requested_animation) else animation_name
	if state == &"dash" and animation_player.has_animation(timeline_name):
		# One timeline owns body frames and attachment positions during the dash.
		dash_pose_active = true
		body.stop()
		var clip := animation_player.get_animation(timeline_name)
		animation_player.play(timeline_name, -1, clip.length / maxf(dash_duration, 0.001))
		animation_player.advance(0.0)
		return

	stop_dash_animation()
	if body.animation != animation_name or not body.is_playing():
		body.play(animation_name)


func advance_dash_animation(delta: float) -> void:
	if animation_player.is_playing():
		animation_player.advance(delta)


func stop_dash_animation() -> void:
	if not dash_pose_active:
		return
	dash_pose_active = false
	animation_player.stop()
	weapon_socket.position = standing_weapon_position
	if is_instance_valid(current_weapon):
		current_weapon.restore_directional_layer()
	if arm != null:
		arm.position = standing_arm_position
	if weapon_change_pending:
		apply_weapon_change()


# -------------------------
# DASH COOLDOWN
# -------------------------

func start_dash_cooldown() -> void:
	can_dash = false
	dash_cooldown_left = dash_cooldown
	


func update_dash_cooldown(delta: float) -> void:
	
	if can_dash:
		return

	dash_cooldown_left -= delta

	if dash_cooldown_left <= 0.0:
		can_dash = true

func setup(
	p_player_index: int,
	p_device: int,
) -> void:

	player_index = p_player_index
	device = p_device
	player_input = PlayerInputSource.new(p_device)
	setup_completed = true

	if is_node_ready():
		initialize_player()
		
func initialize_player() -> void:
	if player_initialized:
		return

	player_initialized = true
	add_to_group("active_penguins")

	apply_player_identity()
	current_weapon = weapon_socket.get_node_or_null("EquippedWeapon") as WeaponBase
	if current_weapon != null:
		current_weapon.wielder = self
		var data := starting_weapon_data if starting_weapon_data != null else current_weapon.default_weapon_data
		if data != null:
			current_weapon.setup(device, data)

## Returns true when accepted. During a dash, replacement waits for its timeline to end.
## Call deferred from physics overlap signals (for example, a pickup's body_entered).
func equip_weapon(scene: PackedScene, data_override: WeaponData = null) -> bool:
	if not is_node_ready() or is_dead or is_eliminated or scene == null:
		return false
	var candidate := scene.instantiate()
	if not candidate is WeaponBase:
		candidate.free()
		return false
	var data: WeaponData = data_override if data_override != null else candidate.default_weapon_data
	if data == null or (candidate is RangedWeapon and not data is RangedWeaponData) or (candidate is MeleeWeapon and not data is MeleeWeaponData):
		candidate.free()
		return false
	candidate.default_weapon_data = data
	queue_weapon_change(candidate)
	return true

func unequip_weapon() -> bool:
	if not is_node_ready() or is_dead or is_eliminated:
		return false
	queue_weapon_change(null)
	return true

func queue_weapon_change(candidate: WeaponBase) -> void:
	if is_instance_valid(pending_weapon):
		pending_weapon.free()
	pending_weapon = candidate
	weapon_change_pending = true
	if not dash_pose_active:
		apply_weapon_change()

func apply_weapon_change() -> void:
	weapon_change_pending = false
	var candidate := pending_weapon
	pending_weapon = null
	if is_dead or is_eliminated:
		if is_instance_valid(candidate):
			candidate.free()
		return
	var direction := Vector2.RIGHT.rotated(WeaponBase.POSE_DIRECTIONS.find(String(facing)) * PI / 4.0)
	var cooldown := maxf(0.0, (weapon_attack_ready_at - Time.get_ticks_msec()) / 1000.0)
	if is_instance_valid(current_weapon):
		direction = current_weapon.aim_direction
		cooldown = maxf(cooldown, current_weapon.attack_cooldown.time_left)
		if current_weapon is MeleeWeapon and current_weapon.swing_time_left > 0.0:
			cooldown = maxf(cooldown, current_weapon.swing_time_left + current_weapon.get_attack_cooldown())
		if current_weapon.has_method("cancel_attack"):
			current_weapon.cancel_attack()
		current_weapon.process_mode = Node.PROCESS_MODE_DISABLED
		weapon_socket.remove_child(current_weapon)
		current_weapon.queue_free()
	weapon_attack_ready_at = Time.get_ticks_msec() + ceili(cooldown * 1000.0)
	if is_instance_valid(empty_weapon_attachment):
		empty_weapon_attachment.free()
		empty_weapon_attachment = null
	current_weapon = candidate
	animation_player.clear_caches()
	if current_weapon == null:
		# Keep existing dash layer tracks valid while the character is unarmed.
		empty_weapon_attachment = Node2D.new()
		empty_weapon_attachment.name = "EquippedWeapon"
		weapon_socket.add_child(empty_weapon_attachment)
		return
	current_weapon.name = "EquippedWeapon"
	current_weapon.wielder = self
	weapon_socket.add_child(current_weapon)
	current_weapon.setup(device, current_weapon.default_weapon_data)
	current_weapon.set_aim_direction(direction)
	if cooldown > 0.0:
		current_weapon.can_attack = false
		current_weapon.attack_cooldown.start(cooldown)

func _exit_tree() -> void:
	if is_instance_valid(pending_weapon):
		pending_weapon.free()

func apply_player_identity() -> void:
	var color: Color = PlayerManager.get_player_color(player_index)
	modulate = Color.WHITE
	apply_equipment_color(color)
	player_label.text = "P%d" % (player_index + 1)
	player_label.add_theme_color_override(
		"font_color",
		color
	)

	player_label.add_theme_color_override(
		"font_outline_color",
		Color.BLACK
	)

	player_label.add_theme_constant_override(
		"outline_size",
		3
	)
	
	player_arrow.color = color
	#Resolver color para identificar al jugador

func apply_equipment_color(color: Color) -> void:
	if equipment_palette == null:
		return
	player_palette_instance = equipment_palette.duplicate() as ShaderMaterial
	player_palette_instance.set_shader_parameter("damage_flash", 0.0)
	player_palette_instance.set_shader_parameter("player_color", color)
	player_palette_instance.set_shader_parameter("preserve_original", false)
	body.material = player_palette_instance
	for path in equipment_sprite_paths:
		var equipment_sprite := get_node_or_null(path) as CanvasItem
		if equipment_sprite != null:
			equipment_sprite.material = player_palette_instance

func update_equipment_preview() -> void:
	if preview_equipment_color:
		apply_equipment_color(equipment_preview_color)
	elif player_palette_instance != null:
		if body.material == player_palette_instance:
			body.material = null
		for path in equipment_sprite_paths:
			var equipment_sprite := get_node_or_null(path) as CanvasItem
			if equipment_sprite != null and equipment_sprite.material == player_palette_instance:
				equipment_sprite.material = null
		player_palette_instance = null
	
	
func check_dash_impact() -> void:
	for i in range(get_slide_collision_count()):
		var collision := get_slide_collision(i)
		var other := collision.get_collider() as Penguin

		if other == null or other == self:
			continue

		# Solo empujar si el rival está frente a la embestida.
		if dash_direction.dot(-collision.get_normal()) <= 0.1:
			continue

		other.receive_push(dash_direction)
		play_dash_push_sound()

		velocity = Vector2.ZERO
		movement_state_machine.change_state(&"Idle")
		return



func check_contact_push(intended_velocity: Vector2, delta: float) -> void:
	for index in range(get_slide_collision_count()):
		var collision := get_slide_collision(index)
		var other := collision.get_collider() as Penguin
		if other == null or other == self:
			continue
		var direction := -collision.get_normal()
		var closing_speed := (intended_velocity - other.velocity).dot(direction)
		if closing_speed > 10.0:
			other.receive_contact_push(direction, closing_speed, delta)


func receive_contact_push(direction: Vector2, closing_speed: float, delta: float) -> void:
	if is_dead or is_eliminated or protection_left > 0.0 or is_being_pushed:
		return
	var limit := minf(contact_push_speed, closing_speed * 0.5) / maxf(mass, 0.1)
	var current := velocity.dot(direction)
	if current < limit:
		velocity += direction * minf(limit - current, contact_push_acceleration * maxf(delta, 0.0) / maxf(mass, 0.1))

func receive_push(direction: Vector2, strength: float = -1.0) -> void:
	if is_dead or protection_left > 0.0:
		return
	var speed := push_speed if strength < 0.0 else strength
	if speed <= 0.0 or direction.is_zero_approx():
		return
	movement_state_machine.change_state(&"Idle")
	is_being_pushed = true
	velocity = direction.normalized() * speed / maxf(mass, 0.1)


# Shared entry point for projectile, melee, and future environmental damage.
func receive_damage(amount: float, source: Node2D = null, direction: Vector2 = Vector2.ZERO, shield_damage: float = -1.0) -> bool:
	if is_dead or protection_left > 0.0 or amount <= 0.0 or source == self:
		return false
	if shield_active:
		_absorb_shield_damage(shield_damage if shield_damage >= 0.0 else amount)
		# A shield blocks health damage, but the hit still connects physically.
		return true
	set_health(current_health - amount)
	damage_feedback.play_hit_sound()
	if current_health <= 0.0:
		var source_label := _describe_damage_source(source)
		lose_life(true, false, false, "daño_recibido fuente=%s cantidad=%.1f" % [source_label, amount])
	else:
		if direction.is_zero_approx() and is_instance_valid(source):
			direction = global_position - source.global_position
		damage_feedback.play(direction)
		play_animation(&"hit")
	return true


func _describe_damage_source(source: Node2D) -> String:
	if not is_instance_valid(source):
		return "desconocida"
	if source is Penguin:
		var attacker := source as Penguin
		return "P%d/%s" % [attacker.player_index + 1, attacker.name]
	return "%s/%s" % [source.get_class(), source.name]


func set_health(value: float) -> void:
	current_health = clampf(value, 0.0, max_health)
	health_changed.emit(current_health, max_health)


func lose_life(from_damage: bool = false, squashed: bool = false, bypass_shield: bool = false, cause: String = "sin_especificar", fell_in_water: bool = false) -> void:
	if is_dead:
		return
	if shield_active and (from_damage or squashed) and not bypass_shield:
		_absorb_shield_damage(shield_life_loss_damage)
		return
	var position_at_death := global_position
	var feet_at_death := feet_marker.global_position if is_instance_valid(feet_marker) else global_position
	var lives_before := PlayerManager.get_lives(player_index)
	_clear_shield()
	# Set the guard before signals/overlaps can cause a second death this frame.
	is_dead = true
	hit_animation_active = false
	damage_feedback.reset()
	set_health(0.0)
	PlayerManager.lose_life(player_index)
	var lives_after := PlayerManager.get_lives(player_index)
	print("[VIDA PERDIDA] P%d | causa=%s | vidas=%d->%d | pos=%s | pies=%s | dispositivo=%d" % [
		player_index + 1,
		cause,
		lives_before,
		lives_after,
		str(position_at_death),
		str(feet_at_death),
		device
	])
	velocity = Vector2.ZERO
	is_being_pushed = false
	movement_state_machine.change_state(&"Idle")
	set_deferred("collision_layer", 0)
	set_deferred("collision_mask", 0)
	damage_hitbox.set_deferred("collision_layer", 0)
	if is_instance_valid(current_weapon):
		if current_weapon.has_method("cancel_attack"):
			current_weapon.cancel_attack()
		current_weapon.can_attack = false
		current_weapon.process_mode = Node.PROCESS_MODE_DISABLED
	if fell_in_water:
		_play_water_fall()
	elif squashed:
		squash_animation_finished = false
		death_visibility_saved = true
		arm_was_visible_before_death = is_instance_valid(arm) and arm.visible
		weapon_was_visible_before_death = weapon_socket.visible
		indicator_was_visible_before_death = player_indicator.visible
		weapon_socket.hide()
		player_indicator.hide()
		if is_instance_valid(arm):
			arm.hide()
		body.visible = true
		var foot_offset := feet_marker.global_position.y - global_position.y
		var squash_ratio := 0.035
		var squash_target_scale := Vector2(scale.x, scale.y * squash_ratio)
		var squash_target_position := global_position + Vector2(0.0, foot_offset * (1.0 - squash_ratio))
		var squash_tween := create_tween()
		squash_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
		squash_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		squash_tween.tween_property(self, "global_position", squash_target_position, squash_animation_duration)
		squash_tween.parallel().tween_property(self, "scale", squash_target_scale, squash_animation_duration)
		squash_tween.finished.connect(_on_squash_tween_finished, CONNECT_ONE_SHOT)
	elif (from_damage or animate_death_on_life_loss) and death_sprite_sheet != null:
		death_visibility_saved = true
		arm_was_visible_before_death = is_instance_valid(arm) and arm.visible
		weapon_was_visible_before_death = weapon_socket.visible
		indicator_was_visible_before_death = player_indicator.visible
		weapon_socket.hide()
		player_indicator.hide()
		if is_instance_valid(arm):
			arm.hide()
		body.visible = true
		death_animation_active = true
		play_death_animation()
		death_audio.play()
	else:
		hide()
	if PlayerManager.get_lives(player_index) <= 0:
		is_eliminated = true
		eliminated.emit(player_index)
	else:
		var delay := water_respawn_delay if fell_in_water else respawn_delay
		respawn_timer.start(maxf(delay, squash_animation_duration) if squashed else delay)


func _on_squash_tween_finished() -> void:
	squash_animation_finished = true
	if is_dead:
		hide()
	squash_finished.emit()


func activate_shield(duration: float, max_health: float = 100.0, hide_until_formed: bool = false) -> void:
	if not is_node_ready() or is_dead or is_eliminated:
		return
	if not is_instance_valid(_shield_visual):
		_setup_shield()
	shield_active = true
	_shield_time_left = maxf(duration, 0.1)
	_shield_max_health = maxf(max_health, 1.0)
	_shield_health = _shield_max_health
	_shield_visual_ready = not hide_until_formed
	shield_break_audio.stop()
	_shield_visual.show()
	_shield_visual.speed_scale = 0.0
	_shield_visual.play(&"integridad")
	_shield_visual.frame = 0
	if hide_until_formed:
		_shield_visual.hide()
	_shield_duration_timer.start(_shield_time_left)


func reveal_shield() -> void:
	if not is_instance_valid(_shield_visual):
		return
	_shield_visual_ready = true
	if not shield_active:
		if _shield_visual.animation == &"rotura" and _shield_visual.is_playing():
			_shield_visual.show()
		return
	_shield_visual.animation = &"integridad"
	_shield_visual.speed_scale = 0.0
	_shield_visual.frame = _get_shield_damage_frame()
	_shield_visual.show()


func _setup_shield() -> void:
	if not is_instance_valid(_shield_visual):
		var shield_frames := SpriteFrames.new()
		shield_frames.add_animation(&"integridad")
		shield_frames.set_animation_loop(&"integridad", false)
		shield_frames.set_animation_speed(&"integridad", 1.0)
		shield_frames.add_animation(&"rotura")
		shield_frames.set_animation_loop(&"rotura", false)
		shield_frames.set_animation_speed(&"rotura", shield_break_animation_fps)
		var columns := maxi(shield_damage_columns, 1)
		var rows := maxi(shield_damage_rows, 1)
		var frame_count := columns * rows
		var break_start := clampi(shield_break_animation_start_frame, 1, frame_count - 1)
		for frame_index in range(frame_count):
			var atlas_frame := AtlasTexture.new()
			atlas_frame.atlas = shield_damage_sheet
			atlas_frame.filter_clip = true
			var column := frame_index % columns
			var row := floori(float(frame_index) / float(columns))
			var origin := shield_damage_margin + Vector2i(column, row) * (shield_damage_cell_size + shield_damage_separation)
			atlas_frame.region = Rect2(origin, shield_damage_cell_size)
			if frame_index < break_start:
				shield_frames.add_frame(&"integridad", atlas_frame)
			else:
				shield_frames.add_frame(&"rotura", atlas_frame)
		_shield_visual = AnimatedSprite2D.new()
		_shield_visual.name = "ShieldVisual"
		_shield_visual.sprite_frames = shield_frames
		_shield_visual.animation = &"integridad"
		_shield_visual.speed_scale = 0.0
		_shield_visual.hide()
		add_child(_shield_visual)
		_shield_visual.animation_finished.connect(_on_shield_animation_finished)
	if not is_instance_valid(_shield_duration_timer):
		_shield_duration_timer = Timer.new()
		_shield_duration_timer.name = "ShieldDurationTimer"
		_shield_duration_timer.one_shot = true
		_shield_duration_timer.timeout.connect(_on_shield_duration_timeout)
		add_child(_shield_duration_timer)
	_apply_shield_visual_transform()


func _apply_shield_visual_transform() -> void:
	if not is_instance_valid(_shield_visual):
		return
	var inherited_scale := global_scale.abs().max(Vector2(0.001, 0.001))
	var frame_size := Vector2(shield_damage_cell_size).max(Vector2.ONE)
	_shield_visual.position = _get_shield_visual_position()
	_shield_visual.scale = (_get_shield_visual_world_size() / frame_size) / inherited_scale
	_shield_visual.z_index = shield_visual_z_index


func fit_shield_form_effect(effect: AnimatedSprite2D) -> void:
	if not is_instance_valid(effect) or effect.sprite_frames == null:
		return
	var animation := effect.animation
	var frame_count := effect.sprite_frames.get_frame_count(animation)
	if frame_count <= 0:
		return
	var texture := effect.sprite_frames.get_frame_texture(animation, 0)
	if texture == null:
		return
	var inherited_scale := global_scale.abs().max(Vector2(0.001, 0.001))
	effect.position = _get_shield_visual_position()
	effect.scale = (_get_shield_visual_world_size() / texture.get_size()) / inherited_scale


func _get_shield_visual_position() -> Vector2:
	var inherited_scale := global_scale.abs().max(Vector2(0.001, 0.001))
	var body_bounds := body.transform * get_body_art_rect()
	return body_bounds.get_center() + shield_visual_offset / inherited_scale


func _get_shield_visual_world_size() -> Vector2:
	var inherited_scale := global_scale.abs().max(Vector2(0.001, 0.001))
	var body_bounds := body.transform * get_body_art_rect()
	var body_world_size := body_bounds.size * inherited_scale
	var body_diameter := maxf(body_world_size.x, body_world_size.y)
	return Vector2.ONE * body_diameter * shield_coverage_multiplier * shield_visual_scale


func _absorb_shield_damage(amount: float) -> void:
	if not shield_active:
		return
	shield_hit_audio.play()
	_shield_health = maxf(0.0, _shield_health - maxf(amount, 0.0))
	if _shield_health <= 0.0:
		shield_active = false
		_shield_time_left = 0.0
		_shield_duration_timer.stop()
		_shield_visual.visible = _shield_visual_ready
		_shield_visual.speed_scale = 1.0
		_shield_visual.play(&"rotura")
		shield_break_audio.play()
		return
	_shield_visual.speed_scale = 0.0
	_shield_visual.play(&"integridad")
	_shield_visual.frame = _get_shield_damage_frame()


func _get_shield_damage_frame() -> int:
	var total_frames := maxi(shield_damage_columns * shield_damage_rows, 2)
	var integrity_frames := clampi(shield_break_animation_start_frame, 1, total_frames - 1)
	var damage_fraction := 1.0 - clampf(_shield_health / maxf(_shield_max_health, 1.0), 0.0, 1.0)
	return clampi(floori(damage_fraction * integrity_frames), 0, integrity_frames - 1)


func _on_shield_duration_timeout() -> void:
	shield_active = false
	_shield_time_left = 0.0
	if is_instance_valid(_shield_visual) and _shield_visual.animation != &"rotura":
		_shield_visual.hide()


func _on_shield_animation_finished() -> void:
	if is_instance_valid(_shield_visual) and _shield_visual.animation == &"rotura":
		_shield_visual.hide()
		_shield_visual_ready = false


func _clear_shield() -> void:
	shield_active = false
	_shield_visual_ready = false
	_shield_time_left = 0.0
	if is_instance_valid(_shield_duration_timer):
		_shield_duration_timer.stop()
	if is_instance_valid(_shield_visual):
		_shield_visual.hide()
	if is_instance_valid(shield_break_audio):
		shield_break_audio.stop()


func _on_respawn_timer_timeout() -> void:
	if is_eliminated:
		return
	if arena_configured and is_instance_valid(ice_boundary):
		var safe: Variant = SafeSpawn.find_position(self, ice_boundary, preferred_respawn_position, spawn_anchors, respawn_margin, respawn_clearance)
		if safe == null:
			respawn_timer.start(0.2)
			return
		respawn_position = safe
	stop_water_fall()
	death_animation_active = false
	death_audio.stop()
	if death_sprite_frames_active:
		body.sprite_frames = p_spriteframes
		body.visible = true
		death_sprite_frames_active = false
	if death_visibility_saved:
		player_indicator.visible = indicator_was_visible_before_death
		weapon_socket.visible = weapon_was_visible_before_death
		if is_instance_valid(arm):
			arm.visible = arm_was_visible_before_death
		death_visibility_saved = false
	damage_feedback.reset()
	weapon_attack_ready_at = 0
	global_position = respawn_position
	scale = original_penguin_scale
	velocity = Vector2.ZERO
	is_being_pushed = false
	can_dash = true
	dash_cooldown_left = 0.0
	movement_state_machine.change_state(&"Idle")
	set_health(max_health)
	protection_left = respawn_protection
	body.self_modulate.a = 0.5 if protection_left > 0.0 else 1.0
	set_deferred("collision_layer", original_collision_layer)
	set_deferred("collision_mask", original_collision_mask)
	damage_hitbox.set_deferred("collision_layer", original_damage_hitbox_collision_layer)
	if is_instance_valid(current_weapon):
		current_weapon.attack_cooldown.stop()
		current_weapon.can_attack = true
		current_weapon.process_mode = Node.PROCESS_MODE_INHERIT
	is_dead = false
	show()


func play_death_animation() -> void:
	const FRAME_SIZE := 280
	var death_frames := SpriteFrames.new()
	var row_for_direction := {
		&"up": 0,
		&"down": 1,
		&"right": 2,
		&"up_right": 3,
		&"down_right": 4,
	}
	for direction in row_for_direction:
		var animation_name := StringName("death_" + String(direction))
		death_frames.add_animation(animation_name)
		death_frames.set_animation_loop(animation_name, false)
		death_frames.set_animation_speed(animation_name, 10.0)
		var row: int = row_for_direction[direction]
		for column in range(4):
			var frame := AtlasTexture.new()
			frame.atlas = death_sprite_sheet
			frame.region = Rect2(column * FRAME_SIZE, row * FRAME_SIZE, FRAME_SIZE, FRAME_SIZE)
			death_frames.add_frame(animation_name, frame)
	body.sprite_frames = death_frames
	death_sprite_frames_active = true
	var animation_name := &"death_up"
	body.flip_h = false
	match facing:
		&"down":
			animation_name = &"death_down"
		&"right":
			animation_name = &"death_right"
		&"left":
			animation_name = &"death_right"
			body.flip_h = true
		&"up_right":
			animation_name = &"death_up_right"
		&"up_left":
			animation_name = &"death_up_right"
			body.flip_h = true
		&"down_right":
			animation_name = &"death_down_right"
		&"down_left":
			animation_name = &"death_down_right"
			body.flip_h = true
	body.play(animation_name)


func _on_body_animation_finished() -> void:
	if hit_animation_active:
		hit_animation_active = false
		if movement_state_machine.current_state != null:
			var state_name := StringName(String(movement_state_machine.current_state.name).to_lower())
			play_animation(state_name)
		return
	if death_animation_active:
		death_animation_active = false
		hide()


func rebind_device(new_device: int) -> void:
	device = new_device
	if player_input == null:
		player_input = PlayerInputSource.new(new_device)
	else:
		player_input.set_local_device(new_device)
	if is_instance_valid(current_weapon):
		current_weapon.device = new_device

func _play_water_fall() -> void:
	water_fall_active = true
	water_fall_modulate = modulate
	death_visibility_saved = true
	arm_was_visible_before_death = is_instance_valid(arm) and arm.visible
	weapon_was_visible_before_death = weapon_socket.visible
	indicator_was_visible_before_death = player_indicator.visible
	player_indicator.hide()
	body.show()
	var feet_position := feet_marker.global_position
	water_landing_position = _find_water_landing_position(feet_position)
	var landing_position := global_position + water_landing_position - feet_position
	water_splash = WaterSplash.new()
	get_parent().add_child(water_splash)
	water_splash.global_position = water_landing_position
	water_splash.z_index = z_index + 2
	water_splash.hide()
	water_splash.set_process(false)
	var foot_offset := feet_position.y - global_position.y
	var fall_position := landing_position + Vector2(0.0, foot_offset * 0.55 + 14.0)
	water_fall_tween = create_tween()
	water_fall_tween.set_pause_mode(Tween.TWEEN_PAUSE_BOUND)
	water_fall_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	water_fall_tween.tween_property(self, "global_position", landing_position, 0.2)
	water_fall_tween.tween_callback(_show_water_splash)
	water_fall_tween.tween_property(self, "global_position", fall_position, 0.8)
	water_fall_tween.parallel().tween_property(self, "scale", original_penguin_scale * Vector2(0.65, 0.45), 0.8)
	water_fall_tween.parallel().tween_property(self, "modulate:a", 0.0, 0.65).set_delay(0.2)
	water_fall_tween.tween_callback(_finish_water_fall)

func _show_water_splash() -> void:
	if water_fall_active and is_instance_valid(water_splash):
		water_splash.show()
		water_splash.set_process(true)

func _find_water_landing_position(feet_position: Vector2) -> Vector2:
	if not arena_configured or not is_instance_valid(ice_boundary):
		return feet_position + Vector2(0.0, water_landing_clearance)
	var polygon := SafeSpawn.world_polygon(ice_boundary)
	if polygon.size() < 3 or _is_water_landing_position(feet_position, polygon):
		return feet_position
	var nearest := polygon[0]
	var outward := Vector2.DOWN
	var nearest_distance := INF
	for index in range(polygon.size()):
		var start := polygon[index]
		var end := polygon[(index + 1) % polygon.size()]
		var point := Geometry2D.get_closest_point_to_segment(feet_position, start, end)
		var distance := feet_position.distance_squared_to(point)
		if distance >= nearest_distance:
			continue
		nearest = point
		nearest_distance = distance
		outward = (end - start).orthogonal().normalized()
		if Geometry2D.is_point_in_polygon(nearest + outward * 0.5, polygon):
			outward = -outward
	var best := feet_position
	var best_distance := INF
	for angle in [0.0, -PI / 8.0, PI / 8.0, -PI / 4.0, PI / 4.0, -PI / 2.0, PI / 2.0]:
		var direction := outward.rotated(angle)
		for step in range(1, 161):
			var candidate := nearest + direction * float(step * 4)
			if not _is_water_landing_position(candidate, polygon):
				continue
			var distance := candidate.distance_squared_to(feet_position)
			if distance < best_distance:
				best = candidate
				best_distance = distance
			break
	if best_distance < INF:
		return best
	return nearest + outward * 640.0

func _is_water_landing_position(point: Vector2, polygon: PackedVector2Array) -> bool:
	if water_mask_image == null:
		water_mask_image = WATER_MASK.get_image()
		if water_mask_image != null:
			if water_mask_image.is_compressed():
				water_mask_image.decompress()
			water_mask_image.convert(Image.FORMAT_L8)
	for offset in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN, Vector2(-0.707, -0.707), Vector2(0.707, -0.707), Vector2(-0.707, 0.707), Vector2(0.707, 0.707)]:
		var sample: Vector2 = point + offset * Vector2(water_landing_clearance, water_landing_clearance * 0.5)
		if Geometry2D.is_point_in_polygon(sample, polygon):
			return false
		if water_mask_image == null or not is_instance_valid(ice_boundary):
			continue
		var pixel := Vector2i(ice_boundary.to_local(sample))
		if Rect2i(Vector2i.ZERO, water_mask_image.get_size()).has_point(pixel):
			if water_mask_image.get_pixelv(pixel).r < 0.95:
				return false
	return true

func _finish_water_fall() -> void:
	if water_fall_active and is_dead:
		hide()
		water_fall_completed.emit()

func stop_water_fall() -> void:
	if not water_fall_active:
		return
	if water_fall_tween != null and water_fall_tween.is_valid():
		water_fall_tween.kill()
	if is_instance_valid(water_splash):
		water_splash.queue_free()
	modulate = water_fall_modulate
	scale = original_penguin_scale
	water_fall_active = false
