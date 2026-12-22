## Pre-raid loadout screen. The missing link between the stash and the raid:
##   left   — equipment slots (two guns, armour, helmet, rig, backpack, safe box)
##   middle — the live raid grid (pocket row + rig rows + backpack rows) and the
##            secure container grid
##   right  — the stash, filtered by category; click to equip or pack
##
## Guns and gear are equipment, not grid items, so clicking one in the stash
## equips it into its slot (the previous item returns to the stash). Loose
## objects (ammo, meds, parts, salvage) auto-fit into the bag, then the safe box.
## Everything is written back to MetaSave on close, so the prepared kit survives
## the scene change and a crash.
class_name LoadoutUI
extends CanvasLayer

signal closed

const FILTERS: Array[String] = ["全部", "收集品", "配件", "弹药", "药物"]

var _open: bool = false
var _bag: InventoryComponent
var _secure: InventoryComponent
var _bag_grid: GridPanel
var _secure_grid: GridPanel
var _slots_box: VBoxContainer
var _rows: VBoxContainer
var _credits: Label
var _toast: Label
var _bag_title: Label
var _secure_title: Label
var _filter: int = 0
var _slot_rows: Array[Dictionary] = []
var _detail: Label
var _map_buttons: Array[Button] = []


func _ready() -> void:
	layer = 22
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()


func is_open() -> bool:
	return _open


func open() -> void:
	if _open:
		return
	_open = true
	visible = true
	_rebuild_from_meta()
	refresh()
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close() -> void:
	if not _open:
		return
	_commit()
	_open = false
	visible = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not _open or not event is InputEventKey:
		return
	var key: InputEventKey = event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_R:
		if _bag_grid.selected != null and _bag_grid.rotate_selected():
			refresh()
		elif _secure_grid.selected != null and _secure_grid.rotate_selected():
			refresh()
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------- #
# Meta <-> grids
# --------------------------------------------------------------------------- #
func _rebuild_from_meta() -> void:
	# Persist whatever is currently packed before rebuilding: equipping a rig
	# rebuilds the grids, and uncommitted items would otherwise vanish.
	if _bag != null and _secure != null:
		_commit()
	var cols: int = MetaSave.bag_columns()
	var rows: int = MetaSave.bag_rows()
	_bag = InventoryComponent.new()
	_bag.set_size(cols, rows)
	_load_placements(_bag, MetaSave.loadout.get("bag", []))

	var sec: Vector2i = MetaSave.secure_size()
	_secure = InventoryComponent.new()
	if sec.x > 0 and sec.y > 0:
		_secure.set_size(sec.x, sec.y)
		_load_placements(_secure, MetaSave.loadout.get("secure", []))
	else:
		_secure.set_size(1, 1)
	_bag_grid.bind(_bag, 40.0)
	_secure_grid.bind(_secure, 36.0)
	_bag_grid.visible = true
	_secure_grid.visible = sec.x > 0
	if _bag_title != null:
		_bag_title.text = "背包 / BAG   %d×%d" % [cols, rows]
	if _secure_title != null:
		_secure_title.text = "安全箱 / SECURE   %d×%d · 死亡不丢失" % [sec.x, sec.y] \
				if sec.x > 0 else "安全箱 / SECURE   未装备"


func _load_placements(inv: InventoryComponent, list: Array) -> void:
	for entry: Variant in list:
		var e: Dictionary = entry as Dictionary
		var item_dict: Variant = e.get("item", null)
		if not item_dict is Dictionary:
			continue
		var item: LootItem = LootItem.from_dict(item_dict)
		var pos: Vector2i = Vector2i(int(e.get("x", 0)), int(e.get("y", 0)))
		var rotated: bool = bool(e.get("rotated", false))
		if not inv.can_place(item, pos, rotated):
			var spot: Dictionary = inv.find_place_any(item)
			if spot.is_empty():
				# Grid shrank (a rig was removed): the item goes back to the stash.
				MetaSave.stash.append(item.to_dict())
				continue
			pos = spot["pos"]
			rotated = bool(spot["rotated"])
		inv.place(item, pos, rotated)


func _commit() -> void:
	var bag_placements: Array = []
	for p: Dictionary in _bag.placements:
		var item: LootItem = p["item"] as LootItem
		var pos: Vector2i = p["pos"]
		bag_placements.append({"item": item.to_dict(), "x": pos.x, "y": pos.y,
				"rotated": bool(p["rotated"])})
	var secure_placements: Array = []
	for p: Dictionary in _secure.placements:
		var item: LootItem = p["item"] as LootItem
		var pos: Vector2i = p["pos"]
		secure_placements.append({"item": item.to_dict(), "x": pos.x, "y": pos.y,
				"rotated": bool(p["rotated"])})
	MetaSave.set_prepared_grids(bag_placements, secure_placements)


# --------------------------------------------------------------------------- #
# Actions
# --------------------------------------------------------------------------- #
func _on_stash_clicked(index: int) -> void:
	if index < 0 or index >= MetaSave.stash.size():
		return
	var item: LootItem = LootItem.from_dict(MetaSave.stash[index])
	if item.is_equipment():
		var err: String = MetaSave.equip_from_stash(index)
		if err != "":
			_toast_message(err, UITheme.BAD)
			return
		_toast_message("已装备 %s" % item.display_name, UITheme.GREEN)
		_rebuild_from_meta()
	else:
		var placed: bool = false
		if _bag.add(item):
			placed = true
		elif _secure_grid.visible and _secure.add(item):
			placed = true
		if not placed:
			_toast_message("背包已满 · 先装备更大的胸挂或背包", UITheme.BAD)
			return
		MetaSave.stash.remove_at(index)
		MetaSave.save()
		_toast_message("已装入 %s" % item.display_name, UITheme.GREEN)
	refresh()


func _on_unequip(slot_key: String) -> void:
	MetaSave.unequip(slot_key)
	_rebuild_from_meta()
	refresh()


func _on_unequip_weapon(index: int) -> void:
	MetaSave.unequip_weapon(index)
	refresh()


## Moves every packed item back to the stash (and re-fits the grids).
func _unpack_all() -> void:
	for item: LootItem in _bag.items():
		MetaSave.stash.append(item.to_dict())
	for item: LootItem in _secure.items():
		MetaSave.stash.append(item.to_dict())
	_bag.clear()
	_secure.clear()
	_commit()
	refresh()
	_toast_message("背包已清空 · 物品已归还仓库", UITheme.MUTED)


func _sell_all_salvage() -> void:
	var gained: int = MetaSave.sell_all_salvage()
	if gained > 0:
		_toast_message("出售收集品 +%d" % gained, UITheme.GREEN)
	else:
		_toast_message("仓库里没有可出售的收集品", UITheme.MUTED)
	refresh()


func _toast_message(text: String, color: Color) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.add_theme_color_override("font_color", color)


# --------------------------------------------------------------------------- #
# Raid map selection
# --------------------------------------------------------------------------- #
func _refresh_map() -> void:
	for i: int in range(_map_buttons.size()):
		var btn: Button = _map_buttons[i]
		if btn != null:
			btn.button_pressed = i == MetaSave.selected_map()


func _on_map_selected(id: int) -> void:
	MetaSave.set_selected_map(id)
	_refresh_map()
	_toast_message("作战区域 · %s" % RunState.MAP_NAMES[id], UITheme.GREEN)


# --------------------------------------------------------------------------- #
# Refresh
# --------------------------------------------------------------------------- #
func refresh() -> void:
	if _credits == null:
		return
	_credits.text = "%d" % MetaSave.credits
	_refresh_slots()
	_refresh_stash()
	_refresh_map()
	if _bag_title != null:
		_bag_title.text = "背包 / BAG   %d×%d" % [_bag.columns, _bag.rows]
	if _secure_grid != null and _secure_grid.visible:
		_secure_title.text = "安全箱 / SECURE   %d×%d · 死亡不丢失" % [
				_secure.columns, _secure.rows]


func _refresh_slots() -> void:
	for child: Node in _slots_box.get_children():
		_slots_box.remove_child(child)
		child.queue_free()
	var weapons: Array = MetaSave.loadout.get("weapons", [])
	for i: int in range(MetaSave.MAX_WEAPONS):
		var item: Dictionary = weapons[i] if i < weapons.size() else {}
		var sub: String = ""
		if not item.is_empty():
			sub = LootItem.from_dict(item).summary()
		_slots_box.add_child(_slot_row(
				"枪械 %d" % (i + 1),
				String(item.get("name", "")), sub, not item.is_empty(),
				func() -> void: _on_unequip_weapon(i)))
	if weapons.is_empty():
		var hint: Label = UITheme.label("未携带枪械 · 出击时空手携行战术匕首", 9,
				UITheme.WARN, false, false)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_slots_box.add_child(hint)
	for slot: String in MetaSave.GEAR_SLOTS:
		var item: Dictionary = MetaSave.gear_dict(slot)
		var name_text: String = String(item.get("name", ""))
		var sub: String = ""
		if not item.is_empty():
			sub = LootItem.from_dict(item).summary()
		_slots_box.add_child(_slot_row(
				MetaSave.GEAR_SLOT_NAMES[MetaSave.GEAR_SLOTS.find(slot)],
				name_text, sub, not item.is_empty(),
				func() -> void: _on_unequip(slot)))


func _slot_row(tag: String, name_text: String, sub: String, equipped: bool,
		on_unequip: Callable) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 44)
	row.add_theme_constant_override("separation", 8)
	var tag_label: Label = UITheme.label(tag, 10, UITheme.MUTED, true, true)
	tag_label.custom_minimum_size = Vector2(48, 0)
	row.add_child(tag_label)
	var info: VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 0)
	info.add_child(UITheme.label(name_text if equipped else "— 未装备",
			13, UITheme.WHITE if equipped else UITheme.FAINT, equipped, false))
	if sub != "":
		info.add_child(UITheme.label(sub, 9, UITheme.MUTED, false, false))
	row.add_child(info)
	if equipped:
		var btn: Button = UITheme.button("卸下", false)
		btn.custom_minimum_size = Vector2(60, 28)
		btn.pressed.connect(on_unequip)
		row.add_child(btn)
	return row


func _refresh_stash() -> void:
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var shown: int = 0
	for i: int in range(MetaSave.stash.size()):
		var d: Dictionary = MetaSave.stash[i] as Dictionary
		var item: LootItem = LootItem.from_dict(d)
		if not _passes_filter(item):
			continue
		shown += 1
		_rows.add_child(_stash_row(i, item))
	if shown == 0:
		var empty: Label = UITheme.label("— 仓库中暂无此类物品 —", 12, UITheme.FAINT, false, false)
		empty.custom_minimum_size = Vector2(0, 60)
		_rows.add_child(empty)


func _passes_filter(item: LootItem) -> bool:
	match _filter:
		1:
			return item.kind == LootItem.Kind.SALVAGE
		2:
			return item.kind == LootItem.Kind.ATTACHMENT
		3:
			return item.kind == LootItem.Kind.AMMO
		4:
			return item.kind == LootItem.Kind.MED
		_:
			return true


func _stash_row(index: int, item: LootItem) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 52)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 8)
	var tick: ColorRect = ColorRect.new()
	tick.color = item.color()
	tick.custom_minimum_size = Vector2(3, 28)
	tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tick)
	var info: VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_theme_constant_override("separation", 1)
	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	head.add_child(UITheme.label(item.display_name, 13,
			item.color() if item.is_equipment() else UITheme.WHITE, false, false))
	head.add_child(UITheme.label(item.kind_tag(), 9, UITheme.FAINT, true, false))
	info.add_child(head)
	info.add_child(UITheme.label(item.summary(), 10, UITheme.MUTED, false, false))
	row.add_child(info)
	var btn: Button = UITheme.button("装备" if item.is_equipment() else "装入", false)
	btn.custom_minimum_size = Vector2(64, 30)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.pressed.connect(func() -> void: _on_stash_clicked(index))
	row.add_child(btn)
	return row


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build() -> void:
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.008, 0.012, 0.010, 0.92)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.position = Vector2(-620, -350)
	panel.size = Vector2(1240, 700)
	panel.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.020, 0.030, 0.024, 0.99), UITheme.GREEN, 1,
					Vector4(18, 14, 18, 14)))
	add_child(panel)

	var outer: VBoxContainer = VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)

	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	head.custom_minimum_size = Vector2(0, 40)
	head.add_child(UITheme.label("战前准备 / PRE-RAID LOADOUT", 20, UITheme.GREEN, true, true))
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(UITheme.label("余额 / CREDITS", 10, UITheme.MUTED, true, true))
	_credits = UITheme.number("0", 22, UITheme.GREEN)
	head.add_child(_credits)
	var close_btn: Button = UITheme.button("[ESC] 关闭", false)
	close_btn.pressed.connect(close)
	head.add_child(close_btn)
	outer.add_child(head)

	var rule: ColorRect = ColorRect.new()
	rule.color = UITheme.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	outer.add_child(rule)

	var body: HBoxContainer = HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(body)

	# ---- Left: equipment slots ------------------------------------------- #
	var left: VBoxContainer = VBoxContainer.new()
	left.custom_minimum_size = Vector2(320, 0)
	left.add_theme_constant_override("separation", 6)
	body.add_child(left)
	left.add_child(UITheme.label("装备槽 / EQUIPMENT", 11, UITheme.GREEN, true, true))
	_slots_box = VBoxContainer.new()
	_slots_box.add_theme_constant_override("separation", 2)
	left.add_child(_slots_box)
	left.add_child(UITheme.label("作战地图 / RAID MAP", 11, UITheme.GREEN, true, true))
	var map_row: HBoxContainer = HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 6)
	for i: int in range(RunState.MAP_NAMES.size()):
		var idx: int = i
		var btn: Button = UITheme.button(RunState.MAP_NAMES[i], false)
		btn.toggle_mode = true
		btn.custom_minimum_size = Vector2(0, 30)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(func() -> void: _on_map_selected(idx))
		map_row.add_child(btn)
		_map_buttons.append(btn)
	left.add_child(map_row)
	var filler: Control = Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(filler)
	left.add_child(UITheme.label(
			"口袋 1 行 + 胸挂 + 背包 = 局内背包行数", 10, UITheme.FAINT, false, false))

	# ---- Middle: grids --------------------------------------------------- #
	var mid: VBoxContainer = VBoxContainer.new()
	mid.custom_minimum_size = Vector2(420, 0)
	mid.add_theme_constant_override("separation", 10)
	body.add_child(mid)
	_bag_title = UITheme.label("背包 / BAG   6×1", 11, UITheme.GREEN, true, true)
	mid.add_child(_bag_title)
	_bag_grid = GridPanel.new()
	_bag_grid.title = ""
	_bag_grid.accent = UITheme.GREEN
	mid.add_child(_bag_grid)
	_secure_title = UITheme.label("安全箱 / SECURE   未装备", 11, UITheme.WARN, true, true)
	mid.add_child(_secure_title)
	_secure_grid = GridPanel.new()
	_secure_grid.title = ""
	_secure_grid.accent = UITheme.WARN
	mid.add_child(_secure_grid)
	mid.add_child(UITheme.label("双击背包物品可整理 · [R] 旋转选中物品",
			10, UITheme.FAINT, false, false))

	# ---- Right: stash ---------------------------------------------------- #
	var right: VBoxContainer = VBoxContainer.new()
	right.custom_minimum_size = Vector2(400, 0)
	right.add_theme_constant_override("separation", 6)
	body.add_child(right)
	var rhead: HBoxContainer = HBoxContainer.new()
	rhead.add_theme_constant_override("separation", 6)
	rhead.add_child(UITheme.label("仓库 / STASH", 11, UITheme.GREEN, true, true))
	var rspacer: Control = Control.new()
	rspacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rhead.add_child(rspacer)
	var unpack: Button = UITheme.button("清空背包", false)
	unpack.custom_minimum_size = Vector2(84, 26)
	unpack.pressed.connect(_unpack_all)
	rhead.add_child(unpack)
	right.add_child(rhead)

	var tabs: HBoxContainer = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	for i: int in range(FILTERS.size()):
		var idx: int = i
		var tab: Button = UITheme.button(FILTERS[i], false)
		tab.custom_minimum_size = Vector2(0, 26)
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.toggle_mode = true
		tab.button_pressed = i == 0
		tab.pressed.connect(func() -> void:
			_filter = idx
			for j: int in range(tabs.get_child_count()):
				var b: Button = tabs.get_child(j) as Button
				if b != null:
					b.button_pressed = j == idx
			_refresh_stash())
		tabs.add_child(tab)
	right.add_child(tabs)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 420)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 2)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)

	var sell: Button = UITheme.button("出售全部收集品", false)
	sell.custom_minimum_size = Vector2(0, 32)
	sell.pressed.connect(_sell_all_salvage)
	right.add_child(sell)

	_toast = UITheme.label("点击仓库物品：装备类直接换装，其余自动装入背包",
			10, UITheme.MUTED, false, false)
	outer.add_child(_toast)
