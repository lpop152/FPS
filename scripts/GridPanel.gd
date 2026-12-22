## Interactive grid widget: draws an InventoryComponent cell-by-cell and handles
## drag & drop of rectangular items between grids. A left-click selects an item
## (for R-rotation); dragging an item onto any accepting grid moves it there.
## Purely a view — all placement rules live in InventoryComponent.
class_name GridPanel
extends Control

var inventory: InventoryComponent
## Visual size of one grid cell and the gap between cells, in pixels.
var cell_size: float = 42.0
var gap: float = 3.0
var title: String = "BACKPACK"
## Container grids can be marked so their items are still draggable out, but
## nothing can be dropped in from outside except by explicit move.
var accent: Color = Color(0.647, 1.0, 0.180)

var selected: LootItem = null
## Space reserved above the grid for the title strip.
const TOP_PAD: float = 20.0
## Emitted when the selection changes, so the detail pane can follow it.
signal selection_changed(item: LootItem)
## Double-click: ask the owner to quick-move/tidy the item.
signal item_double_clicked(item: LootItem, source: InventoryComponent)
## Forwarded drop-to-ground request: (item, source_inventory).
signal drop_to_ground(item: LootItem, source: InventoryComponent)

## Live footprint ghost shown over this grid while an item is dragged on top.
var _hover_item: LootItem = null
var _hover_anchor: Vector2i = Vector2i.ZERO
var _hover_rotated: bool = false
var _hover_valid: bool = false


func bind(inv: InventoryComponent, cell: float = 42.0) -> void:
	if inventory != null and inventory.changed.is_connected(_on_inventory_changed):
		inventory.changed.disconnect(_on_inventory_changed)
	inventory = inv
	cell_size = cell
	mouse_filter = Control.MOUSE_FILTER_STOP
	if inv != null:
		var w: float = inv.columns * cell_size + maxi(0, inv.columns - 1) * gap
		var h: float = inv.rows * cell_size + maxi(0, inv.rows - 1) * gap
		custom_minimum_size = Vector2(w, h + TOP_PAD)
		if not inv.changed.is_connected(_on_inventory_changed):
			inv.changed.connect(_on_inventory_changed)
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	queue_redraw()


func _on_inventory_changed(_used: int, _cap: int, _value: int) -> void:
	queue_redraw()


func _cell_at(position: Vector2) -> Vector2i:
	var step: float = cell_size + gap
	var local: Vector2 = position - Vector2(0, TOP_PAD)
	return Vector2i(int(floor(local.x / step)), int(floor(local.y / step)))


func _footprint(item: LootItem, rotated: bool) -> Vector2i:
	return Vector2i(item.size.y, item.size.x) if rotated else item.size


func _draw() -> void:
	# Frame label sits in the reserved top strip, never overlapping the header.
	draw_string(UITheme.font_bold(), Vector2(0, 12), title,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, accent)
	if inventory == null:
		return
	# Cell backgrounds + hairlines.
	for y: int in range(inventory.rows):
		for x: int in range(inventory.columns):
			var r: Rect2 = _cell_rect(Vector2i(x, y), 1, 1)
			draw_rect(r, Color(0.045, 0.060, 0.050, 0.92), true)
			draw_rect(r, UITheme.LINE_SOFT, false, 1.0)
	# Items on top, drawn as coloured blocks with a rarity border.
	for p: Dictionary in inventory.placements:
		var item: LootItem = p["item"] as LootItem
		var pos: Vector2i = p["pos"]
		var rotated: bool = bool(p["rotated"])
		var fp: Vector2i = _footprint(item, rotated)
		var r: Rect2 = _cell_rect(pos, fp.x, fp.y)
		var col: Color = item.color()
		draw_rect(r, Color(col.r, col.g, col.b, 0.20), true)
		draw_rect(r, col if item == selected else Color(col.r, col.g, col.b, 0.65),
				false, 2.0 if item == selected else 1.0)
		var label: String = item.display_name.substr(0, 4)
		draw_string(UITheme.font(), r.position + Vector2(4, 16), label,
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 8, 11, UITheme.WHITE)
		if item.kind == LootItem.Kind.AMMO:
			draw_string(UITheme.font_mono(), r.position + Vector2(r.size.x - 4, 16),
					"%d发" % maxi(0, int(item.data.get("rounds", 0))),
					HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 8, 9, col)
		var dims: String = "%d×%d" % [fp.x, fp.y]
		draw_string(UITheme.font_mono(), r.position + Vector2(4, r.size.y - 4), dims,
				HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 8, 9, col)
	# Live drop preview: the exact cells the dragged item would occupy.
	if _hover_item != null:
		var fp: Vector2i = _footprint(_hover_item, _hover_rotated)
		var hr: Rect2 = _cell_rect(_hover_anchor, fp.x, fp.y)
		var hc: Color = UITheme.GREEN if _hover_valid else UITheme.BAD
		draw_rect(hr, Color(hc.r, hc.g, hc.b, 0.24), true)
		draw_rect(hr, hc, false, 2.0)
		for dy: int in range(fp.y):
			for dx: int in range(fp.x):
				var cr: Rect2 = _cell_rect(
						_hover_anchor + Vector2i(dx, dy), 1, 1)
				draw_rect(cr, Color(hc.r, hc.g, hc.b, 0.45), false, 1.0)
		var tag: String = "放置 / PLACE" if _hover_valid else "无法放置 / BLOCKED"
		var tag_y: float = hr.position.y + hr.size.y + 11
		if tag_y + 10.0 > size.y:
			tag_y = hr.position.y + hr.size.y - 12.0
		draw_string(UITheme.font_bold(), Vector2(hr.position.x + 3, tag_y),
				tag, HORIZONTAL_ALIGNMENT_LEFT, hr.size.x, 9, hc)


func _clear_hover() -> void:
	if _hover_item == null:
		return
	_hover_item = null
	queue_redraw()


func _notification(what: int) -> void:
	if what == Control.NOTIFICATION_DRAG_END or what == Control.NOTIFICATION_MOUSE_EXIT:
		_clear_hover()


func _cell_rect(pos: Vector2i, w: int, h: int) -> Rect2:
	var step: float = cell_size + gap
	return Rect2(Vector2(pos.x * step, pos.y * step + TOP_PAD),
			Vector2(w * cell_size + (w - 1) * gap, h * cell_size + (h - 1) * gap))


# --- Selection + rotation ------------------------------------------------- #
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var cell: Vector2i = _cell_at(event.position)
		var item: LootItem = inventory.item_at(cell) if inventory != null else null
		if event.double_click and item != null:
			selected = item
			selection_changed.emit(item)
			queue_redraw()
			item_double_clicked.emit(item, inventory)
			return
		if item != selected:
			selected = item
			selection_changed.emit(item)
			queue_redraw()


func rotate_selected() -> bool:
	if selected == null or inventory == null:
		return false
	var ok: bool = inventory.rotate(selected)
	if ok:
		queue_redraw()
	return ok


# --- Drag & drop ---------------------------------------------------------- #
func _get_drag_data(at_position: Vector2) -> Variant:
	if inventory == null:
		return null
	var cell: Vector2i = _cell_at(at_position)
	var item: LootItem = inventory.item_at(cell)
	if item == null:
		return null
	selected = item
	selection_changed.emit(item)
	queue_redraw()
	var data: Dictionary = {
		"item": item, "from": self, "from_inventory": inventory,
		"rotated": bool(inventory.placement_of(item).get("rotated", false)),
	}
	set_drag_preview(_make_drag_preview(item, bool(data["rotated"])))
	return data


## A real cell-by-cell replica of the item follows the cursor, so the player
## can see its exact footprint (and orientation) before committing the drop.
func _make_drag_preview(item: LootItem, rotated: bool) -> Control:
	var fp: Vector2i = _footprint(item, rotated)
	var w: float = float(fp.x) * cell_size + float(maxi(0, fp.x - 1)) * gap
	var h: float = float(fp.y) * cell_size + float(maxi(0, fp.y - 1)) * gap
	var preview: DragPreview = DragPreview.new()
	preview.item = item
	preview.footprint = fp
	preview.cell = cell_size
	preview.gap = gap
	preview.accent = item.color()
	preview.size = Vector2(w, h)
	preview.custom_minimum_size = preview.size
	# Godot anchors a drag preview at the cursor; offset it so the footprint
	# sits under the cursor the same way the grid ghost does.
	preview.position = Vector2(-w * 0.5, -h * 0.5)
	return preview


func _drop_anchor(at_position: Vector2, item: LootItem, rotated: bool) -> Vector2i:
	var fp: Vector2i = _footprint(item, rotated)
	var cell: Vector2i = _cell_at(at_position)
	return cell - Vector2i(fp.x / 2, fp.y / 2)


func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	if inventory == null or not data is Dictionary:
		return false
	var item: LootItem = (data as Dictionary).get("item") as LootItem
	if item == null:
		return false
	var rotated: bool = bool((data as Dictionary).get("rotated", false))
	var anchor: Vector2i = _drop_anchor(at_position, item, rotated)
	var valid: bool = inventory.can_place(item, anchor, rotated)
	_hover_item = item
	_hover_anchor = anchor
	_hover_rotated = rotated
	_hover_valid = valid
	queue_redraw()
	return valid


func _drop_data(at_position: Vector2, data: Variant) -> void:
	if not data is Dictionary:
		return
	var d: Dictionary = data
	var item: LootItem = d.get("item") as LootItem
	var source: InventoryComponent = d.get("from_inventory") as InventoryComponent
	if item == null or source == null:
		return
	var rotated: bool = bool(d.get("rotated", false))
	var anchor: Vector2i = _drop_anchor(at_position, item, rotated)
	if not inventory.can_place(item, anchor, rotated):
		return
	# Remove from the source grid first so the target can claim the same item.
	if source != inventory:
		source.remove(item)
	inventory.place(item, anchor, rotated)
	_clear_hover()
	selection_changed.emit(item)
	queue_redraw()


## Self-drawn drag ghost. Kept as an inner class so no new autoload/class cache
## entry is needed, and so it can render the item's real multi-cell footprint.
class DragPreview extends Control:
	var item: LootItem = null
	var footprint: Vector2i = Vector2i.ONE
	var cell: float = 42.0
	var gap: float = 3.0
	var accent: Color = UITheme.GREEN

	func _draw() -> void:
		if item == null:
			return
		var step: float = cell + gap
		for y: int in range(footprint.y):
			for x: int in range(footprint.x):
				var r: Rect2 = Rect2(Vector2(float(x) * step, float(y) * step),
						Vector2(cell, cell))
				draw_rect(r, Color(accent.r, accent.g, accent.b, 0.30), true)
				draw_rect(r, Color(accent.r, accent.g, accent.b, 0.80), false, 1.0)
		var w: float = float(footprint.x) * cell + float(maxi(0, footprint.x - 1)) * gap
		var h: float = float(footprint.y) * cell + float(maxi(0, footprint.y - 1)) * gap
		draw_rect(Rect2(Vector2.ZERO, Vector2(w, h)), accent, false, 2.0)
		var name_text: String = item.display_name.substr(0, 4)
		draw_string(UITheme.font_bold(), Vector2(4, minf(h * 0.5, 16.0)), name_text,
				HORIZONTAL_ALIGNMENT_LEFT, w - 8, 11, UITheme.WHITE)
		if item != null and item.kind == LootItem.Kind.AMMO:
			draw_string(UITheme.font_mono(), Vector2(w - 4, minf(h * 0.5, 16.0)),
					"%d发" % maxi(0, int(item.data.get("rounds", 0))),
					HORIZONTAL_ALIGNMENT_RIGHT, w - 8, 9, accent)
		draw_string(UITheme.font_mono(), Vector2(4, h - 4),
				"%d×%d" % [footprint.x, footprint.y],
				HORIZONTAL_ALIGNMENT_LEFT, w - 8, 9, accent)
