extends Node2D
class_name HarpoonProjectile

const RANGE_COMPLETION_EPSILON := 0.01

@onready var body: AnimatedSprite2D = $Body
@onready var rope_outline: Line2D = $RopeOutline
@onready var rope: Line2D = $Rope

var harpoon_weapon: Node2D
var wielder: Penguin
var flight_direction := Vector2.RIGHT
var max_range := 176.0
var traveled := 0.0
var flight_speed := 640.0
var return_speed := 800.0
var return_timeout := 2.0
var return_elapsed := 0.0
var pull_strength := 210.0
var damage := 40.0
var shield_damage := -1.0
var collision_mask := 1
var returning := false
var rope_anchor_offset := Vector2.ZERO
var hit_shape := CircleShape2D.new()
@export_flags_2d_physics var pullable_collision_mask: int = FieldReward.HARPOON_PULLABLE_LAYER
var point_blank_radius := 36.0
var _point_blank_checked := false


func _ready() -> void:
	for line in [rope_outline, rope]:
		line.set_as_top_level(true)
		line.global_transform = Transform2D.IDENTITY


func launch(
	p_weapon: Node2D,
	p_wielder: Penguin,
	start_position: Vector2,
	p_direction: Vector2,
	frames: SpriteFrames,
	p_radius: float,
	p_point_blank_radius: float,
	p_range: float,
	p_speed: float,
	p_return_speed: float,
	p_return_timeout: float,
	p_pull_strength: float,
	p_damage: float,
	p_shield_damage: float,
	p_collision_mask: int,
	p_rope_anchor_offset: Vector2
) -> void:
	harpoon_weapon = p_weapon
	wielder = p_wielder
	flight_direction = p_direction.normalized()
	max_range = p_range
	flight_speed = p_speed
	return_speed = p_return_speed
	return_timeout = maxf(p_return_timeout, 0.0)
	return_elapsed = 0.0
	pull_strength = p_pull_strength
	damage = p_damage
	shield_damage = p_shield_damage
	collision_mask = p_collision_mask
	rope_anchor_offset = p_rope_anchor_offset
	hit_shape.radius = p_radius
	point_blank_radius = maxf(p_point_blank_radius, 0.0)
	_point_blank_checked = false
	set_as_top_level(true)
	global_position = start_position
	global_scale = p_weapon.global_scale
	body.sprite_frames = frames
	body.play(_idle_animation_name(flight_direction))
	show()
	_update_rope()


func _physics_process(delta: float) -> void:
	if not is_instance_valid(wielder) or not is_instance_valid(harpoon_weapon) or wielder.is_dead:
		queue_free()
		return
	if returning:
		return_to_hand(delta)
		_update_rope()
		return
	if not _point_blank_checked:
		_point_blank_checked = true
		var nearby_penguin := find_target(wielder.global_position, point_blank_radius, true)
		if nearby_penguin != null:
			global_position = nearby_penguin.global_position
			hook_target(nearby_penguin)
			_begin_return()
			_update_rope()
			return
	var remaining_range := max_range - traveled
	if remaining_range <= RANGE_COMPLETION_EPSILON:
		traveled = max_range
		_begin_return()
		_update_rope()
		return
	var step := minf(flight_speed * delta, remaining_range)
	if step <= 0.0:
		_begin_return()
		_update_rope()
		return
	var start_position := global_position
	var next_position := start_position + flight_direction * step
	var target: Node2D
	var hit_position := next_position
	var sample_count := maxi(ceili(step / maxf(hit_shape.radius * 0.5, 1.0)), 1)
	for sample_index in range(sample_count + 1):
		var sample_position := start_position.lerp(next_position, float(sample_index) / float(sample_count))
		target = find_target(sample_position)
		if target != null:
			hit_position = sample_position
			break
	global_position = hit_position
	traveled = minf(traveled + start_position.distance_to(hit_position), max_range)
	_update_rope()
	if target != null:
		hook_target(target)
		_begin_return()
	elif traveled >= max_range - RANGE_COMPLETION_EPSILON:
		traveled = max_range
		_begin_return()


func find_target(candidate_position: Vector2, query_radius: float = -1.0, penguins_only: bool = false) -> Node2D:
	var query := PhysicsShapeQueryParameters2D.new()
	if query_radius > 0.0:
		var proximity_shape := CircleShape2D.new()
		proximity_shape.radius = maxf(query_radius, hit_shape.radius)
		query.shape = proximity_shape
	else:
		query.shape = hit_shape
	query.transform = Transform2D(0.0, candidate_position)
	query.collision_mask = collision_mask | pullable_collision_mask
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.exclude = [wielder.get_rid()]
	var pullable_target: Node2D
	for result in get_world_2d().direct_space_state.intersect_shape(query, 32):
		var target := result.collider as Node2D
		if target == null:
			continue
		if target is Area2D and not target.has_method("on_harpoon_pull"):
			var area_parent: Node = target.get_parent()
			if area_parent is Penguin:
				target = area_parent as Penguin
		if target is Penguin and target != wielder:
			return target
		if not penguins_only and target.has_method("on_harpoon_pull"):
			pullable_target = target
	return pullable_target


func hook_target(target: Node2D) -> void:
	if target is Penguin:
		var penguin := target as Penguin
		var accepted := penguin.receive_damage(damage, wielder, flight_direction, shield_damage)
		if accepted:
			harpoon_weapon.call("play_impact_sound")
		if accepted and pull_strength > 0.0:
			var pull_direction := wielder.global_position - penguin.global_position
			if not pull_direction.is_zero_approx():
				penguin.receive_push(pull_direction.normalized(), pull_strength)
	elif target.has_method("on_harpoon_pull"):
		target.call("on_harpoon_pull", wielder, pull_strength)
		harpoon_weapon.call("play_impact_sound")


func return_to_hand(delta: float) -> void:
	return_elapsed += maxf(delta, 0.0)
	var hand_position: Vector2 = harpoon_weapon.call("get_hand_global_position")
	var anchor_offset_world := body.to_global(rope_anchor_offset) - global_position
	var target_position := hand_position - anchor_offset_world
	var step := maxf(return_speed, 1.0) * maxf(delta, 0.0)
	global_position = global_position.move_toward(target_position, step)
	var reached_hand := global_position.distance_squared_to(target_position) <= maxf(step, 4.0) * maxf(step, 4.0)
	var timed_out := return_timeout > 0.0 and return_elapsed >= return_timeout
	if reached_hand or timed_out:
		if timed_out and not reached_hand:
			global_position = target_position
		harpoon_weapon.call("on_harpoon_returned", self)
		queue_free()


func _begin_return() -> void:
	returning = true
	return_elapsed = 0.0


func _update_rope() -> void:
	if not is_instance_valid(harpoon_weapon):
		return
	var hand_position: Vector2 = harpoon_weapon.call("get_hand_global_position")
	var anchor_position := body.to_global(rope_anchor_offset)
	for line in [rope_outline, rope]:
		if line.get_point_count() != 2:
			line.clear_points()
			line.add_point(Vector2.ZERO)
			line.add_point(Vector2.ZERO)
		line.set_point_position(0, hand_position)
		line.set_point_position(1, anchor_position)


func _idle_animation_name(direction: Vector2) -> StringName:
	var directions := ["right", "down_right", "down", "down_left", "left", "up_left", "up", "up_right"]
	var index := posmod(roundi(direction.angle() / (PI / 4.0)), 8)
	return StringName("idle_" + directions[index])
