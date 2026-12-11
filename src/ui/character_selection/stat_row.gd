extends HBoxContainer
class_name StatRow

@onready var icon: TextureRect = $Icon
@onready var bar: ProgressBar = $Bar


func configure(stat_icon: Texture2D, value: float) -> void:
	icon.texture = stat_icon
	bar.value = clampf(value, bar.min_value, bar.max_value)
