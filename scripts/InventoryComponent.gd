## Grid-backed inventory. Items occupy a rectangular footprint of cells and can
## be rotated 90°; placement is a real 2D packing puzzle, not a slot counter.
## Each placement is stored as {item: LootItem, pos: Vector2i, rotated: bool}.
## The backing `cells` grid caches which item owns each cell for O(1) queries.
## RefCounted + typed signals — owned by RaidLevel/Lootable, not a scene node.
class_name InventoryComponent
extends RefCounted

## Fired on any content/layout change: used-cell count, total cells, total value.
signal changed(used: int, capacity: int, value: int)
signal item_added(item: LootItem)

@export var columns: int = 6
@export var rows: int = 5

## Array[LootItem] or null, length = columns * rows.
var cells: Array = []
## Array[Dictionary] of placements; the UI reads this to draw the grid.
var placements: Array[Dictionary] = []


func _init() -> void:
	_rebuild_grid()


func _rebuild_grid() -> void:
	cells.clear()
	for i: int in range(maxi(1, columns) * maxi(1, rows)):
		cells.append(null)


func set_size(cols: int, rws: int) -> void:
	columns = maxi(1, cols)
	rows = maxi(1, rws)
	_rebuild_grid()
	placements.clear()


## Grow/shrink the grid while keeping every existing item. When growing this
## is lossless; on shrink, items that no longer fit are re-fitted row-major.
func resize_preserving(cols: int, rws: int) -> void:
	var new_cols: int = maxi(1, cols)
	var new_rows: int = maxi(1, rws)
	if new_cols == columns and new_rows == rows:
		return
	var previous: Array[Dictionary] = []
	for p: Dictionary in placements:
		previous.append({"item": p["item"], "pos": p["pos"], "rotated": p["rotated"]})
	columns = new_cols
	rows = new_rows
	_rebuild_grid()
	placements.clear()
	for p: Dictionary in previous:
		var item: LootItem = p["item"] as LootItem
		var pos: Vector2i = p["pos"]
		var rotated: bool = bool(p["rotated"])
		if not can_place(item, pos, rotated):
			var spot: Dictionary = find_place_any(item)
			if spot.is_empty():
				continue
			pos = spot["pos"]
			rotated = bool(spot["rotated"])
		place(item, pos, rotated)


func capacity() -> int:
	return columns * rows


func used_cells() -> int:
	var used: int = 0
	for p: Dictionary in placements:
		var item: LootItem = p["item"] as LootItem
		used += _footprint(item, bool(p["rotated"])).x * _footprint(item, bool(p["rotated"])).y
	return used


func free_cells() -> int:
	return maxi(0, capacity() - used_cells())


func total_value() -> int:
	var sum: int = 0
	for p: Dictionary in placements:
		sum += (p["item"] as LootItem).value
	return sum


func is_empty() -> bool:
	return placements.is_empty()


func _footprint(item: LootItem, rotated: bool) -> Vector2i:
	if rotated:
		return Vector2i(item.size.y, item.size.x)
	return item.size


func _idx(pos: Vector2i) -> int:
	return pos.y * columns + pos.x


func _in_bounds(pos: Vector2i) -> bool:
	return pos.x >= 0 and pos.y >= 0 and pos.x < columns and pos.y < rows


func item_at(pos: Vector2i) -> LootItem:
	if not _in_bounds(pos):
		return null
	return cells[_idx(pos)] as LootItem


func placement_of(item: LootItem) -> Dictionary:
	for p: Dictionary in placements:
		if p["item"] == item:
			return p
	return {}


## Whether `item` (optionally rotated) fits at `pos`, ignoring its own current
## cells so a selected item can be repositioned within its own footprint.
func can_place(item: LootItem, pos: Vector2i, rotated: bool) -> bool:
	if item == null:
		return false
	var fp: Vector2i = _footprint(item, rotated)
	for dx: int in range(fp.x):
		for dy: int in range(fp.y):
			var cell: Vector2i = pos + Vector2i(dx, dy)
			if not _in_bounds(cell):
				return false
			var occupant: LootItem = cells[_idx(cell)] as LootItem
			if occupant != null and occupant != item:
				return false
	return true


## Place/move an item at pos with a rotation. Caller must have checked can_place.
func place(item: LootItem, pos: Vector2i, rotated: bool) -> bool:
	if not can_place(item, pos, rotated):
		return false
	var existing: Dictionary = placement_of(item)
	if not existing.is_empty():
		_clear_item_cells(item)
		placements.erase(existing)
	var p: Dictionary = {"item": item, "pos": pos, "rotated": rotated}
	placements.append(p)
	var fp: Vector2i = _footprint(item, rotated)
	for dx: int in range(fp.x):
		for dy: int in range(fp.y):
			cells[_idx(pos + Vector2i(dx, dy))] = item
	item_added.emit(item)
	_changed()
	return true


## First fit scanning row-major, optionally rotated. Returns the chosen pos or
## (-1,-1) when nothing fits. Used for auto-collect from containers.
func find_place(item: LootItem, rotated: bool = false) -> Vector2i:
	if item == null:
		return Vector2i(-1, -1)
	var fp: Vector2i = _footprint(item, rotated)
	if fp.x > columns or fp.y > rows:
		return Vector2i(-1, -1)
	for y: int in range(rows - fp.y + 1):
		for x: int in range(columns - fp.x + 1):
			if can_place(item, Vector2i(x, y), rotated):
				return Vector2i(x, y)
	return Vector2i(-1, -1)


## Try both orientations via find_place. Returns a placement dict or {}.
func find_place_any(item: LootItem) -> Dictionary:
	var pos: Vector2i = find_place(item, false)
	if pos.x >= 0:
		return {"pos": pos, "rotated": false}
	pos = find_place(item, true)
	if pos.x >= 0:
		return {"pos": pos, "rotated": true}
	return {}


func can_add(item: LootItem) -> bool:
	return not find_place_any(item).is_empty()


## Auto-add an item wherever it fits (trying unrotated, then rotated).
func add(item: LootItem) -> bool:
	var spot: Dictionary = find_place_any(item)
	if spot.is_empty():
		return false
	return place(item, spot["pos"], bool(spot["rotated"]))


## Repack everything big-first into a dense layout. If the greedy pass cannot
## reproduce a feasible packing, the original layout is restored untouched.
func auto_arrange() -> bool:
	if placements.is_empty():
		return false
	var original: Array[Dictionary] = []
	for p: Dictionary in placements:
		original.append({"item": p["item"], "pos": p["pos"], "rotated": p["rotated"]})
	var all: Array = items()
	all.sort_custom(func(a, b) -> bool:
		var aa: LootItem = a as LootItem
		var bb: LootItem = b as LootItem
		if aa.slots() == bb.slots():
			return aa.value > bb.value
		return aa.slots() > bb.slots())
	clear()
	for it: LootItem in all:
		if not add(it):
			clear()
			for p: Dictionary in original:
				place(p["item"] as LootItem, p["pos"], bool(p["rotated"]))
			return false
	return true


## Rotate an item in place. If the taller/wider footprint no longer fits, try
## nudging it left/up within its bounding area; otherwise fail without changes.
func rotate(item: LootItem) -> bool:
	var p: Dictionary = placement_of(item)
	if p.is_empty():
		return false
	var new_rot: bool = not bool(p["rotated"])
	var old_pos: Vector2i = p["pos"]
	if can_place(item, old_pos, new_rot):
		return place(item, old_pos, new_rot)
	# Try shifting the anchor so the rotated footprint stays in bounds.
	var fp: Vector2i = _footprint(item, new_rot)
	for y: int in range(maxi(0, old_pos.y - fp.y), old_pos.y + 1):
		for x: int in range(maxi(0, old_pos.x - fp.x), old_pos.x + 1):
			var candidate: Vector2i = Vector2i(x, y)
			if can_place(item, candidate, new_rot):
				return place(item, candidate, new_rot)
	return false


func remove(item: LootItem) -> bool:
	var p: Dictionary = placement_of(item)
	if p.is_empty():
		return false
	_clear_item_cells(item)
	placements.erase(p)
	_changed()
	return true


func _clear_item_cells(item: LootItem) -> void:
	for i: int in range(cells.size()):
		if cells[i] == item:
			cells[i] = null


func clear() -> void:
	if placements.is_empty():
		return
	placements.clear()
	for i: int in range(cells.size()):
		cells[i] = null
	_changed()


func items() -> Array:
	var out: Array = []
	for p: Dictionary in placements:
		out.append(p["item"])
	return out


func to_dict() -> Dictionary:
	var arr: Array = []
	for p: Dictionary in placements:
		var item: LootItem = p["item"] as LootItem
		var pos: Vector2i = p["pos"]
		arr.append({
			"item": item.to_dict(), "x": pos.x, "y": pos.y, "rotated": bool(p["rotated"]),
		})
	return {"columns": columns, "rows": rows, "placements": arr}


func from_dict(d: Dictionary) -> void:
	columns = maxi(1, int(d.get("columns", columns)))
	rows = maxi(1, int(d.get("rows", rows)))
	_rebuild_grid()
	placements.clear()
	for e: Variant in d.get("placements", []):
		var entry: Dictionary = e as Dictionary
		if entry == null:
			continue
		var item: LootItem = LootItem.from_dict(entry.get("item", {}))
		var pos: Vector2i = Vector2i(int(entry.get("x", 0)), int(entry.get("y", 0)))
		var rotated: bool = bool(entry.get("rotated", false))
		if can_place(item, pos, rotated):
			place(item, pos, rotated)


func _changed() -> void:
	changed.emit(used_cells(), capacity(), total_value())
