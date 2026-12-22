## Training terminal UI. Two faces share one modal CanvasLayer:
##   1) Mission select — three timed-shooting difficulties, click to accept.
##   2) Result — grade, hits, score, retry / back.
## A slim always-on progress strip shows the live countdown and hit counter
## while a mission runs (it is NOT modal and never eats gameplay input).
## Built procedurally — no .tscn. Style mirrors AttachmentUI.
class_name MissionUI
extends CanvasLayer

signal closed
## Fired when the player accepts a difficulty (also used by "retry").
signal mission_accepted(index: int)

## Local aliases of the shared palette (see UITheme).
const C_PANEL := Color(0.027, 0.037, 0.031, 0.97)
const C_PANEL_LIGHT := Color(0.043, 0.058, 0.047, 0.96)
const C_BORDER := Color(0.34, 0.45, 0.36, 0.55)
const C_ACCENT := Color(0.647, 1.000, 0.180)
const C_ACCENT_DIM := Color(0.36, 0.62, 0.13, 0.9)
const C_TEXT := Color(0.918, 0.945, 0.910)
const C_MUTED := Color(0.470, 0.545, 0.480)
const C_WARN := Color(1.0, 0.74, 0.32)
const C_BAD := Color(1.0, 0.40, 0.36)

var _mission: TrainingMission
var _menu: PauseMenu
var _open: bool = false
var _last_index: int = 0

var _dim: ColorRect
var _panel: PanelContainer
var _select_view: Control
var _result_view: Control
var _cards: Array[Button] = []
var _card_icons: Array[Control] = []
var _card_names: Array[Label] = []
var _card_descs: Array[Label] = []
var _result_title: Label
var _result_sub: Label
var _result_grade: Label
var _result_stats: Label
var retry_btn: Button

var _progress: PanelContainer
var _progress_name: Label
var _progress_time: Label
var _progress_hits: Label
var _progress_bar: ProgressBar


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 32
	# Hidden at start: otherwise the full-screen Centre container (layer 32)
	# sits above the pause menu (layer 10) and swallows every menu click.
	visible = false
	_build_ui()
	_set_progress_visible(false)


func bind(mission: TrainingMission, menu: PauseMenu) -> void:
	_mission = mission
	_menu = menu
	if _mission != null:
		_mission.state_changed.connect(_on_state_changed)
		_mission.tick.connect(_on_tick)
	_refresh_card_text()


func is_open_ui() -> bool:
	return _open


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build_ui() -> void:
	var vp: Vector2 = get_viewport().get_visible_rect().size
	if vp.x <= 0.0:
		vp = Vector2(1280, 720)

	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = Color(0.006, 0.014, 0.022, 0.82)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.visible = false
	add_child(_dim)

	var centre: CenterContainer = CenterContainer.new()
	centre.name = "Centre"
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Full-screen container must not eat clicks outside the panel; only the
	# panel and its buttons should capture the mouse.
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)

	_panel = PanelContainer.new()
	_panel.name = "MissionPanel"
	_panel.custom_minimum_size = Vector2(minf(940.0, vp.x - 40.0), minf(540.0, vp.y - 40.0))
	_panel.add_theme_stylebox_override("panel", _make_style(
			C_PANEL, C_BORDER, 1, 0, Vector4(0, 0, 0, 0)))
	_panel.theme = UITheme.theme()
	_panel.visible = false
	centre.add_child(_panel)

	# Bracket overlay, exactly on the plate edges.
	var frame: UIFrame = UIFrame.new()
	frame.name = "Brackets"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.bracket_len = 24.0
	frame.fill_alpha = 0.0
	frame.top_accent = 0.16
	_panel.add_child(frame)

	var margin: MarginContainer = MarginContainer.new()
	margin.name = "Margin"
	_margin(margin, 24, 18, 24, 16)
	_panel.add_child(margin)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.name = "VBox"
	vbox.set("theme_override_constants/separation", 10)
	margin.add_child(vbox)

	vbox.add_child(_build_header())
	_select_view = _build_select_view()
	vbox.add_child(_select_view)
	_result_view = _build_result_view()
	vbox.add_child(_result_view)
	vbox.add_child(_build_footer())

	_progress = _build_progress()
	add_child(_progress)


func _build_header() -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Header"
	row.custom_minimum_size = Vector2(0, 44)
	var title: Label = _label("训练终端", 25, C_ACCENT)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(title)
	var sub: Label = _label("// TIMED SHOOTING PROGRAM", 12, C_MUTED)
	sub.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(sub)
	var close: Button = Button.new()
	close.name = "CloseBtn"
	close.text = "✕  关闭"
	close.custom_minimum_size = Vector2(96, 36)
	_style_button(close, false)
	close.pressed.connect(close_ui)
	row.add_child(close)
	return row


func _build_select_view() -> Control:
	var wrap: VBoxContainer = VBoxContainer.new()
	wrap.name = "SelectView"
	wrap.set("theme_override_constants/separation", 12)
	wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var intro: Label = _label("选择一项限时打靶考核。接取后进入靶场，在时限内命中足够次数的靶子即可通过。", 14, C_TEXT)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wrap.add_child(intro)

	var row: HBoxContainer = HBoxContainer.new()
	row.name = "Cards"
	row.set("theme_override_constants/separation", 14)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	wrap.add_child(row)

	var count: int = 3
	if _mission != null:
		count = _mission.get_level_count()
	for i: int in range(count):
		row.add_child(_build_card(i))
	return wrap


func _build_card(index: int) -> Control:
	var card: Button = Button.new()
	card.name = "Card%d" % index
	card.custom_minimum_size = Vector2(0, 320)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.alignment = HORIZONTAL_ALIGNMENT_CENTER
	card.add_theme_font_size_override("font_size", 15)
	card.add_theme_color_override("font_color", C_TEXT)
	_style_button(card, false)
	var idx: int = index
	card.pressed.connect(_accept.bind(idx))
	_cards.append(card)

	var inner: VBoxContainer = VBoxContainer.new()
	inner.set("theme_override_constants/separation", 8)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(inner)

	var icon: Control = Control.new()
	icon.name = "Icon"
	icon.custom_minimum_size = Vector2(120, 96)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(_draw_target_icon.bind(icon, index))
	inner.add_child(icon)
	_card_icons.append(icon)

	var name_text: String = "任务 %d" % (index + 1)
	var desc_text: String = ""
	if _mission != null:
		name_text = _mission.level_name(index)
		desc_text = _mission.level_desc(index)
	var name_lbl: Label = _label(name_text, 18, C_ACCENT)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(name_lbl)
	_card_names.append(name_lbl)
	var desc_lbl: Label = _label(desc_text, 13, C_MUTED)
	desc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	inner.add_child(desc_lbl)
	_card_descs.append(desc_lbl)
	var go: Label = _label("▶ 接取任务", 14, C_ACCENT)
	go.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(go)
	return card


func _build_result_view() -> Control:
	var wrap: VBoxContainer = VBoxContainer.new()
	wrap.name = "ResultView"
	wrap.set("theme_override_constants/separation", 12)
	wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	wrap.visible = false

	_result_title = _label("任务完成", 34, C_ACCENT)
	_result_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(_result_title)
	_result_sub = _label("", 15, C_MUTED)
	_result_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(_result_sub)

	_result_grade = _label("S", 88, C_ACCENT)
	_result_grade.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(_result_grade)

	_result_stats = _label("", 17, C_TEXT)
	_result_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(_result_stats)

	var btns: HBoxContainer = HBoxContainer.new()
	btns.set("theme_override_constants/separation", 14)
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	retry_btn = Button.new()
	retry_btn.name = "RetryBtn"
	retry_btn.text = "↻  再来一次"
	retry_btn.custom_minimum_size = Vector2(150, 42)
	_style_button(retry_btn, true)
	retry_btn.pressed.connect(_retry)
	btns.add_child(retry_btn)
	var back: Button = Button.new()
	back.name = "BackBtn"
	back.text = "返回终端"
	back.custom_minimum_size = Vector2(130, 42)
	_style_button(back, false)
	back.pressed.connect(_show_select)
	btns.add_child(back)
	wrap.add_child(btns)
	return wrap


func _build_footer() -> Control:
	var hint: Label = _label("ESC 关闭面板  ·  命中靶子计入成绩，打空或脱靶不计分", 12, C_MUTED)
	hint.custom_minimum_size = Vector2(0, 20)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return hint


func _build_progress() -> PanelContainer:
	var p: PanelContainer = PanelContainer.new()
	p.name = "Progress"
	p.set_anchors_preset(Control.PRESET_TOP_WIDE)
	p.set("anchor_top", 0.0)
	p.set("anchor_bottom", 0.0)
	p.offset_top = 12.0
	p.offset_bottom = 74.0
	p.offset_left = 360.0
	p.offset_right = -360.0
	p.add_theme_stylebox_override("panel", _make_style(
			Color(0.072, 0.111, 0.020, 0.88), C_ACCENT_DIM, 1, 10, Vector4(2, 10, 2, 10)))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.set("theme_override_constants/separation", 4)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(vbox)

	var row: HBoxContainer = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_name = _label("训练任务", 14, C_ACCENT)
	_progress_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_progress_name)
	_progress_hits = _label("命中 0 / 8", 14, C_TEXT)
	row.add_child(_progress_hits)
	_progress_time = _label("30.0s", 18, C_WARN)
	row.add_child(_progress_time)
	vbox.add_child(row)

	_progress_bar = ProgressBar.new()
	_progress_bar.custom_minimum_size = Vector2(0, 10)
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 1.0
	_progress_bar.value = 0.0
	_progress_bar.show_percentage = false
	_progress_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_bar.add_theme_stylebox_override("background", _make_style(
			Color(0.133, 0.206, 0.037, 0.9), Color(0, 0, 0, 0), 0, 4))
	var fill: StyleBoxFlat = _make_style(C_ACCENT, Color(0, 0, 0, 0), 0, 4)
	_progress_bar.add_theme_stylebox_override("fill", fill)
	vbox.add_child(_progress_bar)
	return p


# --------------------------------------------------------------------------- #
# Modal lifecycle
# --------------------------------------------------------------------------- #
func open() -> void:
	if _open:
		return
	_show_select()
	_open = true
	visible = true
	_dim.visible = true
	_panel.visible = true
	if _menu != null:
		_menu.input_locked = true
	get_tree().paused = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func show_result(success: bool, hits: int, target: int, score: int, grade: String) -> void:
	if _open:
		return
	_result_title.text = "任务通过" if success else "任务失败"
	_result_title.add_theme_color_override("font_color", C_ACCENT if success else C_BAD)
	_result_grade.text = grade
	var grade_col: Color = C_ACCENT if grade in ["S", "A"] else (C_WARN if grade in ["B", "C"] else C_BAD)
	_result_grade.add_theme_color_override("font_color", grade_col)
	_result_sub.text = "评级 %s  ·  %s" % [grade, "达标" if success else "未达标"]
	_result_stats.text = "命中 %d / %d    得分 %d" % [hits, target, score]
	_result_view.visible = true
	_select_view.visible = false
	_open = true
	visible = true
	_dim.visible = true
	_panel.visible = true
	if _menu != null:
		_menu.input_locked = true
	get_tree().paused = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close() -> void:
	if not _open:
		return
	_open = false
	_dim.visible = false
	_panel.visible = false
	get_tree().paused = false
	if _menu != null:
		_menu.input_locked = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


func close_ui() -> void:
	close()


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------- #
# Actions
# --------------------------------------------------------------------------- #
func _refresh_card_text() -> void:
	if _mission == null:
		return
	for i: int in range(_card_names.size()):
		if i >= _mission.get_level_count():
			continue
		_card_names[i].text = _mission.level_name(i)
		_card_descs[i].text = _mission.level_desc(i)


func _show_select() -> void:
	_select_view.visible = true
	_result_view.visible = false


func _accept(index: int) -> void:
	_last_index = index
	# Close the modal first so gameplay resumes, then let Main start the run.
	close()
	mission_accepted.emit(index)


func _retry() -> void:
	_accept(_last_index)


# --------------------------------------------------------------------------- #
# Mission state → UI
# --------------------------------------------------------------------------- #
func _on_state_changed(state: int) -> void:
	if state == TrainingMission.State.RUNNING:
		_set_progress_visible(true)
		if _mission != null:
			_progress_name.text = "训练 · %s" % _mission.level_name(_mission.level_index)
	else:
		_set_progress_visible(false)


func _on_tick(remaining: float, hits: int, target: int) -> void:
	if not _progress.visible:
		return
	_progress_hits.text = "命中 %d / %d" % [hits, target]
	_progress_time.text = "%.1fs" % remaining
	_progress_time.modulate = C_BAD if remaining <= 5.0 else C_WARN
	_progress_bar.value = clampf(float(hits) / maxf(1.0, float(target)), 0.0, 1.0)


func _set_progress_visible(value: bool) -> void:
	if _progress != null:
		_progress.visible = value


# --------------------------------------------------------------------------- #
# Drawing / style helpers
# --------------------------------------------------------------------------- #
func _draw_target_icon(icon: Control, index: int) -> void:
	var s: Vector2 = icon.size
	if s.x <= 0.0:
		return
	var c: Vector2 = s * 0.5
	var base: float = minf(s.x, s.y) * 0.42
	# Difficulty reads as brightness, never as a second hue.
	var col: Color = [Color(0.36, 0.62, 0.13, 1.0), Color(0.52, 0.82, 0.16, 1.0), C_ACCENT][index]
	# Concentric bullseye rings; ring count rises with difficulty.
	var rings: int = 2 + index
	for i: int in range(rings):
		var r: float = base * (1.0 - float(i) / float(rings + 1))
		icon.draw_arc(c, r, 0.0, TAU, 48, col, 3.0, true)
	icon.draw_circle(c, base * 0.16, col)


## Primary = solid signal-green plate with black type. Secondary = near-black
## plate with a hairline border that turns green on hover. Cards are secondary
## so the only saturated surfaces in the panel are the selected action.
func _style_button(btn: Button, primary: bool) -> void:
	var normal_bg: Color = C_ACCENT if primary else Color(0.043, 0.058, 0.047, 0.92)
	var hover_bg: Color = Color(0.78, 1.0, 0.42, 1.0) if primary else Color(0.065, 0.090, 0.070, 0.96)
	var border: Color = C_ACCENT if primary else C_BORDER
	var border_hover: Color = C_ACCENT
	btn.add_theme_stylebox_override("normal", _sb(normal_bg, border, 1, 0))
	btn.add_theme_stylebox_override("hover", _sb(hover_bg, border_hover, 1, 0))
	btn.add_theme_stylebox_override("pressed", _sb(C_ACCENT, C_ACCENT, 1, 0))
	btn.add_theme_stylebox_override("focus", _sb(Color(0, 0, 0, 0), C_ACCENT, 1, 0))
	btn.add_theme_color_override("font_color", Color(0.024, 0.031, 0.026) if primary else C_TEXT)
	btn.add_theme_color_override("font_hover_color", Color(0.024, 0.031, 0.026) if primary else C_ACCENT)
	btn.add_theme_color_override("font_pressed_color", Color(0.024, 0.031, 0.026))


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


func _sb(bg: Color, border: Color, bw: int, _radius: int) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_border_width_all(bw)
	sb.border_color = border
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 6.0
	return sb


func _make_style(bg: Color, border: Color, bw: int, _radius: int,
		content: Vector4 = Vector4(10, 8, 10, 8)) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_border_width_all(bw)
	sb.border_color = border
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = content.x
	sb.content_margin_top = content.y
	sb.content_margin_right = content.z
	sb.content_margin_bottom = content.w
	return sb
