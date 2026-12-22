## A drop target that removes the dragged item from its source grid and asks the
## owner to spawn a physical DroppedItem in the world. Visually reads as a red
## hashed "DISCARD" strip — dropping anything here is a deliberate choice.
class_name DropZone
extends Control

## (item, source_inventory) — owner spawns the ground entity.
signal discard(item: LootItem, source: InventoryComponent)

var _hot: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func _draw() -> void:
	var bg: Color = Color(0.10, 0.025, 0.020, 0.92) if _hot \
			else Color(0.045, 0.030, 0.028, 0.92)
	draw_rect(Rect2(Vector2.ZERO, size), bg, true)
	draw_rect(Rect2(Vector2.ZERO, size), UITheme.BAD if _hot else UITheme.LINE, false, 1.0)
	# Hazard hatching.
	for x: int in range(int(size.x / 14) + 1):
		var px: float = float(x * 14)
		draw_line(Vector2(px, size.y), Vector2(px + size.y, 0),
				Color(1.0, 0.29, 0.235, 0.10), 1.0)
	var txt: String = "丢 弃 至 地 面  /  DROP TO GROUND"
	draw_string(UITheme.font_bold(), Vector2(12, size.y * 0.5 + 5), txt,
			HORIZONTAL_ALIGNMENT_CENTER, size.x - 24, 13,
			UITheme.BAD if _hot else UITheme.MUTED)


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return data is Dictionary and (data as Dictionary).get("item") is LootItem


func _drop_data(_at: Vector2, data: Variant) -> void:
	if not data is Dictionary:
		return
	var d: Dictionary = data
	var item: LootItem = d.get("item") as LootItem
	var source: InventoryComponent = d.get("from_inventory") as InventoryComponent
	if item == null or source == null:
		return
	source.remove(item)
	_hot = false
	queue_redraw()
	discard.emit(item, source)


func _mouse_entered() -> void:
	_hot = true
	queue_redraw()


func _mouse_exited() -> void:
	_hot = false
	queue_redraw()
