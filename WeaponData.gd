extends Resource
class_name WeaponData


@export_category("General")
@export var weapon_name: String
@export var damage: float = 10.0
## Independent scaling for damage against shields; balance this without changing penguin damage.
@export_range(0.0, 5.0, 0.05) var shield_damage_multiplier: float = 1.0
@export var attack_cooldown: float = 0.5

@export_category("Visual")
@export var sprite_frames: SpriteFrames
@export var visual_profile: Resource
