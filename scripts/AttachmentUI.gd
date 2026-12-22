## Visual gunsmith workbench. Opens on F at the workbench, pauses gameplay,
## frees the cursor and lets the player click hotspots directly on a centred
## weapon silhouette to swap barrel / muzzle / optic / stock parts.
## ESC or the close button saves and exits. Built procedurally — no .tscn.
class_name AttachmentUI
extends CanvasLayer

signal closed

const SLOT_NAMES: Array[String] = ["枪管", "枪口", "准镜", "枪托"]
const SLOT_SUBTITLES: Array[String] = [
	"改变枪管长度与弹道表现",
	"控制后坐、枪口焰与散布",
	"决定瞄准视野与瞄准精度",
	"影响恢复速度与移动散布",
]
const OPTION_DESC: Array[Array] = [
	["标准长度 · 均衡操控", "加长枪管 · 精度/弹速提升", "短枪管 · 灵活但散布增大"],
	["无附加装置", "补偿器 · 后坐显著降低", "消焰器 · 枪口焰大幅减少",
		"消音器 · 更隐蔽、弹速略降"],
	["机械瞄具 · 视野最开阔", "红点镜 · 1倍快速锁定", "3倍镜 · 放大远距精准射手",
		"4倍镜 · 更远距、视野更窄"],
	["标准枪托", "战术枪托 · 恢复更快", "轻型枪托 · 机动性更好"],
]

## Local aliases of the shared palette (see UITheme). Keeping the old names
## means every widget below stays untouched while the look changes globally.
const C_PANEL := Color(0.027, 0.037, 0.031, 0.97)
const C_PANEL_LIGHT := Color(0.043, 0.058, 0.047, 0.96)
const C_BORDER := Color(0.34, 0.45, 0.36, 0.55)
const C_ACCENT := Color(0.647, 1.000, 0.180)
## No second accent colour: selection is expressed with the same green.
const C_ACCENT_WARM := Color(0.647, 1.000, 0.180)
const C_TEXT := Color(0.918, 0.945, 0.910)
const C_MUTED := Color(0.470, 0.545, 0.480)

## Preview illustration palette. The hardware is neutral gunmetal so the
## green reads as a holographic edge light, not as painted plastic.
const GUN_METAL := Color(0.173, 0.196, 0.184, 1.0)
const GUN_DARK := Color(0.071, 0.082, 0.075, 1.0)
const GUN_EDGE := Color(0.647, 1.000, 0.180, 0.80)
const GUN_ACCENT := Color(0.647, 1.000, 0.180, 0.45)
const WOOD := Color(0.196, 0.141, 0.098, 1.0)

var _weapon: Weapon
var _menu: PauseMenu
var _open: bool = false
var _sel_weapon: int = 0
var _sel_slot: int = 0
var _time: float = 0.0

var _panel: PanelContainer
var _gun_stage: Control
var _title_label: Label
var _caption_label: Label
var _slot_title: Label
var _slot_subtitle: Label
var _weapon_tabs: Array[Button] = []
var _hotspots: Array[Button] = []
var _option_buttons: Array[Button] = []
var _option_icons: Array[Control] = []
var _stat_bars: Array[ProgressBar] = []
var _stat_values: Array[Label] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 32
	visible = false
	_build_ui()


## Bind gameplay refs after Main has created them.
func bind(weapon: Weapon, menu: PauseMenu) -> void:
	_weapon = weapon
	_menu = menu
	if _weapon != null:
		_weapon.attachment_changed.connect(_on_attachment_changed)


func is_open_ui() -> bool:
	return _open


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build_ui() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	if vp.x <= 0.0:
		vp = Vector2(1280, 720)

	var dim: ColorRect = ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.008, 0.015, 0.028, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var centre: CenterContainer = CenterContainer.new()
	centre.name = "Centre"
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(centre)

	_panel = PanelContainer.new()
	_panel.name = "GunsmithPanel"
	_panel.custom_minimum_size = Vector2(minf(1100.0, vp.x - 40.0), minf(600.0, vp.y - 40.0))
	_panel.add_theme_stylebox_override("panel", _make_style(
			C_PANEL, C_BORDER, 1, 0, Vector4(0, 0, 0, 0)))
	_panel.theme = UITheme.theme()
	centre.add_child(_panel)

	# Thin white corner brackets float over the plate; the panel's own stylebox
	# now has no padding so the frame lands exactly on its edges.
	var frame: UIFrame = UIFrame.new()
	frame.name = "Brackets"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.bracket_len = 26.0
	frame.fill_alpha = 0.0
	frame.top_accent = 0.14
	_panel.add_child(frame)

	var margin: MarginContainer = MarginContainer.new()
	margin.name = "Margin"
	_margin(margin, 22, 18, 22, 16)
	_panel.add_child(margin)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.name = "VBox"
	vbox.set("theme_override_constants/separation", 9)
	margin.add_child(vbox)

	vbox.add_child(_build_header())
	vbox.add_child(_build_weapon_tabs())

	var main: HBoxContainer = HBoxContainer.new()
	main.name = "Main"
	main.set("theme_override_constants/separation", 18)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(main)

	main.add_child(_build_gun_stage())
	main.add_child(_build_option_panel())

	vbox.add_child(_build_stats())
	vbox.add_child(_build_footer())

	_refresh()


func _build_header() -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Header"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.custom_minimum_size = Vector2(0, 46)

	var left: VBoxContainer = VBoxContainer.new()
	left.set("theme_override_constants/separation", 2)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(left)

	_title_label = _label("枪械工作台", 25, C_ACCENT)
	left.add_child(_title_label)
	_caption_label = _label("点击枪身上的节点更换配件 · 修改即时生效", 12, C_MUTED)
	left.add_child(_caption_label)

	var close: Button = Button.new()
	close.text = "完成   ESC"
	close.custom_minimum_size = Vector2(128, 42)
	close.add_theme_font_size_override("font_size", 14)
	close.add_theme_color_override("font_color", C_TEXT)
	close.add_theme_stylebox_override("normal", _make_style(
			Color(0.035, 0.047, 0.039, 0.95), C_BORDER, 1, 0))
	close.add_theme_stylebox_override("hover", _make_style(
			Color(0.075, 0.100, 0.082, 0.98), C_ACCENT, 1, 0))
	close.pressed.connect(close_ui)
	row.add_child(close)
	return row


func _build_weapon_tabs() -> Control:
	var tabs: HBoxContainer = HBoxContainer.new()
	tabs.name = "WeaponTabs"
	tabs.set("theme_override_constants/separation", 10)
	tabs.custom_minimum_size = Vector2(0, 40)
	for i: int in range(Weapon.WEAPON_NAMES.size()):
		var btn: Button = Button.new()
		btn.name = "WeaponTab%d" % i
		btn.text = Weapon.WEAPON_CODES[i]
		btn.custom_minimum_size = Vector2(132, 38)
		btn.add_theme_font_size_override("font_size", 15)
		btn.add_theme_color_override("font_color", C_TEXT)
		btn.add_theme_font_override("font", UITheme.font_bold())
		btn.add_theme_stylebox_override("normal", _make_style(
				Color(0.024, 0.031, 0.026, 0.92), C_BORDER, 1, 0))
		btn.pressed.connect(_on_weapon_tab_pressed.bind(i))
		tabs.add_child(btn)
		_weapon_tabs.append(btn)
	return tabs


func _build_gun_stage() -> Control:
	var frame: PanelContainer = PanelContainer.new()
	frame.name = "GunFrame"
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.custom_minimum_size = Vector2(560, 260)
	frame.add_theme_stylebox_override("panel", _make_style(
			Color(0.047, 0.073, 0.013, 0.92), Color(0.310, 0.479, 0.086, 0.75), 1, 10))

	_gun_stage = Control.new()
	_gun_stage.name = "GunStage"
	_gun_stage.mouse_filter = Control.MOUSE_FILTER_STOP
	_gun_stage.draw.connect(_on_gun_draw)
	frame.add_child(_gun_stage)

	var caption: Label = _label("武器预览   /   WEAPON PREVIEW", 11, Color(0.500, 0.772, 0.139, 0.9))
	caption.position = Vector2(14, 8)
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gun_stage.add_child(caption)

	for i: int in range(SLOT_NAMES.size()):
		var hotspot: Button = Button.new()
		hotspot.name = "Hotspot%d" % i
		hotspot.text = SLOT_NAMES[i]
		hotspot.tooltip_text = SLOT_NAMES[i] + " · " + SLOT_SUBTITLES[i]
		hotspot.custom_minimum_size = Vector2(46, 46)
		hotspot.add_theme_font_size_override("font_size", 11)
		hotspot.add_theme_color_override("font_color", Color(0.048, 0.075, 0.013))
		hotspot.add_theme_font_override("font", UITheme.font_bold())
		hotspot.add_theme_stylebox_override("normal", _make_style(
				Color(0.024, 0.031, 0.026, 0.94), Color(0.647, 1.0, 0.180, 0.55), 1, 0))
		hotspot.add_theme_stylebox_override("hover", _make_style(
				Color(0.100, 0.135, 0.110, 0.98), C_ACCENT, 1, 0))
		hotspot.pressed.connect(_on_hotspot_pressed.bind(i))
		_gun_stage.add_child(hotspot)
		_hotspots.append(hotspot)

	_gun_stage.resized.connect(_layout_hotspots)
	return frame


func _build_option_panel() -> Control:
	var wrap: PanelContainer = PanelContainer.new()
	wrap.name = "OptionsFrame"
	wrap.custom_minimum_size = Vector2(300, 0)
	wrap.size_flags_horizontal = Control.SIZE_FILL
	wrap.add_theme_stylebox_override("panel", _make_style(
			C_PANEL_LIGHT, Color(0.393, 0.608, 0.109, 0.85), 1, 10))

	var margin: MarginContainer = MarginContainer.new()
	_margin(margin, 16, 14, 16, 14)
	wrap.add_child(margin)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.set("theme_override_constants/separation", 10)
	margin.add_child(vbox)

	_slot_title = _label("01  枪管", 19, C_ACCENT_WARM)
	vbox.add_child(_slot_title)
	_slot_subtitle = _label("", 11, C_MUTED)
	_slot_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_slot_subtitle)

	var divider: ColorRect = ColorRect.new()
	divider.custom_minimum_size = Vector2(0, 1)
	divider.color = Color(0.429, 0.663, 0.119, 0.5)
	vbox.add_child(divider)

	# One shared card pool sized to the LARGEST slot. Slots with fewer options
	# simply hide their spare cards on refresh (otherwise a 4th muzzle/optic
	# option would index past the 3-item barrel arrays).
	var max_options: int = 0
	for opts: Array in Weapon.ATT_OPTIONS:
		max_options = maxi(max_options, opts.size())
	for option: int in range(max_options):
		var card: Button = Button.new()
		card.name = "OptionCard%d" % option
		card.custom_minimum_size = Vector2(0, 52)
		card.alignment = HORIZONTAL_ALIGNMENT_LEFT
		card.add_theme_font_size_override("font_size", 14)
		card.add_theme_color_override("font_color", C_TEXT)
		card.add_theme_stylebox_override("normal", _make_style(
				Color(0.035, 0.047, 0.039, 0.94), C_BORDER, 1, 0))
		card.add_theme_stylebox_override("hover", _make_style(
				Color(0.075, 0.100, 0.082, 0.98), C_ACCENT, 1, 0))
		card.pressed.connect(_on_option_pressed.bind(option))
		vbox.add_child(card)
		_option_buttons.append(card)

		var row: HBoxContainer = HBoxContainer.new()
		row.name = "CardRow"
		row.set_anchors_preset(Control.PRESET_FULL_RECT)
		row.set("theme_override_constants/separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(row)

		# Transparent icon host drawn by _draw_part_icon().
		var icon: Control = Control.new()
		icon.name = "Icon"
		icon.custom_minimum_size = Vector2(52, 40)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.draw.connect(_on_option_icon_draw.bind(icon, option))
		row.add_child(icon)
		_option_icons.append(icon)

		var text: VBoxContainer = VBoxContainer.new()
		text.set("theme_override_constants/separation", 2)
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.size_flags_vertical = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		var name_text: String = "—"
		var desc_text: String = ""
		if option < Weapon.ATT_OPTIONS[0].size():
			name_text = Weapon.ATT_OPTIONS[0][option]
			desc_text = OPTION_DESC[0][option]
		var name_lbl: Label = _label(name_text, 14, C_TEXT)
		name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.add_child(name_lbl)
		var desc_lbl: Label = _label(desc_text, 10, C_MUTED)
		desc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.add_child(desc_lbl)

	var note: Label = _label("点击卡片即可装配", 10, Color(0.516, 0.797, 0.143, 0.85))
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(note)
	return wrap


func _build_stats() -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Stats"
	row.set("theme_override_constants/separation", 14)
	row.custom_minimum_size = Vector2(0, 50)

	var names: Array[String] = ["射速", "精度", "控制", "弹速"]
	for i: int in range(names.size()):
		var cell: VBoxContainer = VBoxContainer.new()
		cell.set("theme_override_constants/separation", 4)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(cell)

		var head: HBoxContainer = HBoxContainer.new()
		cell.add_child(head)
		var name_lbl: Label = _label(names[i], 11, C_MUTED)
		head.add_child(name_lbl)
		var value_lbl: Label = _label("--", 11, C_ACCENT)
		value_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(value_lbl)
		_stat_values.append(value_lbl)

		var bar: ProgressBar = ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 100.0
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 9)
		bar.add_theme_stylebox_override("background", _make_style(
				Color(0.103, 0.159, 0.029, 0.95), Color(0, 0, 0, 0), 0, 4))
		bar.add_theme_stylebox_override("fill", _make_style(
				Color(0.577, 0.892, 0.161, 1.0), Color(0, 0, 0, 0), 0, 4))
		cell.add_child(bar)
		_stat_bars.append(bar)
	return row


func _build_footer() -> Control:
	var hint: Label = _label(
			"点击枪身节点选择配件   ·   切换枪械会同步手持武器   ·   ESC 保存并退出", 11,
			Color(0.536, 0.828, 0.149, 0.9))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.custom_minimum_size = Vector2(0, 18)
	return hint


# --------------------------------------------------------------------------- #
# Input / lifecycle
# --------------------------------------------------------------------------- #
func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton:
		_gun_stage.queue_redraw()
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _open:
		return
	_time += delta
	# Selected hotspot stays fully lit; the rest breathe gently so the eye is
	# led to the part currently being edited.
	for i: int in range(_hotspots.size()):
		var pulse: float = 0.815 + 0.055 * sin(_time * 2.6 + float(i) * 1.1)
		_hotspots[i].modulate = Color(1, 1, 1, 1.0 if i == _sel_slot else pulse)
	_gun_stage.queue_redraw()


func open() -> void:
	if _open or _weapon == null:
		return
	_open = true
	_sel_weapon = _weapon.current_slot
	_sel_slot = 0
	visible = true
	if _menu != null:
		_menu.input_locked = true
	get_tree().paused = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_refresh_weapon_tabs()
	_refresh()


## Only the guns actually carried can be worked on: the rest are not in the
## player's hands, and switching to them would desync the view-model.
func _refresh_weapon_tabs() -> void:
	for i: int in range(_weapon_tabs.size()):
		var btn: Button = _weapon_tabs[i]
		var owned: bool = _weapon == null or _weapon.is_carried(i)
		btn.disabled = not owned
		btn.modulate = Color(1, 1, 1, 1.0 if owned else 0.35)


## Public alias kept for callers that prefer an explicit verb.
func close_ui() -> void:
	close()


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	get_tree().paused = false
	if _menu != null:
		_menu.input_locked = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


# --------------------------------------------------------------------------- #
# Selection logic
# --------------------------------------------------------------------------- #
func _on_weapon_tab_pressed(slot: int) -> void:
	_select_weapon(slot)


func _on_hotspot_pressed(slot: int) -> void:
	_select_slot(slot)


func _on_option_pressed(option: int) -> void:
	_select_option(option)


func _on_option_icon_draw(icon: Control, option: int) -> void:
	_draw_part_icon(icon, _sel_slot, option)


func _select_weapon(slot: int) -> void:
	if slot < 0 or slot >= Weapon.WEAPON_NAMES.size():
		return
	if _weapon != null and not _weapon.is_carried(slot):
		return
	_sel_weapon = slot
	if _weapon != null and _weapon.current_slot != slot:
		_weapon.switch_weapon(slot)
	_refresh()


func _select_slot(slot: int) -> void:
	_sel_slot = clampi(slot, 0, SLOT_NAMES.size() - 1)
	_refresh_options()
	_refresh_hotspot_styles()
	_gun_stage.queue_redraw()


func _select_option(option: int) -> void:
	if _weapon == null:
		return
	_weapon.set_attachment(_sel_weapon, _sel_slot, option)
	_refresh_options()
	_refresh_stats()
	_refresh_hotspot_styles()
	_gun_stage.queue_redraw()


func _on_attachment_changed(_slot: int, _at_slot: int, _option: int) -> void:
	if not _open:
		return
	_refresh_stats()
	_gun_stage.queue_redraw()


# --------------------------------------------------------------------------- #
# Refresh
# --------------------------------------------------------------------------- #
func _refresh() -> void:
	if _weapon == null:
		return
	_title_label.text = "枪械工作台   /   %s" % Weapon.WEAPON_NAMES[_sel_weapon]
	for i: int in range(_weapon_tabs.size()):
		var selected: bool = (i == _sel_weapon)
		var style: StyleBoxFlat = _make_style(
				Color(0.647, 1.0, 0.180, 0.16) if selected else Color(0.024, 0.031, 0.026, 0.92),
				C_ACCENT if selected else C_BORDER, 1, 0)
		_weapon_tabs[i].add_theme_stylebox_override("normal", style)
		_weapon_tabs[i].add_theme_stylebox_override("disabled", style)
		_weapon_tabs[i].add_theme_color_override("font_color",
				C_ACCENT if selected else C_TEXT)
		_weapon_tabs[i].disabled = selected
	_refresh_hotspot_styles()
	_refresh_options()
	_refresh_stats()
	_layout_hotspots()


func _refresh_hotspot_styles() -> void:
	for i: int in range(_hotspots.size()):
		var selected: bool = (i == _sel_slot)
		_hotspots[i].add_theme_stylebox_override("normal", _make_style(
				C_ACCENT if selected else Color(0.024, 0.031, 0.026, 0.94),
				C_ACCENT if selected else Color(0.647, 1.0, 0.180, 0.55), 1, 0))
		_hotspots[i].add_theme_color_override("font_color",
				Color(0.024, 0.031, 0.026) if selected else C_ACCENT)
		# Selected markers brighten their plate; unselected ones lift to a raised
		# surface and keep green type, so hover never hides the number.
		_hotspots[i].add_theme_stylebox_override("hover", _make_style(
				Color(0.780, 1.000, 0.420) if selected else Color(0.100, 0.135, 0.110),
				C_ACCENT, 1, 0))
		_hotspots[i].add_theme_color_override("font_hover_color",
				Color(0.024, 0.031, 0.026) if selected else C_ACCENT)
		_hotspots[i].text = "%d" % (i + 1)
		_hotspots[i].tooltip_text = SLOT_NAMES[i] + " · " + SLOT_SUBTITLES[i]


func _refresh_options() -> void:
	if _weapon == null:
		return
	_slot_title.text = "%02d   %s" % [_sel_slot + 1, SLOT_NAMES[_sel_slot]]
	_slot_subtitle.text = SLOT_SUBTITLES[_sel_slot]
	var current: int = _weapon.get_attachment(_sel_weapon, _sel_slot)
	# Factory-scope weapons (M24) expose a single optic choice; hide the spare
	# cards and show the built-in scope label instead of the generic 4 options.
	var option_count: int = _weapon.option_count_for(_sel_weapon, _sel_slot)
	for i: int in range(_option_buttons.size()):
		var card: Button = _option_buttons[i]
		card.visible = i < option_count
		if i >= option_count:
			continue
		var selected: bool = (i == current)
		# Selected reads through a thick green left edge + a raised plate, never a
		# green fill — the part glyphs stay legible on top of it.
		var sb: StyleBoxFlat = _make_style(
				Color(0.075, 0.100, 0.082, 0.98) if selected else Color(0.035, 0.047, 0.039, 0.94),
				C_ACCENT if selected else C_BORDER, 1, 0)
		if selected:
			sb.border_width_left = 3
		card.add_theme_stylebox_override("normal", sb)
		var labels: Array[Label] = _find_labels(card)
		if labels.size() >= 1:
			labels[0].text = _weapon.option_name_for(_sel_weapon, _sel_slot, i)
			labels[0].add_theme_color_override("font_color",
					C_ACCENT if selected else C_TEXT)
		if labels.size() >= 2:
			labels[1].text = "枪身自带 · 无法更换" if (_sel_slot == 2 \
					and _weapon.has_builtin_scope(_sel_weapon)) else OPTION_DESC[_sel_slot][i]
		_option_icons[i].queue_redraw()


func _find_labels(node: Node) -> Array[Label]:
	var result: Array[Label] = []
	for child: Node in node.get_children():
		if child is Label:
			result.append(child as Label)
		elif child is Node:
			result.append_array(_find_labels(child))
	return result


func _refresh_stats() -> void:
	if _weapon == null:
		return
	var values: Dictionary = _effective_stats(_sel_weapon)
	var keys: Array[String] = ["fire", "accuracy", "control", "velocity"]
	for i: int in range(keys.size()):
		var v: float = float(values.get(keys[i], 50.0))
		_stat_bars[i].value = v
		_stat_values[i].text = "%d" % int(round(v))


func _effective_stats(slot: int) -> Dictionary:
	var configs: Array = _weapon.get("_slot_config") as Array
	var cfg: Dictionary = {}
	if configs != null and slot >= 0 and slot < configs.size():
		cfg = configs[slot] as Dictionary

	var mult: Dictionary = {
		"spread_aim": 1.0, "recoil": 1.0, "bullet_speed": 1.0,
		"recover": 1.0, "flash": 1.0,
	}
	for s: int in range(SLOT_NAMES.size()):
		var idx: int = _weapon.get_attachment(slot, s)
		if idx <= 0 or idx >= Weapon.ATT_MODS[s].size():
			continue
		var mods: Dictionary = Weapon.ATT_MODS[s][idx]
		for key: String in mods:
			if mult.has(key):
				mult[key] = float(mult[key]) * float(mods[key])

	var fire_rate: float = float(cfg.get("fire_rate", 0.1))
	var spread: float = float(cfg.get("spread_aim", 0.004)) * float(mult["spread_aim"])
	var recoil: float = float(cfg.get("recoil_pitch", 1.8)) * float(mult["recoil"])
	var speed: float = float(cfg.get("bullet_speed", 220.0)) * float(mult["bullet_speed"])
	return {
		"fire": clampf(100.0 - (fire_rate - 0.08) / 0.22 * 68.0, 20.0, 96.0),
		"accuracy": clampf(100.0 - spread / 0.008 * 72.0, 20.0, 97.0),
		"control": clampf(100.0 - recoil / 3.6 * 70.0, 20.0, 96.0),
		"velocity": clampf(speed / 280.0 * 100.0, 25.0, 100.0),
	}


# --------------------------------------------------------------------------- #
# Hotspot layout
# --------------------------------------------------------------------------- #
func _layout_hotspots() -> void:
	if _gun_stage == null or _hotspots.is_empty():
		return
	var s: Vector2 = _gun_stage.size
	if s.x <= 0.0 or s.y <= 0.0:
		return
	for i: int in range(_hotspots.size()):
		var n: Vector2 = _hotspot_pos(_sel_weapon, i)
		var hs: Vector2 = _hotspots[i].size
		_hotspots[i].position = Vector2(n.x * s.x, n.y * s.y) - hs * 0.5


func _hotspot_pos(weapon: int, slot: int) -> Vector2:
	var barrel_idx: int = 0
	if _weapon != null:
		barrel_idx = _weapon.get_attachment(weapon, 0)
	var muzzle_x: float = 0.91 + ([0.0, 0.035, -0.035][barrel_idx])
	if weapon == 1 or weapon == 4:
		muzzle_x = 0.87 + ([0.0, 0.025, -0.025][barrel_idx])
		var pistol_pos: Array[Vector2] = [
			Vector2(0.66, 0.46), Vector2(muzzle_x, 0.45),
			Vector2(0.70, 0.32), Vector2(0.56, 0.73),
		]
		return pistol_pos[slot]
	var rifle_pos: Array[Vector2] = [
		Vector2(0.66, 0.48), Vector2(muzzle_x, 0.49),
		Vector2(0.46, 0.33), Vector2(0.13, 0.50),
	]
	return rifle_pos[slot]


# --------------------------------------------------------------------------- #
# Procedural weapon rendering
# --------------------------------------------------------------------------- #
func _on_gun_draw() -> void:
	var s: Vector2 = _gun_stage.size
	if s.x <= 0.0 or s.y <= 0.0:
		return
	_draw_grid(s)

	match _sel_weapon:
		1, 4: _draw_pistol(s)
		2: _draw_ak(s)
		3: _draw_shotgun(s)
		5: _draw_sniper(s)
		_: _draw_ar(s)

	# Selected-part locator: a soft halo behind the hotspot.
	var n: Vector2 = _hotspot_pos(_sel_weapon, _sel_slot)
	var c: Vector2 = Vector2(n.x * s.x, n.y * s.y)
	_gun_stage.draw_arc(c, 34.0, 0.0, TAU, 48, Color(0.647, 1.0, 0.180, 0.55), 1.0, true)
	_gun_stage.draw_arc(c, 42.0, 0.0, TAU, 48, Color(0.647, 1.0, 0.180, 0.16), 8.0, true)


func _draw_grid(s: Vector2) -> void:
	var grid: Color = Color(0.509, 0.787, 0.142, 0.06)
	var x: float = 0.0
	while x < s.x:
		_gun_stage.draw_line(Vector2(x, 0), Vector2(x, s.y), grid, 1.0)
		x += 36.0
	var y: float = 0.0
	while y < s.y:
		_gun_stage.draw_line(Vector2(0, y), Vector2(s.x, y), grid, 1.0)
		y += 36.0
	_gun_stage.draw_line(Vector2(0, s.y * 0.52), Vector2(s.x, s.y * 0.52),
			Color(0.607, 0.939, 0.169, 0.16), 1.0)
	var scan_x: float = fmod(_time * 0.16, 1.0) * s.x
	_gun_stage.draw_rect(Rect2(scan_x - 28.0, 0, 56.0, s.y),
			Color(0.710, 1.000, 0.198, 0.035))


func _draw_ar(s: Vector2) -> void:
	var metal: Color = GUN_METAL
	var dark: Color = GUN_DARK
	var edge: Color = GUN_EDGE
	var accent: Color = GUN_ACCENT
	var barrel_idx: int = _weapon.get_attachment(_sel_weapon, 0) if _weapon != null else 0
	var muzzle_idx: int = _weapon.get_attachment(_sel_weapon, 1) if _weapon != null else 0
	var optic_idx: int = _weapon.get_attachment(_sel_weapon, 2) if _weapon != null else 0
	var stock_idx: int = _weapon.get_attachment(_sel_weapon, 3) if _weapon != null else 0
	var end_x: float = [0.91, 0.945, 0.875][barrel_idx]

	# Stock.
	if stock_idx == 2:
		_poly(s, [_pt(0.10, 0.44), _pt(0.29, 0.44), _pt(0.29, 0.55), _pt(0.10, 0.54)], dark, edge)
		_poly(s, [_pt(0.10, 0.44), _pt(0.15, 0.42), _pt(0.15, 0.56), _pt(0.10, 0.54)], metal, edge)
	else:
		_poly(s, [_pt(0.08, 0.43), _pt(0.29, 0.44), _pt(0.29, 0.56), _pt(0.09, 0.56)], metal, edge)
		_poly(s, [_pt(0.08, 0.43), _pt(0.12, 0.42), _pt(0.12, 0.57), _pt(0.08, 0.56)], dark, edge)
		if stock_idx == 1:
			_poly(s, [_pt(0.15, 0.46), _pt(0.25, 0.46), _pt(0.25, 0.53), _pt(0.15, 0.53)],
					Color(0.042, 0.066, 0.012, 1.0), accent, 1.0)

	# Receiver + handguard + rail.
	_poly(s, [_pt(0.28, 0.41), _pt(0.60, 0.41), _pt(0.62, 0.56), _pt(0.30, 0.57)], metal, edge, 1.6)
	_poly(s, [_pt(0.52, 0.43), _pt(0.76, 0.44), _pt(0.76, 0.55), _pt(0.52, 0.55)], dark, edge)
	for i: int in range(7):
		var tx: float = 0.30 + float(i) * 0.042
		_gun_stage.draw_line(_pt(tx, 0.405, s), _pt(tx, 0.385, s), accent, 2.0)
	_poly(s, [_pt(0.56, 0.40), _pt(0.74, 0.41), _pt(0.74, 0.43), _pt(0.56, 0.42)], dark, accent, 1.0)

	# Grip + magazine.
	_poly(s, [_pt(0.38, 0.55), _pt(0.45, 0.56), _pt(0.42, 0.73), _pt(0.35, 0.71)], dark, edge)
	_poly(s, [_pt(0.47, 0.56), _pt(0.55, 0.56), _pt(0.57, 0.77), _pt(0.49, 0.78)], metal, edge)
	_gun_stage.draw_line(_pt(0.49, 0.61, s), _pt(0.57, 0.60, s), accent, 1.0)

	# Barrel length reacts to the equipped barrel.
	_poly(s, [_pt(0.75, 0.475), _pt(end_x, 0.477), _pt(end_x, 0.505), _pt(0.75, 0.505)], dark, edge)
	_draw_muzzle(s, end_x, 0.491, muzzle_idx)
	_draw_optic(s, 0.46, 0.37, optic_idx, edge, accent)


func _draw_ak(s: Vector2) -> void:
	var wood: Color = WOOD
	var dark: Color = GUN_DARK
	var edge: Color = GUN_EDGE
	var steel: Color = GUN_EDGE
	var barrel_idx: int = _weapon.get_attachment(_sel_weapon, 0) if _weapon != null else 0
	var muzzle_idx: int = _weapon.get_attachment(_sel_weapon, 1) if _weapon != null else 0
	var optic_idx: int = _weapon.get_attachment(_sel_weapon, 2) if _weapon != null else 0
	var stock_idx: int = _weapon.get_attachment(_sel_weapon, 3) if _weapon != null else 0
	var end_x: float = [0.91, 0.945, 0.875][barrel_idx]

	# Fixed wooden stock / skeleton tactical stock / light stock.
	if stock_idx == 1:
		_poly(s, [_pt(0.09, 0.43), _pt(0.30, 0.44), _pt(0.30, 0.55), _pt(0.09, 0.55)], dark, steel)
		_poly(s, [_pt(0.13, 0.46), _pt(0.26, 0.46), _pt(0.26, 0.52), _pt(0.13, 0.52)],
				Color(0.033, 0.052, 0.009, 1.0), steel, 1.0)
	else:
		_poly(s, [_pt(0.07, 0.42), _pt(0.30, 0.44), _pt(0.30, 0.57), _pt(0.08, 0.58)], wood, edge)
		_poly(s, [_pt(0.07, 0.42), _pt(0.11, 0.40), _pt(0.12, 0.59), _pt(0.08, 0.58)], dark, edge)
		if stock_idx == 2:
			_poly(s, [_pt(0.12, 0.44), _pt(0.28, 0.45), _pt(0.28, 0.53), _pt(0.12, 0.54)],
					dark, steel, 1.0)

	_poly(s, [_pt(0.29, 0.41), _pt(0.61, 0.41), _pt(0.63, 0.57), _pt(0.31, 0.58)], dark, steel, 1.6)
	_poly(s, [_pt(0.51, 0.44), _pt(0.76, 0.45), _pt(0.76, 0.55), _pt(0.51, 0.55)], wood, edge)
	for i: int in range(4):
		_gun_stage.draw_line(_pt(0.54 + float(i) * 0.055, 0.455, s),
				_pt(0.54 + float(i) * 0.055, 0.535, s), Color(0.12, 0.08, 0.05, 0.9), 2.0)

	# Curved AK magazine.
	_poly(s, [_pt(0.45, 0.57), _pt(0.56, 0.57), _pt(0.62, 0.80), _pt(0.52, 0.82)], dark, steel)
	_poly(s, [_pt(0.35, 0.56), _pt(0.44, 0.57), _pt(0.42, 0.73), _pt(0.34, 0.71)], wood, edge)
	_poly(s, [_pt(0.75, 0.475), _pt(end_x, 0.478), _pt(end_x, 0.507), _pt(0.75, 0.507)], dark, steel)
	_draw_muzzle(s, end_x, 0.492, muzzle_idx)
	_draw_optic(s, 0.47, 0.36, optic_idx, steel, GUN_ACCENT)


func _draw_pistol(s: Vector2) -> void:
	var metal: Color = GUN_METAL
	var dark: Color = GUN_DARK
	var edge: Color = GUN_EDGE
	var accent: Color = GUN_ACCENT
	var barrel_idx: int = _weapon.get_attachment(_sel_weapon, 0) if _weapon != null else 0
	var muzzle_idx: int = _weapon.get_attachment(_sel_weapon, 1) if _weapon != null else 0
	var optic_idx: int = _weapon.get_attachment(_sel_weapon, 2) if _weapon != null else 0
	var stock_idx: int = _weapon.get_attachment(_sel_weapon, 3) if _weapon != null else 0
	var end_x: float = [0.87, 0.895, 0.845][barrel_idx]

	# Slide / frame.
	_poly(s, [_pt(0.28, 0.39), _pt(0.78, 0.39), _pt(0.78, 0.52), _pt(0.28, 0.52)], metal, edge, 1.6)
	_poly(s, [_pt(0.34, 0.50), _pt(0.72, 0.50), _pt(0.70, 0.60), _pt(0.40, 0.60)], dark, edge)
	for i: int in range(5):
		var gx: float = 0.73 - float(i) * 0.018
		_gun_stage.draw_line(_pt(gx, 0.42, s), _pt(gx, 0.49, s), Color(0.060, 0.093, 0.017, 0.9), 2.0)

	# Grip / backstrap reacts to the stock slot.
	var grip_col: Color = metal if stock_idx == 0 else (dark if stock_idx == 1 else Color(0.279, 0.299, 0.279, 1.0))
	_poly(s, [_pt(0.48, 0.59), _pt(0.62, 0.59), _pt(0.58, 0.82), _pt(0.45, 0.80)], grip_col, edge)
	if stock_idx == 1:
		for i: int in range(3):
			_gun_stage.draw_line(_pt(0.48 + float(i) * 0.008, 0.64 + float(i) * 0.05, s),
					_pt(0.59 - float(i) * 0.01, 0.64 + float(i) * 0.05, s), accent, 1.0)

	# Trigger guard.
	_gun_stage.draw_arc(_pt(0.44, 0.61, s), 16.0, PI * 0.15, PI * 0.95, 24, edge, 2.0, true)
	_poly(s, [_pt(0.75, 0.445), _pt(end_x, 0.447), _pt(end_x, 0.48), _pt(0.75, 0.48)], dark, edge)
	_draw_muzzle(s, end_x, 0.464, muzzle_idx, 0.8)
	_draw_optic(s, 0.70, 0.345, optic_idx, edge, accent, 0.85)


func _draw_shotgun(s: Vector2) -> void:
	var wood: Color = WOOD
	var dark: Color = GUN_DARK
	var edge: Color = GUN_EDGE
	var steel: Color = GUN_EDGE
	var barrel_idx: int = _weapon.get_attachment(_sel_weapon, 0) if _weapon != null else 0
	var muzzle_idx: int = _weapon.get_attachment(_sel_weapon, 1) if _weapon != null else 0
	var optic_idx: int = _weapon.get_attachment(_sel_weapon, 2) if _weapon != null else 0
	var stock_idx: int = _weapon.get_attachment(_sel_weapon, 3) if _weapon != null else 0
	var end_x: float = [0.90, 0.95, 0.86][barrel_idx]
	# Wooden stock (or skeleton stock) + receiver.
	if stock_idx == 1:
		_poly(s, [_pt(0.08, 0.43), _pt(0.30, 0.44), _pt(0.30, 0.55), _pt(0.09, 0.56)], dark, steel)
	else:
		_poly(s, [_pt(0.07, 0.42), _pt(0.31, 0.44), _pt(0.31, 0.58), _pt(0.09, 0.59)], wood, edge)
	_poly(s, [_pt(0.30, 0.41), _pt(0.62, 0.41), _pt(0.63, 0.56), _pt(0.31, 0.57)], dark, steel, 1.6)
	# Pump grip + under-barrel tube.
	_poly(s, [_pt(0.52, 0.55), _pt(0.72, 0.56), _pt(0.71, 0.64), _pt(0.53, 0.63)], wood, edge)
	for i: int in range(4):
		_gun_stage.draw_line(_pt(0.55 + float(i) * 0.045, 0.56, s),
				_pt(0.55 + float(i) * 0.045, 0.63, s), dark, 2.0)
	_poly(s, [_pt(0.72, 0.585), _pt(end_x - 0.02, 0.59), _pt(end_x - 0.02, 0.615), _pt(0.72, 0.61)], dark, steel)
	_poly(s, [_pt(0.62, 0.46), _pt(end_x, 0.465), _pt(end_x, 0.495), _pt(0.62, 0.495)], dark, steel)
	_gun_stage.draw_arc(_pt(0.40, 0.60, s), 15.0, PI * 0.15, PI * 0.95, 24, edge, 2.0, true)
	_draw_muzzle(s, end_x, 0.480, muzzle_idx, 1.15)
	_draw_optic(s, 0.45, 0.35, optic_idx, steel, GUN_ACCENT)


func _draw_sniper(s: Vector2) -> void:
	var dark: Color = GUN_DARK
	var metal: Color = GUN_METAL
	var edge: Color = GUN_EDGE
	var accent: Color = GUN_ACCENT
	var barrel_idx: int = _weapon.get_attachment(_sel_weapon, 0) if _weapon != null else 0
	var muzzle_idx: int = _weapon.get_attachment(_sel_weapon, 1) if _weapon != null else 0
	var optic_idx: int = _weapon.get_attachment(_sel_weapon, 2) if _weapon != null else 0
	var stock_idx: int = _weapon.get_attachment(_sel_weapon, 3) if _weapon != null else 0
	var end_x: float = [0.93, 0.975, 0.89][barrel_idx]
	_poly(s, [_pt(0.07, 0.42), _pt(0.33, 0.43), _pt(0.33, 0.56), _pt(0.09, 0.57)], metal, edge)
	_poly(s, [_pt(0.07, 0.42), _pt(0.12, 0.40), _pt(0.13, 0.59), _pt(0.09, 0.57)], dark, edge)
	if stock_idx > 0:
		_poly(s, [_pt(0.15, 0.46), _pt(0.29, 0.46), _pt(0.29, 0.53), _pt(0.15, 0.53)],
				dark, accent, 1.0)
	_poly(s, [_pt(0.32, 0.40), _pt(0.60, 0.40), _pt(0.62, 0.56), _pt(0.33, 0.57)], dark, edge, 1.6)
	_poly(s, [_pt(0.45, 0.56), _pt(0.54, 0.56), _pt(0.56, 0.73), _pt(0.47, 0.74)], metal, edge)
	# Bolt handle.
	_gun_stage.draw_line(_pt(0.55, 0.47, s), _pt(0.60, 0.42, s), accent, 3.0)
	_poly(s, [_pt(0.60, 0.46), _pt(end_x, 0.462), _pt(end_x, 0.49), _pt(0.60, 0.49)], dark, edge)
	_draw_muzzle(s, end_x, 0.476, muzzle_idx, 0.9)
	_draw_optic(s, 0.42, 0.33, optic_idx, edge, accent, 1.15)


func _draw_muzzle(s: Vector2, x: float, y: float, idx: int, scale: float = 1.0) -> void:
	var w: float = 0.045 * scale
	var h: float = 0.028 * scale
	var col: Color = GUN_DARK
	var edge: Color = GUN_EDGE
	_poly(s, [_pt(x, y - h), _pt(x + w, y - h), _pt(x + w, y + h), _pt(x, y + h)], col, edge, 1.2)
	if idx == 1:
		for i: int in range(3):
			var vx: float = x + w * (0.25 + float(i) * 0.25)
			_gun_stage.draw_line(_pt(vx, y - h * 0.6, s), _pt(vx, y + h * 0.6, s),
					Color(0.02, 0.03, 0.04, 1.0), 3.0)
	elif idx == 2:
		for i: int in range(3):
			var px: float = x + w
			var py: float = y - h + float(i) * h
			_gun_stage.draw_line(_pt(px, py, s), _pt(px + 0.022 * scale, py, s), edge, 2.0)
	elif idx == 3:
		# Suppressor: noticeably longer, thin dark tube with a lip at the tip.
		_poly(s, [_pt(x, y - h * 0.8), _pt(x + w * 2.6, y - h * 0.8),
				_pt(x + w * 2.6, y + h * 0.8), _pt(x, y + h * 0.8)],
				GUN_DARK, edge, 1.2)
		_gun_stage.draw_line(_pt(x + w * 2.6, y - h, s), _pt(x + w * 2.6, y + h, s),
				edge, 2.0)


func _draw_optic(s: Vector2, x: float, y: float, idx: int, edge: Color, accent: Color, scale: float = 1.0) -> void:
	if idx == 0:
		# Iron sights: rear ears + front post.
		_poly(s, [_pt(x - 0.03, y + 0.03), _pt(x + 0.03, y + 0.03),
				_pt(x + 0.03, y - 0.02), _pt(x - 0.03, y - 0.02)], GUN_DARK, edge, 1.0)
		_gun_stage.draw_line(_pt(x, y - 0.02, s), _pt(x, y - 0.05, s), edge, 2.0)
		_gun_stage.draw_line(_pt(x + 0.19 * scale, y + 0.04, s),
				_pt(x + 0.19 * scale, y - 0.03, s), edge, 2.0)
	elif idx == 1:
		# Red dot: compact housing + glowing reticle.
		_poly(s, [_pt(x - 0.05, y + 0.035), _pt(x + 0.08, y + 0.035),
				_pt(x + 0.06, y - 0.06), _pt(x - 0.03, y - 0.06)], GUN_DARK, edge, 1.4)
		var c: Vector2 = _pt(x + 0.015, y - 0.015, s)
		_gun_stage.draw_arc(c, 4.0, 0.0, TAU, 24, Color(1.0, 0.18, 0.16, 0.9), 2.0, true)
		_gun_stage.draw_arc(c, 8.0, 0.0, TAU, 24, Color(1.0, 0.18, 0.16, 0.22), 4.0, true)
	elif idx == 2:
		# Low-power scope: tube + two rings + objective.
		_poly(s, [_pt(x - 0.07, y + 0.01), _pt(x + 0.16, y + 0.01),
				_pt(x + 0.16, y - 0.05), _pt(x - 0.07, y - 0.05)], GUN_DARK, edge, 1.4)
		for rx: float in [x - 0.03, x + 0.13]:
			_gun_stage.draw_line(_pt(rx, y + 0.02, s), _pt(rx, y - 0.06, s), accent, 3.0)
		_gun_stage.draw_arc(_pt(x + 0.16, y - 0.02, s), 8.0, 0.0, TAU, 24, accent, 2.0, true)
	else:
		# 4x scope: longer tube, wider objective, blue glass.
		_poly(s, [_pt(x - 0.09, y + 0.012), _pt(x + 0.23, y + 0.012),
				_pt(x + 0.23, y - 0.058), _pt(x - 0.09, y - 0.058)], GUN_DARK, edge, 1.5)
		_poly(s, [_pt(x + 0.19, y + 0.02), _pt(x + 0.27, y + 0.02),
				_pt(x + 0.27, y - 0.07), _pt(x + 0.19, y - 0.07)], GUN_METAL, accent, 1.5)
		for rx: float in [x - 0.04, x + 0.14]:
			_gun_stage.draw_line(_pt(rx, y + 0.025, s), _pt(rx, y - 0.07, s), accent, 3.0)
	_gun_stage.draw_line(_pt(x - 0.08, y + 0.035, s), _pt(x + 0.20, y + 0.035, s), accent, 1.0)


func _poly(s: Vector2, points: Array, fill: Color, outline: Color, width: float = 1.2) -> void:
	var pts: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	for p: Vector2 in points:
		pts.append(_pt(p.x, p.y, s))
		colors.append(fill)
	if pts.size() < 3:
		return
	_gun_stage.draw_polygon(pts, colors)
	var closed: PackedVector2Array = PackedVector2Array(pts)
	closed.append(pts[0])
	_gun_stage.draw_polyline(closed, outline, width, true)


func _pt(x: float, y: float, s: Vector2 = Vector2.ZERO) -> Vector2:
	if s == Vector2.ZERO:
		return Vector2(x, y)
	return Vector2(x * s.x, y * s.y)


# --------------------------------------------------------------------------- #
# Option card icons
# --------------------------------------------------------------------------- #
func _draw_part_icon(icon: Control, slot: int, option: int) -> void:
	var s: Vector2 = icon.size
	if s.x <= 0.0:
		return
	var equipped: int = _weapon.get_attachment(_sel_weapon, slot) if _weapon != null else -1
	var c: Color = C_ACCENT_WARM if equipped == option else Color(0.568, 0.878, 0.158, 0.9)
	var mid: float = s.y * 0.52
	match slot:
		0:
			var len: float = [s.x - 10, s.x - 3, s.x - 18][option]
			icon.draw_line(Vector2(5, mid), Vector2(len, mid), c, 4.0)
			icon.draw_rect(Rect2(len - 4, mid - 7, 5, 14), c)
		1:
			icon.draw_rect(Rect2(11, mid - 7, s.x - 20, 14), c)
			if option == 1:
				for i: int in range(2):
					var px: float = 16.0 + float(i) * 8.0
					icon.draw_line(Vector2(px, mid - 5), Vector2(px, mid + 5), C_TEXT, 2.0)
			elif option == 2:
				for i: int in range(3):
					var px: float = s.x - 10.0
					icon.draw_line(Vector2(px, mid - 5 + float(i) * 5),
							Vector2(px + 5, mid - 5 + float(i) * 5), c, 2.0)
			elif option == 3:
				icon.draw_rect(Rect2(9, mid - 6, s.x - 18, 12), c)
				icon.draw_line(Vector2(s.x - 8, mid - 9), Vector2(s.x - 8, mid + 9), c, 4.0)
		2:
			if option == 0:
				icon.draw_line(Vector2(10, mid + 8), Vector2(10, mid - 6), c, 3.0)
				icon.draw_line(Vector2(s.x - 12, mid + 8), Vector2(s.x - 12, mid - 6), c, 3.0)
			elif option == 1:
				icon.draw_rect(Rect2(8, mid - 8, s.x - 16, 15), c)
				icon.draw_arc(Vector2(s.x * 0.5, mid), 3.5, 0.0, TAU,
						24, Color(1.0, 0.2, 0.2, 1.0), 2.0, true)
			elif option == 2:
				icon.draw_rect(Rect2(6, mid - 6, s.x - 12, 12), c)
				icon.draw_line(Vector2(12, mid - 9), Vector2(12, mid + 9), c, 3.0)
				icon.draw_line(Vector2(s.x - 12, mid - 9), Vector2(s.x - 12, mid + 9), c, 3.0)
			else:
				# 4x: longer tube + oversized objective bell.
				icon.draw_rect(Rect2(4, mid - 5, s.x - 12, 10), c)
				icon.draw_rect(Rect2(s.x - 12, mid - 9, 10, 18), c)
		3:
			icon.draw_line(Vector2(6, mid - 8), Vector2(s.x - 8, mid - 8), c, 3.0)
			icon.draw_line(Vector2(6, mid - 8), Vector2(6, mid + 10), c, 3.0)
			if option == 1:
				icon.draw_line(Vector2(s.x * 0.5, mid - 8), Vector2(s.x * 0.5, mid + 8), c, 2.0)
			elif option == 2:
				icon.draw_line(Vector2(s.x - 8, mid - 8), Vector2(s.x - 14, mid + 6), c, 3.0)


# --------------------------------------------------------------------------- #
# Small helpers
# --------------------------------------------------------------------------- #
func _label(text: String, size: int, color: Color) -> Label:
	var lbl: Label = Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color", color)
	return lbl


func _margin(m: MarginContainer, l: int, t: int, r: int, b: int) -> void:
	m.set("theme_override_constants/margin_left", l)
	m.set("theme_override_constants/margin_top", t)
	m.set("theme_override_constants/margin_right", r)
	m.set("theme_override_constants/margin_bottom", b)


func _make_style(bg: Color, border: Color, bw: int, _radius: int,
		content: Vector4 = Vector4(10, 8, 10, 8)) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = bw
	sb.border_width_top = bw
	sb.border_width_right = bw
	sb.border_width_bottom = bw
	# Hard right angles everywhere — the interface has no rounded geometry.
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = content.x
	sb.content_margin_top = content.y
	sb.content_margin_right = content.z
	sb.content_margin_bottom = content.w
	return sb
