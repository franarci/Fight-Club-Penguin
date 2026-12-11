extends Node

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("run_checks")

func run_checks() -> void:
	get_tree().root.size = Vector2i(1152, 648)
	PlayerManager.clear_players()
	for device in range(3):
		MultiplayerInput.device_actions[device] = {}
		for action in MultiplayerInput.core_actions:
			MultiplayerInput.device_actions[device][action] = action
	var selection = load("res://src/ui/character_selection/character_select.tscn").instantiate()
	get_tree().root.add_child(selection)
	var released := InputEventKey.new()
	released.physical_keycode = KEY_F
	selection._input(released)
	assert(PlayerManager.players.is_empty())
	var drift := InputEventJoypadMotion.new()
	drift.axis_value = 0.3
	selection._input(drift)
	assert(PlayerManager.players.is_empty())
	var keyboard := InputEventKey.new()
	keyboard.physical_keycode = KEY_F
	keyboard.pressed = true
	selection._input(keyboard)
	assert(PlayerManager.players.size() == 1)
	var keyboard_slot: int = PlayerManager.get_player_by_device(-1)["slot"]
	assert(selection.player_slots[keyboard_slot].join_blocked)
	assert(not selection.player_slots[keyboard_slot].is_ready)
	selection._input(keyboard)
	assert(PlayerManager.players.size() == 1)
	for frame in range(3):
		await get_tree().process_frame
	selection._release_join_inputs()
	assert(not selection.player_slots[keyboard_slot].join_blocked)
	var button := InputEventJoypadButton.new()
	button.device = 0
	button.button_index = JOY_BUTTON_X
	button.pressed = true
	selection._input(button)
	assert(PlayerManager.players.size() == 2)
	var gamepad_slot: int = PlayerManager.get_player_by_device(0)["slot"]
	assert(selection.player_slots[gamepad_slot].join_blocked)
	assert(not selection.player_slots[gamepad_slot].is_ready)
	for frame in range(3):
		await get_tree().process_frame
	selection._release_join_inputs()
	selection.player_slots[gamepad_slot].deactivate()
	selection._input(button)
	assert(PlayerManager.get_player_by_device(0)["slot"] == gamepad_slot)
	var trigger := InputEventJoypadMotion.new()
	trigger.device = 1
	trigger.axis = JOY_AXIS_TRIGGER_RIGHT
	trigger.axis_value = 0.95
	selection._input(trigger)
	assert(PlayerManager.players.size() == 3)
	assert(not PlayerManager.get_player_by_device(1).is_empty())
	selection.free()
	PlayerManager.clear_players()
	var keys := ["Gunner", "Demolisher", "Scout", "Hunter"]
	var speeds := [390.0, 377.0, 507.0, 520.0]
	for slot in range(4):
		assert(PlayerManager.join_player(slot - 1, slot))
		var data := CharacterData.new()
		data.key = keys[slot]
		data.character_scene = load("res://src/entities/prototypes/characters/%s.tscn" % keys[slot])
		PlayerManager.set_character(slot - 1, data)
	var main = load("res://Main.tscn").instantiate()
	get_tree().root.add_child(main)
	get_tree().current_scene = main
	main.start_game()
	var penguins: Array[Penguin] = []
	for slot in range(4):
		var penguin: Penguin = main.players.get_child(slot).get_child(0)
		penguins.append(penguin)
		assert(is_equal_approx(penguin.dash_speed, speeds[slot]))
		penguin.dash_direction = Vector2.RIGHT
		penguin.movement_state_machine.change_state(&"Dash")
		assert(is_equal_approx(penguin.velocity.length(), speeds[slot]))
		penguin.protection_left = 0.0
		penguin.receive_push(Vector2.RIGHT)
		assert(is_equal_approx(penguin.velocity.length(), 470.0 / penguin.mass))
		penguin.velocity = Vector2.ZERO
		var polygon := SafeSpawn.world_polygon(penguin.ice_boundary)
		var directions := [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT]
		for direction in directions:
			var shore := _shore_point(polygon, direction)
			var landing := penguin._find_water_landing_position(shore + direction * 2.0)
			assert(penguin._is_water_landing_position(landing, polygon))
			assert(not Geometry2D.is_point_in_polygon(landing, polygon))
		var exit_direction: Vector2 = directions[slot]
		var exit_point := _shore_point(polygon, exit_direction) + exit_direction * 2.0
		penguin.global_position = exit_point - (penguin.feet_marker.global_position - penguin.global_position)
		penguin.check_arena_bounds()
		penguin.set_physics_process(false)
		assert(penguin.is_dead and penguin.water_fall_active)
		assert(is_instance_valid(penguin.water_splash))
		assert(not penguin.water_splash.visible)
		assert(penguin._is_water_landing_position(penguin.water_landing_position, polygon))
		assert(penguin.water_splash.global_position.is_equal_approx(penguin.water_landing_position))
		assert(not penguin.player_indicator.visible)
		assert(PlayerManager.get_lives(slot) == 2)
		assert(penguin.respawn_timer.time_left > 1.9)
		penguin.check_arena_bounds()
		assert(PlayerManager.get_lives(slot) == 2)
	await get_tree().create_timer(0.5).timeout
	for penguin in penguins:
		assert(penguin.water_splash.visible)
		assert(penguin.modulate.a < 1.0)
		assert(penguin.scale.y < penguin.original_penguin_scale.y)
	get_tree().paused = true
	var time_left := penguins[0].respawn_timer.time_left
	await get_tree().create_timer(0.2).timeout
	assert(is_equal_approx(penguins[0].respawn_timer.time_left, time_left))
	get_tree().paused = false
	await get_tree().create_timer(0.6).timeout
	for penguin in penguins:
		assert(penguin.is_dead and not penguin.visible)
	await get_tree().create_timer(1.0).timeout
	for penguin in penguins:
		assert(not penguin.is_dead and not penguin.water_fall_active)
		assert(penguin.visible and penguin.player_indicator.visible)
		assert(penguin.modulate.a == 1.0)
		assert(penguin.scale.is_equal_approx(penguin.original_penguin_scale))
		assert(PlayerManager.get_lives(penguin.player_index) == 2)
		assert(penguin.current_health == penguin.max_health)
		assert(penguin.protection_left > 0.0)
		assert(SafeSpawn.can_spawn(penguin, penguin.ice_boundary, penguin.global_position, penguin.respawn_margin, penguin.respawn_clearance))
	var winner := penguins[0]
	winner.protection_left = 0.0
	winner.lose_life(false, false, false, "test_water", true)
	main._finish_round(winner.player_index)
	assert(not winner.water_fall_active and winner.visible)
	assert(winner.modulate.a == 1.0)
	assert(winner.scale.is_equal_approx(winner.original_penguin_scale))
	print("PASS: arbitrary keyboard/button joining, release guard and slot persistence; stronger dash/push in four classes; 16 shoreline water landings clear of ice/cliffs, delayed splash, sinking, two-second safe respawn, pause, single life loss and winner recovery")
	get_tree().paused = false
	main.free()
	PlayerManager.clear_players()
	await _verify_water_victory_sequence()
	get_tree().quit()

func _shore_point(polygon: PackedVector2Array, direction: Vector2) -> Vector2:
	var center := Vector2.ZERO
	for vertex in polygon:
		center += vertex
	center /= float(polygon.size())
	var result := center
	var farthest := -INF
	for index in range(polygon.size()):
		var hit: Variant = Geometry2D.segment_intersects_segment(center, center + direction * 10000.0, polygon[index], polygon[(index + 1) % polygon.size()])
		if hit is Vector2:
			var distance: float = (hit - center).dot(direction)
			if distance > farthest:
				result = hit
				farthest = distance
	assert(farthest >= 0.0)
	return result

func _water_match(count: int):
	get_tree().paused = false
	PlayerManager.clear_players()
	var names := ["Gunner", "Hunter", "Scout"]
	for slot in range(count):
		assert(PlayerManager.join_player(slot - 1, slot))
		var data := CharacterData.new()
		data.key = names[slot]
		data.character_scene = load("res://src/entities/prototypes/characters/%s.tscn" % names[slot])
		PlayerManager.set_character(slot - 1, data)
	var match_scene = load("res://Main.tscn").instantiate()
	get_tree().root.add_child(match_scene)
	get_tree().current_scene = match_scene
	match_scene.character_select.set_process_input(false)
	match_scene.start_game()
	for character in match_scene.players.get_children():
		var penguin: Penguin = character.get_child(0)
		penguin.set_physics_process(false)
		penguin.protection_left = 0.0
	return match_scene

func _eliminate_in_water(penguin: Penguin) -> void:
	for player in PlayerManager.players:
		if player["slot"] == penguin.player_index:
			player["lives"] = 1
	var polygon := SafeSpawn.world_polygon(penguin.ice_boundary)
	var point := _shore_point(polygon, Vector2.DOWN) + Vector2.DOWN * 2.0
	penguin.global_position = point - (penguin.feet_marker.global_position - penguin.global_position)
	penguin.check_arena_bounds()
	assert(penguin.is_eliminated and penguin.water_fall_active)

func _verify_water_victory_sequence() -> void:
	var match_scene = _water_match(2)
	var loser: Penguin = match_scene.players.get_child(1).get_child(0)
	var completion_states: Array[bool] = []
	loser.water_fall_completed.connect(func():
		completion_states.append(not loser.visible and not match_scene.round_finished and not get_tree().paused)
	)
	_eliminate_in_water(loser)
	await get_tree().process_frame
	await get_tree().process_frame
	assert(not match_scene.round_finished and not get_tree().paused)
	assert(loser.visible and not match_scene.round_result.presenting)
	await get_tree().create_timer(0.4).timeout
	assert(loser.water_splash.visible and not match_scene.round_finished)
	assert(match_scene.get_node("SharedCamera").is_processing())
	await get_tree().create_timer(0.8).timeout
	assert(completion_states == [true])
	assert(not loser.visible and match_scene.round_finished and get_tree().paused)
	assert(match_scene.round_result.presenting)
	assert(match_scene.round_result.title.text == "Player 1 wins!")
	get_tree().paused = false
	match_scene.free()

	match_scene = _water_match(2)
	var first: Penguin = match_scene.players.get_child(0).get_child(0)
	var second: Penguin = match_scene.players.get_child(1).get_child(0)
	_eliminate_in_water(first)
	await get_tree().create_timer(0.3).timeout
	_eliminate_in_water(second)
	await get_tree().create_timer(0.8).timeout
	assert(not first.visible and second.visible)
	assert(not match_scene.round_finished and not get_tree().paused)
	await get_tree().create_timer(0.4).timeout
	assert(not second.visible and match_scene.round_finished and get_tree().paused)
	assert(match_scene.round_result.title.text == "Draw!")
	get_tree().paused = false
	match_scene.free()

	match_scene = _water_match(3)
	var best: Penguin = match_scene.players.get_child(0).get_child(0)
	var next: Penguin = match_scene.players.get_child(1).get_child(0)
	best.current_health = 80.0
	next.current_health = 60.0
	var eliminated: Penguin = match_scene.players.get_child(2).get_child(0)
	_eliminate_in_water(eliminated)
	match_scene._on_time_limit_reached()
	assert(not match_scene.round_finished and match_scene.time_limit_pending)
	await get_tree().create_timer(1.2).timeout
	assert(not eliminated.visible and match_scene.round_finished and get_tree().paused)
	assert(match_scene.round_result.title.text == "Player 1 wins!")
	assert(not match_scene.round_result.reason_label.text.is_empty())
	get_tree().paused = false
	match_scene.free()
	PlayerManager.clear_players()
	print("PASS: final rival disappears before pause and winner focus; both falls finish before draw; time limit resumes resolution after a pending fall")
