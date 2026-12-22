## Segmented bar for magazine / integrity readouts.
##
## Ten hard-edged blocks, no gradient, no rounded caps. Filled blocks use the
## signal green; the remainder is a dark slot outline. Kept deliberately dumb
## so it can be repainted every frame without allocation.
class_name SegBar
extends Control

var value: float = 1.0
var blocks: int = 10
var gap: float = 2.0
var filled_color: Color = UITheme.GREEN
var empty_color: Color = Color(0.647, 1.0, 0.180, 0.16)
var dim_color: Color = Color(0.30, 0.40, 0.32, 0.35)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func set_ratio(r: float) -> void:
	var clamped: float = clampf(r, 0.0, 1.0)
	if absf(clamped - value) < 0.001:
		return
	value = clamped
	queue_redraw()


func _draw() -> void:
	if blocks <= 0:
		return
	var bw: float = (size.x - gap * float(blocks - 1)) / float(blocks)
	if bw <= 0.0:
		return
	var lit: int = int(round(value * float(blocks)))
	for i: int in range(blocks):
		var x: float = float(i) * (bw + gap)
		var col: Color = filled_color if i < lit else (empty_color if value > 0.0 else dim_color)
		draw_rect(Rect2(Vector2(x, 0.0), Vector2(bw, size.y)), col, true)
