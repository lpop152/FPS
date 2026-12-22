## Shop: buys every catalogue entry straight into the stash. Prices come from
## ItemCatalog so a gun costs the same here, in the stash's sell price and in
## the loadout summary. Buying never equips — the loadout screen decides what
## actually goes into the raid.
class_name ShopUI
extends CanvasLayer

signal closed

var _open: bool = false
var _rows: VBoxContainer
var _credits: Label
var _toast: Label
var _filter: int = 0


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
	refresh()
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not _open or not event is InputEventKey:
		return
	var key: InputEventKey = event as InputEventKey
	if key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


func refresh() -> void:
	if _rows == null:
		return
	_credits.text = "%d" % MetaSave.credits
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var entries: Array[Dictionary] = ItemCatalog.shop_entries()
	var group_name: String = ItemCatalog.GROUPS[_filter] if _filter < ItemCatalog.GROUPS.size() else ""
	for entry: Dictionary in entries:
		if String(entry["group"]) != group_name:
			continue
		var item: LootItem = entry["item"] as LootItem
		var price: int = int(entry["price"])
		_rows.add_child(_row(item, price))


func _owned_count(item: LootItem) -> int:
	var n: int = 0
	for d: Variant in MetaSave.stash:
		if String((d as Dictionary).get("id", "")) == String(item.item_id):
			n += 1
	for entry: Variant in MetaSave.loadout.get("weapons", []):
		var w: Dictionary = entry as Dictionary
		if String(w.get("id", "")) == String(item.item_id):
			n += 1
	for slot: String in MetaSave.GEAR_SLOTS:
		var g: Dictionary = MetaSave.gear_dict(slot)
		if String(g.get("id", "")) == String(item.item_id):
			n += 1
	return n


func _row(item: LootItem, price: int) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 58)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 12)
	var tick: ColorRect = ColorRect.new()
	tick.color = item.color()
	tick.custom_minimum_size = Vector2(4, 34)
	tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tick)
	var tag: Label = UITheme.label(item.rarity_tag(), 9, item.color(), true, true)
	tag.custom_minimum_size = Vector2(56, 0)
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tag)
	var info: VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_theme_constant_override("separation", 1)
	info.add_child(UITheme.label(item.display_name, 15, UITheme.WHITE, true, false))
	var sub: String = item.summary()
	var note: String = item.shelf_note()
	if note != "":
		sub += "   ·   " + note
	info.add_child(UITheme.label(sub, 10, UITheme.MUTED, false, false))
	row.add_child(info)
	var owned: int = _owned_count(item)
	if owned > 0:
		var owned_label: Label = UITheme.label("持有 %d" % owned, 10, UITheme.FAINT, false, false)
		owned_label.custom_minimum_size = Vector2(56, 0)
		owned_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(owned_label)
	var price_label: Label = UITheme.number("%d" % price, 17, UITheme.GREEN)
	price_label.custom_minimum_size = Vector2(80, 0)
	price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(price_label)
	var btn: Button = UITheme.button("购买", true)
	btn.custom_minimum_size = Vector2(84, 34)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.disabled = MetaSave.credits < price
	btn.pressed.connect(func() -> void:
		if MetaSave.buy(item.item_id):
			_toast_message("已购买 %s · -%d" % [item.display_name, price], UITheme.GREEN)
		else:
			_toast_message("余额不足", UITheme.BAD)
		refresh())
	row.add_child(btn)
	return row


func _toast_message(text: String, color: Color) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.add_theme_color_override("font_color", color)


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
	panel.position = Vector2(-560, -330)
	panel.size = Vector2(1120, 660)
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
	head.add_child(UITheme.label("军需商店 / REQUISITION", 20, UITheme.GREEN, true, true))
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

	var tabs: HBoxContainer = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	for i: int in range(ItemCatalog.GROUPS.size()):
		var idx: int = i
		var tab: Button = UITheme.button(ItemCatalog.GROUPS[i], false)
		tab.custom_minimum_size = Vector2(0, 30)
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab.toggle_mode = true
		tab.button_pressed = i == 0
		tab.pressed.connect(func() -> void:
			_filter = idx
			for j: int in range(tabs.get_child_count()):
				var b: Button = tabs.get_child(j) as Button
				if b != null:
					b.button_pressed = j == idx
			refresh())
		tabs.add_child(tab)
	outer.add_child(tabs)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 460)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 2)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)

	_toast = UITheme.label("购买后物品进入仓库 · 到战前准备界面装备或装入背包",
			10, UITheme.MUTED, false, false)
	outer.add_child(_toast)
