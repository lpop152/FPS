## Range-side meta progression terminal. Spends credits banked from successful
## extractions on small permanent upgrades and on unlocking stronger perks for
## the run draft. Never mutates the weapon's base config: the raid applies the
## purchased levels on top of a fresh RunState at deployment time.
class_name UpgradeTerminalUI
extends CanvasLayer

signal closed

var _open: bool = false
var _credits: Label
var _rows: VBoxContainer
var _hint: Label


func _ready() -> void:
	layer = 34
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
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	refresh()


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
	if _credits == null:
		return
	_credits.text = "%d" % MetaSave.credits
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()

	_build_section("永久强化 / PERMANENT UPGRADES")
	for i: int in range(MetaSave.UPGRADE_KEYS.size()):
		var key: StringName = MetaSave.UPGRADE_KEYS[i]
		var cost: int = MetaSave.upgrade_cost(key)
		var level: int = MetaSave.upgrade_level(key)
		var button_text: String = ("已满级" if cost < 0 else "购买 / %d" % cost)
		var on_buy: Callable = func(k: StringName) -> void:
			if MetaSave.buy_upgrade(k):
				refresh()
		_add_row("%02d" % (i + 1), MetaSave.UPGRADE_NAMES[i],
				"%s    LV.%d/%d" % [MetaSave.UPGRADE_DESCS[i], level,
						MetaSave.UPGRADE_MAX[i]],
				button_text, cost >= 0 and MetaSave.credits >= cost,
				on_buy.bind(key))

	_build_section("词条解锁 / DRAFT EXPANSION")
	for mod: RaidModifier in ModifierPool.unlockable():
		var cost: int = _perk_cost(mod)
		var owned: bool = MetaSave.is_unlocked(mod.id)
		var on_unlock: Callable = func(m: RaidModifier, c: int) -> void:
			if MetaSave.unlock_modifier(m.id, c):
				refresh()
		_add_row(mod.rarity_name(), mod.display_name, mod.description,
				"已解锁" if owned else "解锁 / %d" % cost,
				not owned and MetaSave.credits >= cost,
				on_unlock.bind(mod, cost))


func _perk_cost(mod: RaidModifier) -> int:
	return 350 + mod.rarity * 250


func _build_section(title: String) -> void:
	var tag: Label = UITheme.label(title, 12, UITheme.GREEN, true, true)
	tag.custom_minimum_size = Vector2(0, 28)
	_rows.add_child(tag)


func _add_row(tag_text: String, name_text: String, desc: String,
		button_text: String, affordable: bool, action: Callable) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size = Vector2(0, 56)
	var tag: Label = UITheme.label(tag_text, 10, UITheme.MUTED, true, true)
	tag.custom_minimum_size = Vector2(72, 0)
	row.add_child(tag)

	var info: VBoxContainer = VBoxContainer.new()
	info.add_theme_constant_override("separation", 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_child(UITheme.label(name_text, 14, UITheme.WHITE, true, false))
	info.add_child(UITheme.label(desc, 11, UITheme.MUTED, false, false))
	row.add_child(info)

	var button: Button = UITheme.button(button_text, affordable)
	button.custom_minimum_size = Vector2(128, 36)
	button.disabled = not affordable
	button.pressed.connect(action)
	row.add_child(button)
	_rows.add_child(row)


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build() -> void:
	var dim: ColorRect = ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.006, 0.012, 0.010, 0.88)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var centre: CenterContainer = CenterContainer.new()
	centre.name = "Centre"
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)

	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(880, 640)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.020, 0.030, 0.024, 0.98)
	sb.border_color = UITheme.GREEN
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 18.0
	sb.content_margin_top = 14.0
	sb.content_margin_right = 18.0
	sb.content_margin_bottom = 14.0
	panel.add_theme_stylebox_override("panel", sb)
	centre.add_child(panel)

	var body: VBoxContainer = VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	panel.add_child(body)
	body.add_child(UITheme.label("OUT-OF-RAID / PROGRESSION TERMINAL",
			10, UITheme.MUTED, true, true))

	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override("separation", 16)
	head.custom_minimum_size = Vector2(0, 40)
	head.add_child(UITheme.label("成长终端", 24, UITheme.GREEN, true, true))
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(UITheme.label("余额 / CREDITS", 11, UITheme.MUTED, true, true))
	_credits = UITheme.number("0", 24, UITheme.GREEN)
	head.add_child(_credits)
	body.add_child(head)

	var rule: ColorRect = ColorRect.new()
	rule.color = UITheme.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	body.add_child(rule)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 500)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 4)
	scroll.add_child(_rows)

	_hint = UITheme.label("[ESC] 关闭 · 永久强化在下次部署时生效 · 词条解锁后进入三选一池",
			11, UITheme.FAINT, false, true)
	body.add_child(_hint)
