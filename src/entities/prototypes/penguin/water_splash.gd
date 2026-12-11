extends Node2D

var elapsed := 0.0
const LIFETIME := 1.2

func _process(delta: float) -> void:
	elapsed += delta
	if elapsed >= LIFETIME:
		queue_free()
		return
	queue_redraw()

func _draw() -> void:
	var progress := clampf(elapsed / LIFETIME, 0.0, 1.0)
	var opacity := 1.0 - progress
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.42))
	for ring in range(3):
		var radius := 6.0 + progress * 30.0 - ring * 5.0
		if radius > 0.0:
			draw_arc(Vector2.ZERO, radius, 0.0, TAU, 48, Color(0.72, 0.94, 1.0, opacity * (1.0 - ring * 0.2)), 1.8, true)
	draw_set_transform(Vector2.ZERO)
	for drop in range(12):
		var angle := TAU * drop / 12.0
		var direction := Vector2(cos(angle), sin(angle) * 0.4)
		var distance := 4.0 + progress * (22.0 + (drop % 3) * 5.0)
		var height := sin(minf(progress * 1.5, 1.0) * PI) * (12.0 + (drop % 4) * 3.0)
		var point := direction * distance - Vector2(0.0, height)
		draw_circle(point, lerpf(2.5, 0.6, progress), Color(0.82, 0.97, 1.0, opacity))
