extends Resource
class_name CharacterData

const SPEED_DISPLAY_MAX := 200.0
const DAMAGE_DISPLAY_MAX := 50.0
const HEALTH_DISPLAY_MAX := 130.0
const MASS_DISPLAY_MAX := 1.4
const MOVEMENT_SCORE_WEIGHT := 0.85
const ATTACK_SPEED_SCORE_WEIGHT := 0.15
const ATTACK_RATE_REFERENCE := 10.0
const TEMPO_SCORE_EXPONENT := 2.5

var cached_profile: Dictionary = {}

@export var key: String
@export var Img: Texture2D
@export var selectable: bool = true

@export_category("Selection profile")
@export var character_scene: PackedScene:
	set(value):
		character_scene = value
		cached_profile.clear()
@export_range(0, 100, 1) var selection_speed: float = 50.0
@export_range(0, 100, 1) var selection_strength: float = 50.0
@export_range(0, 100, 1) var selection_resistance: float = 50.0


func get_selection_profile() -> Dictionary:
	if not cached_profile.is_empty():
		return cached_profile.duplicate()
	var profile := {
		"speed": selection_speed,
		"strength": selection_strength,
		"resistance": selection_resistance,
		"damage_label": "Hit DMG"
	}
	if character_scene == null:
		return profile
	var character := character_scene.instantiate()
	var penguin := character.get_child(0)
	var weapon: WeaponData = penguin.get("starting_weapon_data")
	if weapon == null:
		var equipped := penguin.get_node_or_null("Weapon/EquippedWeapon")
		if equipped != null:
			weapon = equipped.get("default_weapon_data")
	var damage: float = weapon.damage if weapon != null else 0.0
	var damage_label := "Hit DMG"
	if weapon is MeleeWeaponData:
		damage *= float(penguin.get("melee_power"))
	elif weapon is RangedWeaponData:
		var shots_per_burst: int = maxi(int(weapon.get("burst_size")), 1)
		var magazine_capacity := int(weapon.get("magazine_capacity"))
		if magazine_capacity > 0:
			shots_per_burst = mini(shots_per_burst, magazine_capacity)
		damage *= shots_per_burst
		damage_label = "Burst DMG" if shots_per_burst > 1 else "Shot DMG"
	var movement_score := _get_movement_score(penguin)
	var attack_rate := _get_attack_rate(weapon, penguin)
	var attack_speed_score := sqrt(clampf(attack_rate / ATTACK_RATE_REFERENCE, 0.0, 1.0))
	var tempo_score := movement_score * MOVEMENT_SCORE_WEIGHT + attack_speed_score * ATTACK_SPEED_SCORE_WEIGHT
	profile["speed"] = pow(clampf(tempo_score, 0.0, 1.0), TEMPO_SCORE_EXPONENT) * 100.0
	profile["strength"] = clampf(damage / DAMAGE_DISPLAY_MAX * 100.0, 0.0, 100.0)
	var health_resistance := clampf(float(penguin.get("max_health")) / HEALTH_DISPLAY_MAX * 100.0, 0.0, 100.0)
	var push_resistance := clampf(float(penguin.get("mass")) / MASS_DISPLAY_MAX * 100.0, 0.0, 100.0)
	profile["resistance"] = (health_resistance + push_resistance) * 0.5
	profile["damage_label"] = damage_label
	character.free()
	cached_profile = profile.duplicate()
	return profile


func _get_movement_score(penguin: Node) -> float:
	var walk_speed := float(penguin.get("base_speed"))
	var dash_speed := float(penguin.get("dash_speed"))
	var walk_score := clampf(walk_speed / 180.0, 0.0, 1.0)
	var dash_score := clampf(dash_speed / 400.0, 0.0, 1.0)
	return (walk_score + dash_score) * 0.5


func _get_attack_rate(weapon: WeaponData, penguin: Node) -> float:
	if weapon == null:
		return 0.0
	if weapon is RangedWeaponData:
		var ranged := weapon as RangedWeaponData
		var wielder_attack_speed := maxf(float(penguin.get("ranged_attack_speed")), 0.1)
		var shot_interval := maxf(ranged.attack_cooldown / wielder_attack_speed, 0.01)
		var burst_size := maxi(ranged.burst_size, 1)
		if ranged.magazine_capacity > 0:
			var burst_pauses := floori(float(maxi(ranged.magazine_capacity - 1, 0)) / float(burst_size))
			var cycle_time := ranged.magazine_capacity * shot_interval + ranged.reload_duration + burst_pauses * ranged.burst_pause
			return float(ranged.magazine_capacity) / maxf(cycle_time, 0.05)
		var burst_time := burst_size * shot_interval + maxi(burst_size - 1, 0) * ranged.burst_pause
		return float(burst_size) / maxf(burst_time, 0.05)
	if weapon is MeleeWeaponData:
		var melee := weapon as MeleeWeaponData
		var swing_time := melee.windup_duration + melee.attack_duration + melee.recovery_duration
		var effective_interval := maxf(weapon.attack_cooldown, swing_time)
		return 1.0 / maxf(effective_interval, 0.05)
	return 1.0 / maxf(weapon.attack_cooldown, 0.05)
