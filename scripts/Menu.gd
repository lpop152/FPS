## Pause menu: blur backdrop + settings (volume / window mode / resolution /
## quit). Runs while the tree is paused. Purely UI + DisplayServer/AudioServer;
## it never touches gameplay nodes directly — resume is broadcast as a signal.
##
## Layout: a floating near-black plate pinned to the left third, thin white
## bracket frame, condensed uppercase section tags and hard-edged controls.
class_name PauseMenu
extends CanvasLayer

signal resume_requested

## Resolutions offered. The first entry means "keep current" and is handled
## specially. Values are applied only in windowed/borderless modes.
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(0, 0),        # 0 = current / default (no-op)
	Vector2i(1920, 1080),
	Vector2i(1600, 900),
	Vector2i(1366, 768),
	Vector2i(1280, 720),
	Vector2i(1024, 768),
]

## Window modes in the same order as the OptionButton items.
enum WinMode { WINDOWED, FULLSCREEN, BORDERLESS }

const PANEL_SIZE: Vector2 = Vector2(452.0, 452.0)

var _is_open: bool = false
## Set by the weapon wheel while it is open, so ESC closes the wheel (not us).
var input_locked: bool = false

var _panel: Control
var _frame: UIFrame
var _volume_slider: FlatSlider
var _volume_value: Label
var _mode_option: OptionButton
var _res_option: OptionButton
var _res_label: Label
var _res_note: Label
var _resume_button: Button
var _quit_button: Button


func _ready() -> void:
	# Keep the menu responsive while the rest of the game tree is paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build_ui()
	_populate_options()
	_load_current_settings()
	_connect_controls()


func _input(event: InputEvent) -> void:
	# The weapon wheel owns input while it is open (ESC cancels the wheel).
	if input_locked:
		return
	# This node runs with PROCESS_MODE_ALWAYS, so it receives ESC both while
	# playing and while paused — toggling the menu in one place.
	if event.is_action_pressed("ui_cancel"):
		if _is_open:
			close()
		else:
			open()
		# Consume so gameplay never also reacts to the same ESC press.
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build_ui() -> void:
	_panel = Control.new()
	_panel.name = "Panel"
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = 72.0
	_panel.offset_right = 72.0 + PANEL_SIZE.x
	_panel.offset_top = -PANEL_SIZE.y * 0.5
	_panel.offset_bottom = PANEL_SIZE.y * 0.5
	_panel.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_panel)

	_frame = UIFrame.new()
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.fill_alpha = 0.92
	_frame.fill_color = Color(0.043, 0.058, 0.047)
	_frame.bracket_len = 22.0
	_frame.top_accent = 0.16
	_panel.add_child(_frame)

	var edge: ColorRect = ColorRect.new()
	edge.position = Vector2(0, 22)
	edge.size = Vector2(3, 44)
	edge.color = UITheme.GREEN
	_panel.add_child(edge)

	var tag: Label = UITheme.label("SYSTEM // PAUSED", 9, UITheme.GREEN, true, true)
	tag.position = Vector2(20, 16)
	tag.size = Vector2(240, 14)
	_panel.add_child(tag)

	var title: Label = UITheme.label("暂停", 34, UITheme.WHITE, true, false)
	title.position = Vector2(18, 32)
	title.size = Vector2(240, 44)
	_panel.add_child(title)

	var subtitle: Label = UITheme.label("PAUSE MENU  /  设置", 10, UITheme.MUTED, false, false)
	subtitle.position = Vector2(22, 78)
	subtitle.size = Vector2(260, 14)
	_panel.add_child(subtitle)

	var rule: ColorRect = ColorRect.new()
	rule.position = Vector2(20, 104)
	rule.size = Vector2(PANEL_SIZE.x - 40, 1)
	rule.color = UITheme.LINE_SOFT
	_panel.add_child(rule)
	var rule_accent: ColorRect = ColorRect.new()
	rule_accent.position = Vector2(20, 104)
	rule_accent.size = Vector2(46, 1)
	rule_accent.color = UITheme.GREEN
	_panel.add_child(rule_accent)

	# --- Volume ---------------------------------------------------------- #
	_section_tag("MASTER VOLUME  /  主音量", 122)
	_volume_value = UITheme.number("100%", 13, UITheme.GREEN)
	_volume_value.position = Vector2(PANEL_SIZE.x - 96, 118)
	_volume_value.size = Vector2(76, 18)
	_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_panel.add_child(_volume_value)

	_volume_slider = FlatSlider.new()
	_volume_slider.position = Vector2(20, 146)
	_volume_slider.size = Vector2(PANEL_SIZE.x - 40, 18)
	_volume_slider.value = 1.0
	_panel.add_child(_volume_slider)

	# --- Display --------------------------------------------------------- #
	_section_tag("DISPLAY MODE  /  显示模式", 180)
	_mode_option = OptionButton.new()
	_mode_option.position = Vector2(20, 200)
	_mode_option.size = Vector2(PANEL_SIZE.x - 40, 34)
	_style_option(_mode_option)
	_panel.add_child(_mode_option)

	_section_tag("RESOLUTION  /  分辨率", 248)
	_res_option = OptionButton.new()
	_res_option.position = Vector2(20, 268)
	_res_option.size = Vector2(PANEL_SIZE.x - 40, 34)
	_style_option(_res_option)
	_panel.add_child(_res_option)

	_res_note = UITheme.label("全屏模式下分辨率由显示器决定", 10, UITheme.WARN, false, false)
	_res_note.position = Vector2(20, 308)
	_res_note.size = Vector2(PANEL_SIZE.x - 40, 16)
	_res_note.visible = false
	_panel.add_child(_res_note)

	var rule2: ColorRect = ColorRect.new()
	rule2.position = Vector2(20, 332)
	rule2.size = Vector2(PANEL_SIZE.x - 40, 1)
	rule2.color = UITheme.LINE_SOFT
	_panel.add_child(rule2)

	# --- Actions --------------------------------------------------------- #
	_resume_button = UITheme.button("继续游戏  /  RESUME", true)
	_resume_button.position = Vector2(20, 348)
	_resume_button.size = Vector2(244, 40)
	_panel.add_child(_resume_button)

	_quit_button = UITheme.button("退出  /  QUIT")
	_quit_button.position = Vector2(276, 348)
	_quit_button.size = Vector2(156, 40)
	_panel.add_child(_quit_button)

	var hint: Label = UITheme.label("ESC 返回游戏", 9, UITheme.FAINT, false, true)
	hint.position = Vector2(20, 400)
	hint.size = Vector2(240, 14)
	_panel.add_child(hint)

	var version: Label = UITheme.label("BUILD 0.1.3  //  RANGE", 9, UITheme.FAINT, true, true)
	version.position = Vector2(PANEL_SIZE.x - 168, 400)
	version.size = Vector2(148, 14)
	version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_panel.add_child(version)


func _section_tag(text: String, y: float) -> void:
	var tag: Label = UITheme.label(text, 9, UITheme.MUTED, true, false)
	tag.position = Vector2(20, y)
	tag.size = Vector2(PANEL_SIZE.x - 120, 14)
	_panel.add_child(tag)


func _style_option(opt: OptionButton) -> void:
	opt.add_theme_font_override("font", UITheme.font())
	opt.add_theme_font_size_override("font_size", 12)
	opt.add_theme_color_override("font_color", UITheme.TEXT)
	opt.add_theme_color_override("font_hover_color", UITheme.GREEN)
	opt.add_theme_color_override("font_pressed_color", UITheme.GREEN)
	opt.add_theme_color_override("font_focus_color", UITheme.TEXT)
	opt.add_theme_stylebox_override("normal", UITheme.box(
			Color(0.043, 0.055, 0.047, 0.95), UITheme.LINE, 1, Vector4(12, 6, 12, 6)))
	opt.add_theme_stylebox_override("hover", UITheme.box(
			Color(0.075, 0.100, 0.082, 1.0), UITheme.GREEN, 1, Vector4(12, 6, 12, 6)))
	opt.add_theme_stylebox_override("pressed", UITheme.box(
			Color(0.100, 0.135, 0.110, 1.0), UITheme.GREEN, 1, Vector4(12, 6, 12, 6)))
	opt.add_theme_stylebox_override("focus", UITheme.box(
			Color(0, 0, 0, 0), UITheme.GREEN, 1, Vector4(12, 6, 12, 6)))
	opt.add_theme_stylebox_override("disabled", UITheme.box(
			Color(0.03, 0.04, 0.034, 0.9), UITheme.LINE_SOFT, 1, Vector4(12, 6, 12, 6)))
	var popup: PopupMenu = opt.get_popup()
	popup.add_theme_font_override("font", UITheme.font())
	popup.add_theme_font_size_override("font_size", 12)
	popup.add_theme_color_override("font_color", UITheme.TEXT)
	popup.add_theme_color_override("font_hover_color", UITheme.BLACK)
	popup.add_theme_stylebox_override("panel", UITheme.box(
			UITheme.PANEL_SOLID, UITheme.LINE, 1, Vector4(4, 6, 4, 6)))
	popup.add_theme_stylebox_override("hover", UITheme.box(
			UITheme.GREEN, Color(0, 0, 0, 0), 0, Vector4(8, 4, 8, 4)))


# --------------------------------------------------------------------------- #
# Data
# --------------------------------------------------------------------------- #
func _populate_options() -> void:
	_mode_option.clear()
	_mode_option.add_item("窗口化")
	_mode_option.add_item("全屏")
	_mode_option.add_item("无边框")

	_res_option.clear()
	_res_option.add_item("保持当前")
	for r: Vector2i in RESOLUTIONS.slice(1):
		_res_option.add_item("%d × %d" % [r.x, r.y])


func _load_current_settings() -> void:
	# Volume: convert master bus dB back to linear 0..1 for the slider.
	var db: float = AudioServer.get_bus_volume_db(0)
	var linear: float = 0.0 if db <= -60.0 else db_to_linear(db)
	_volume_slider.set_value(clampf(linear, 0.0, 1.0), false)
	_update_volume_label(linear)

	# Window mode: derive from current mode + borderless flag.
	var mode: int = DisplayServer.window_get_mode()
	var borderless: bool = DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)
	var idx: int = WinMode.WINDOWED
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		idx = WinMode.FULLSCREEN
	elif borderless:
		idx = WinMode.BORDERLESS
	_mode_option.selected = idx
	_refresh_resolution_availability(idx)

	# Resolution: try to match the current window size.
	var size: Vector2i = DisplayServer.window_get_size()
	var res_idx: int = 0
	for i: int in range(1, RESOLUTIONS.size()):
		if RESOLUTIONS[i] == size:
			res_idx = i
			break
	_res_option.selected = res_idx


func _connect_controls() -> void:
	_volume_slider.value_changed.connect(_on_volume_changed)
	_mode_option.item_selected.connect(_on_mode_selected)
	_res_option.item_selected.connect(_on_res_selected)
	_resume_button.pressed.connect(_on_resume_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)


# --------------------------------------------------------------------------- #
# Public open/close API — driven by Main in response to ESC.
# --------------------------------------------------------------------------- #

func open() -> void:
	if _is_open:
		return
	_is_open = true
	visible = true
	_load_current_settings()
	get_tree().paused = true
	# Own the cursor while paused: the player's left-click recapture must stay
	# disabled or clicking any menu control instantly locks the mouse away.
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	visible = false
	get_tree().paused = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	resume_requested.emit()


func is_open() -> bool:
	return _is_open


# --------------------------------------------------------------------------- #
# Control handlers
# --------------------------------------------------------------------------- #

func _update_volume_label(linear: float) -> void:
	_volume_value.text = "%d%%" % roundi(linear * 100.0)


func _on_volume_changed(value: float) -> void:
	# -80 dB approximates silence without producing -inf.
	var db: float = -80.0 if value <= 0.001 else linear_to_db(value)
	AudioServer.set_bus_volume_db(0, db)
	_update_volume_label(value)


func _on_mode_selected(index: int) -> void:
	match index:
		WinMode.WINDOWED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		WinMode.FULLSCREEN:
			# Clear borderless flag first; fullscreen ignores it anyway.
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		WinMode.BORDERLESS:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	_refresh_resolution_availability(index)


func _refresh_resolution_availability(mode_index: int) -> void:
	# Resolution is only meaningful for windowed / borderless modes.
	var enabled: bool = (mode_index != WinMode.FULLSCREEN)
	_res_option.disabled = not enabled
	_res_option.modulate = Color(1, 1, 1, 1.0 if enabled else 0.45)
	_res_note.visible = not enabled


func _on_res_selected(index: int) -> void:
	if index <= 0:
		return  # "keep current"
	if RESOLUTIONS[index] == DisplayServer.window_get_size():
		return
	# Applying a resolution forces windowed mode (fullscreen owns the display size).
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(RESOLUTIONS[index])


func _on_resume_pressed() -> void:
	close()


func _on_quit_pressed() -> void:
	get_tree().quit()
