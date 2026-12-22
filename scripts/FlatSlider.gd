## Flat, hard-edged slider: a 2 px track, a green fill and a rectangular handle.
##
## Replaces HSlider so the settings screen can keep the same razor-sharp
## geometry as the rest of the interface (no rounded grabber art, no default
## theme chrome).
class_name FlatSlider
extends Control

signal value_changed(value: float)

var value: float = 1.0
var track_color: Color = UITheme.LINE
var fill_color: Color = UITheme.GREEN
var handle_color: Color = UITheme.WHITE
var handle_width: float = 6.0
## Drawn under the track as a scale (0, 25, 50, 75, 100 %).
var show_ticks: bool = true

var _dragging: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size.y = 18.0
	resized.connect(queue_redraw)


func set_value(v: float, emit: bool = true) -> void:
	var clamped: float = clampf(v, 0.0, 1.0)
	if is_equal_approx(clamped, value):
		return
	value = clamped
	queue_redraw()
	if emit:
		value_changed.emit(value)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			if mb.pressed:
				_set_from_x(mb.position.x)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_set_from_x((event as InputEventMouseMotion).position.x)
		accept_event()


func _set_from_x(x: float) -> void:
	var usable: float = maxf(1.0, size.x - handle_width)
	set_value(clampf((x - handle_width * 0.5) / usable, 0.0, 1.0))


func _draw() -> void:
	var h: float = size.y
	var track_y: float = h * 0.5 - 1.0
	draw_rect(Rect2(0, track_y, size.x, 2), track_color, true)
	draw_rect(Rect2(0, track_y, size.x * value, 2), fill_color, true)

	if show_ticks:
		for i: int in range(5):
			var x: float = roundf(size.x * float(i) / 4.0)
			draw_rect(Rect2(x, track_y + 4.0, 1.0, 3.0), UITheme.LINE_SOFT, true)

	var hx: float = clampf(size.x * value - handle_width * 0.5, 0.0,
			size.x - handle_width)
	draw_rect(Rect2(hx, 0.0, handle_width, h), handle_color, true)
