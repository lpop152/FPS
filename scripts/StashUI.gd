## Stash screen. Everything the player owns but has not prepared for a raid:
## loot hauled out, guns carried back, spare parts, ammo boxes, meds and gear.
## Salvage sells for full value; gear sells for 55% so buying and reselling is
## never a money loop.
class_name StashUI
extends CanvasLayer

signal closed

const FILTERS: Array[String] = ["全部", "收集品", "武器", "配件", "弹药", "药物", "装备"]

var _open: bool = false
var _rows: VBoxContainer
var _credits: Label
var _total: Label
var _count: Label
var _toast: Label
var _filter: int = 0
var _scroll: ScrollContainer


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
	_total.text = "%d" % MetaSave.stash_total_value()
	_count.text = "%d" % MetaSave.stash.size()
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var shown: int = 0
	for i: int in range(MetaSave.stash.size()):
		var item: LootItem = LootItem.from_dict(MetaSave.stash[i])
		if not _passes(item):
			continue
		shown += 1
		_rows.add_child(_row(i, item))
	if shown == 0:
		var empty: Label = UITheme.label("— 仓库中暂无此类物品 —", 13, UITheme.FAINT, false, false)
		empty.custom_minimum_size = Vector2(0, 80)
		_rows.add_child(empty)


func _passes(item: LootItem) -> bool:
	match _filter:
		1:
			return item.kind == LootItem.Kind.SALVAGE
		2:
			return item.kind == LootItem.Kind.WEAPON
		3:
			return item.kind == LootItem.Kind.ATTACHMENT
		4:
			return item.kind == LootItem.Kind.AMMO
		5:
			return item.kind == LootItem.Kind.MED
		6:
			return item.kind == LootItem.Kind.ARMOR or item.kind == LootItem.Kind.HELMET \
					or item.kind == LootItem.Kind.RIG or item.kind == LootItem.Kind.BACKPACK \
					or item.kind == LootItem.Kind.SECURE
		_:
			return true


func _row(index: int, item: LootItem) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, 52)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 10)
	var tick: ColorRect = ColorRect.new()
	tick.color = item.color()
	tick.custom_minimum_size = Vector2(4, 30)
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
	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	head.add_child(UITheme.label(item.display_name, 14, UITheme.WHITE, true, false))
	head.add_child(UITheme.label(item.kind_tag(), 9, UITheme.FAINT, false, false))
	info.add_child(head)
	info.add_child(UITheme.label(item.summary(), 10, UITheme.MUTED, false, false))
	row.add_child(info)
	var price: Label = UITheme.number("%d" % ItemCatalog.sell_price(item), 16, UITheme.GREEN)
	price.custom_minimum_size = Vector2(64, 0)
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(price)
	var btn: Button = UITheme.button("出售", false)
	btn.custom_minimum_size = Vector2(72, 30)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.pressed.connect(func() -> void:
		var gained: int = MetaSave.sell_at(index)
		if gained > 0:
			_toast_message("出售 %s · +%d" % [item.display_name, gained], UITheme.GREEN)
		refresh())
	row.add_child(btn)
	return row


func _sell_salvage() -> void:
	var gained: int = MetaSave.sell_all_salvage()
	if gained > 0:
		_toast_message("批量出售收集品 · +%d" % gained, UITheme.GREEN)
	else:
		_toast_message("没有可出售的收集品", UITheme.MUTED)
	refresh()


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
	head.add_child(UITheme.label("仓库 / STASH", 20, UITheme.GREEN, true, true))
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

	var main: VBoxContainer = VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 6)
	body.add_child(main)

	var tabs: HBoxContainer = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	for i: int in range(FILTERS.size()):
		var idx: int = i
		var tab: Button = UITheme.button(FILTERS[i], false)
		tab.custom_minimum_size = Vector2(0, 28)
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
	main.add_child(tabs)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size = Vector2(0, 440)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 2)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)

	_toast = UITheme.label("收集品按全额出售 · 装备按 55% 回收", 10, UITheme.MUTED, false, false)
	main.add_child(_toast)

	# ---- Summary column -------------------------------------------------- #
	var side: VBoxContainer = VBoxContainer.new()
	side.custom_minimum_size = Vector2(280, 0)
	side.add_theme_constant_override("separation", 8)
	body.add_child(side)

	var stats: PanelContainer = PanelContainer.new()
	stats.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.030, 0.042, 0.034, 0.95), UITheme.LINE_SOFT, 1,
					Vector4(14, 10, 14, 10)))
	side.add_child(stats)
	var sv: VBoxContainer = VBoxContainer.new()
	sv.add_theme_constant_override("separation", 4)
	stats.add_child(sv)
	sv.add_child(UITheme.label("仓库估值 / ESTIMATE", 10, UITheme.MUTED, true, true))
	_total = UITheme.number("0", 30, UITheme.GREEN)
	sv.add_child(_total)
	var count_row: HBoxContainer = HBoxContainer.new()
	count_row.add_child(UITheme.label("物品数量", 11, UITheme.MUTED, false, false))
	var cs: Control = Control.new()
	cs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	count_row.add_child(cs)
	_count = UITheme.number("0", 14, UITheme.TEXT)
	count_row.add_child(_count)
	sv.add_child(count_row)

	var sell_all: Button = UITheme.button("一键出售收集品", true)
	sell_all.custom_minimum_size = Vector2(0, 40)
	sell_all.pressed.connect(_sell_salvage)
	side.add_child(sell_all)

	var tip: Label = UITheme.label(
			"出售获得货币，\n用于在商店购买枪械、\n弹药、药物与装备。\n\n"
			+ "收集品 = 全额\n装备/枪械 = 55%",
			11, UITheme.FAINT, false, false)
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(tip)
