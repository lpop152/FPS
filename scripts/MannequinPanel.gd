## Left column of the backpack screen: operator silhouette plus packed weapon
## slots and a knife/holster slot. The gun rows double as ammo drop targets —
## dragging a matching box onto one opens it into that calibre's reserve.
## Pure view: all placement/fill rules are owned by RaidLevel.
class_name MannequinPanel
extends Control

## Carried guns: Array[Dictionary] {code, name, calibre, ammo_type, active}.
## The final row is the knife (ammo_type -1) and means "holster the gun".
var weapons: Array[Dictionary] = []

## Carried gun/knife slot clicked (index into `weapons`).
signal weapon_selected(index: int)
## An ammo box was dropped on a gun slot. The owner decides how many rounds fit.
signal ammo_dropped(item: LootItem, source: InventoryComponent, slot_index: int)

const SLOT_H: float = 42.0
const SLOT_GAP: float = 6.0
const BOTTOM_PAD: float = 10.0

var _hover_slot: int = -1
var _drag_item: LootItem = null
var _drag_valid: bool = false


func set_weapons(list: Array[Dictionary]) -> void:
	weapons = list
	_clear_drag()
	queue_redraw()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func _visible_count() -> int:
	return mini(weapons.size(), 3)


func _base_y() -> float:
	return size.y - BOTTOM_PAD - float(_visible_count()) * (SLOT_H + SLOT_GAP)


func _slot_rect(index: int) -> Rect2:
	return Rect2(Vector2(12, _base_y() + float(index) * (SLOT_H + SLOT_GAP)),
			Vector2(size.x - 24, SLOT_H))


func _draw() -> void:
	var w: float = size.x
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.020, 0.028, 0.022, 0.90), true)
	draw_rect(Rect2(Vector2.ZERO, size), UITheme.LINE, false, 1.0)
	draw_string(UITheme.font_bold(), Vector2(14, 20), "OPERATOR / 角色",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UITheme.GREEN)

	# Mannequin silhouette; it shrinks to make room for the third (knife) row.
	var cx: float = w * 0.5
	var top: float = 34.0
	var scale: float = minf(1.0, maxf(0.55, (_base_y() - 70.0) / 300.0))
	var green: Color = Color(0.647, 1.0, 0.180, 0.30)
	var line: Color = Color(0.647, 1.0, 0.180, 0.75)
	draw_circle(Vector2(cx, top + 18.0 * scale), 13.0 * scale, green)
	draw_arc(Vector2(cx, top + 18.0 * scale), 13.0 * scale, 0, TAU, 24, line, 1.0)
	var torso: Rect2 = Rect2(cx - 24.0 * scale, top + 36.0 * scale,
			48.0 * scale, 78.0 * scale)
	draw_rect(torso, green, true)
	draw_rect(torso, line, false, 1.0)
	draw_rect(Rect2(cx - 40.0 * scale, top + 38.0 * scale, 12.0 * scale, 72.0 * scale), green, true)
	draw_rect(Rect2(cx + 28.0 * scale, top + 38.0 * scale, 12.0 * scale, 72.0 * scale), green, true)
	draw_rect(Rect2(cx - 20.0 * scale, top + 116.0 * scale, 16.0 * scale, 84.0 * scale), green, true)
	draw_rect(Rect2(cx + 4.0 * scale, top + 116.0 * scale, 16.0 * scale, 84.0 * scale), green, true)
	var slots: Array[String] = ["HEAD", "BODY", "ARMS", "LEGS"]
	var sy: float = top + 30.0 * scale
	for s: String in slots:
		draw_rect(Rect2(Vector2(14, sy), Vector2(4, 4)), UITheme.GREEN, true)
		draw_string(UITheme.font(), Vector2(24, sy + 6), s,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 9, UITheme.FAINT)
		sy += 56.0 * scale

	draw_string(UITheme.font_bold(), Vector2(14, _base_y() - 8), "携带槽 / LOADOUT",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UITheme.MUTED)
	for i: int in range(_visible_count()):
		var r: Rect2 = _slot_rect(i)
		var d: Dictionary = weapons[i]
		var active: bool = bool(d.get("active", false))
		var dropping: bool = _drag_item != null and i == _hover_slot and _drag_valid
		var border: Color = UITheme.GREEN if dropping or active else (
				UITheme.LINE if i != _hover_slot else UITheme.GREEN_DIM)
		var fill: Color = Color(0.08, 0.14, 0.06, 0.95) if active else Color(0.045, 0.060, 0.050, 0.95)
		if dropping:
			fill = Color(0.12, 0.22, 0.08, 0.98)
		draw_rect(r, fill, true)
		draw_rect(r, border, false, 2.0 if dropping else 1.0)
		draw_string(UITheme.font_bold(), r.position + Vector2(10, 16),
				String(d.get("code", "—")), HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
				UITheme.GREEN if active else UITheme.WHITE)
		draw_string(UITheme.font(), r.position + Vector2(10, 32),
				"%s · %s" % [String(d.get("name", "")), String(d.get("calibre", ""))],
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 20, 9, UITheme.MUTED)
		if dropping:
			draw_string(UITheme.font_bold(), r.position + Vector2(r.size.x - 64, 16),
					"装填", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UITheme.GREEN)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var idx: int = _slot_at(event.position)
		if idx != _hover_slot:
			_hover_slot = idx
			queue_redraw()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var idx: int = _slot_at(event.position)
		if idx >= 0 and idx < _visible_count():
			weapon_selected.emit(idx)


func _slot_at(pos: Vector2) -> int:
	for i: int in range(_visible_count()):
		if _slot_rect(i).has_point(pos):
			return i
	return -1


# --- Ammo drag & drop ----------------------------------------------------- #
func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	_drag_item = null
	_drag_valid = false
	var idx: int = _slot_at(at_position)
	_hover_slot = idx
	if idx >= 0 and idx < _visible_count() and data is Dictionary:
		var d: Dictionary = data as Dictionary
		var item: LootItem = d.get("item") as LootItem
		var ammo_type: int = int(weapons[idx].get("ammo_type", -1))
		if item != null and item.kind == LootItem.Kind.AMMO and ammo_type >= 0 \
				and int(item.data.get("type", -1)) == ammo_type \
				and int(item.data.get("rounds", 0)) > 0:
			_drag_item = item
			_drag_valid = true
	queue_redraw()
	return _drag_valid


func _drop_data(at_position: Vector2, data: Variant) -> void:
	var idx: int = _slot_at(at_position)
	if not _can_drop_data(at_position, data):
		return
	if data is Dictionary and _drag_item != null:
		var d: Dictionary = data as Dictionary
		var source: InventoryComponent = d.get("from_inventory") as InventoryComponent
		if source != null:
			ammo_dropped.emit(_drag_item, source, idx)
	_clear_drag()


func _clear_drag() -> void:
	_drag_item = null
	_drag_valid = false
	_hover_slot = -1
	queue_redraw()


func _notification(what: int) -> void:
	if what == Control.NOTIFICATION_DRAG_END:
		_clear_drag()
	elif what == Control.NOTIFICATION_MOUSE_EXIT and _drag_item == null:
		_hover_slot = -1
		queue_redraw()
