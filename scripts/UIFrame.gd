## Thin white bracket frame — the signature motif of the interface.
##
## Draws four corner brackets (1 px, hard right angles), an optional near-black
## translucent fill and a short fluorescent-green hairline along the top edge.
## Used behind every floating data panel so screens read as holographic plates
## hovering over the rendered scene rather than solid window chrome.
class_name UIFrame
extends Control

@export var bracket_len: float = 14.0
@export var thickness: float = 1.0
@export var line_color: Color = Color(1.0, 1.0, 1.0, 0.50)
@export var accent: Color = UITheme.GREEN
## 0 disables the fill; otherwise the frame also paints its backing plate.
@export var fill_alpha: float = 0.0
@export var fill_color: Color = UITheme.PANEL
## Fraction of the top edge covered by the green hairline.
@export var top_accent: float = 0.26
## Small solid marker at the top-right corner.
@export var corner_marker: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 1.0 or h <= 1.0:
		return

	if fill_alpha > 0.0:
		var bg: Color = fill_color
		bg.a = fill_alpha
		draw_rect(Rect2(Vector2.ZERO, size), bg, true)

	var t: float = thickness
	var b: float = minf(bracket_len, minf(w, h) * 0.5)
	# Four L-brackets. Drawn as eight 1 px lines so the corners stay razor
	# sharp at any resolution — no rounded caps, no anti-aliased mush.
	for corner: int in range(4):
		var x: float = 0.0 if corner in [0, 2] else w
		var y: float = 0.0 if corner in [0, 1] else h
		var dx: float = 1.0 if corner in [0, 2] else -1.0
		var dy: float = 1.0 if corner in [0, 1] else -1.0
		draw_line(Vector2(x, y), Vector2(x + dx * b, y), line_color, t)
		draw_line(Vector2(x, y), Vector2(x, y + dy * b), line_color, t)

	if top_accent > 0.0:
		var aw: float = w * clampf(top_accent, 0.0, 1.0)
		draw_line(Vector2(0, 0), Vector2(aw, 0), accent, t)
		# Optional cap flush on the hairline end — never a floating dot.
		if corner_marker:
			draw_rect(Rect2(Vector2(aw - t, 0.0), Vector2(t, 5.0)), accent, true)
