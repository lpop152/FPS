## Pre-deployment map picker. Opened by the deployment gate in the range: the
## operator chooses the raid area, then confirms. The choice is written to the
## meta layer and travels with the raid payload, so the raid scene never has to
## guess which layout to build.
class_name MapSelectUI
extends CanvasLayer

signal deploy_requested
signal closed

const DESCRIPTIONS: Array[String] = [
	"程序生成的仓库群 · 每次布局不同\n9 个房间、随机掩体与巡逻路线",
	"PixelDrift Metro 像素地铁站\n完整站厅与站台 · 固定战术路线",
]

var _open: bool = false
var _buttons: Array[Button] = []

func _ready() -> void:
	layer = 24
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
	_refresh()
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
	if not _open:
		return
	if event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo:
		var key: InputEventKey = event as InputEventKey
		if key.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
		elif key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
			_confirm()
			get_viewport().set_input_as_handled()
		elif key.keycode == KEY_1:
			_select(0)
		elif key.keycode == KEY_2:
			_select(1)


func _select(id: int) -> void:
	MetaSave.set_selected_map(id)
	_refresh()


func _confirm() -> void:
	deploy_requested.emit()


func _refresh() -> void:
	for i: int in range(_buttons.size()):
		var btn: Button = _buttons[i]
		if btn != null:
			btn.button_pressed = i == MetaSave.selected_map()


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build() -> void:
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.006, 0.010, 0.012, 0.94)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.position = Vector2(-420, -240)
	panel.size = Vector2(840, 480)
	panel.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.014, 0.024, 0.022, 0.99), UITheme.GREEN, 1,
					Vector4(16, 14, 16, 14)))
	add_child(panel)

	var outer: VBoxContainer = VBoxContainer.new()
	outer.add_theme_constant_override("separation", 14)
	panel.add_child(outer)

	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	head.custom_minimum_size = Vector2(0, 42)
	head.add_child(UITheme.label("选择作战地图 / SELECT RAID MAP", 21,
			UITheme.GREEN, true, true))
	var spacer: Control = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	head.add_child(UITheme.label("[ESC] 取消", 11, UITheme.MUTED, true, false))
	outer.add_child(head)

	var rule: ColorRect = ColorRect.new()
	rule.color = UITheme.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	outer.add_child(rule)

	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for i: int in range(RunState.MAP_NAMES.size()):
		var idx: int = i
		var card: Button = UITheme.button(RunState.MAP_NAMES[i], false)
		card.toggle_mode = true
		card.custom_minimum_size = Vector2(340, 240)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.pressed.connect(func() -> void: _select(idx))
		row.add_child(card)
		_buttons.append(card)
	outer.add_child(row)

	var desc: Label = UITheme.label(DESCRIPTIONS[0], 12, UITheme.MUTED, false, false)
	desc.custom_minimum_size = Vector2(0, 52)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(desc)
	# Keep the description in sync with the pressed card.
	for btn: Button in _buttons:
		btn.pressed.connect(func() -> void: desc.text = DESCRIPTIONS[MetaSave.selected_map()])

	var foot: HBoxContainer = HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	foot.custom_minimum_size = Vector2(0, 40)
	var note: Label = UITheme.label("选择后确认出击 · 地图选择会保存到存档", 11,
			UITheme.FAINT, false, false)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(note)
	var cancel: Button = UITheme.button("取消", false)
	cancel.custom_minimum_size = Vector2(110, 34)
	cancel.pressed.connect(close)
	foot.add_child(cancel)
	var deploy: Button = UITheme.button("出击 [ENTER]", true)
	deploy.custom_minimum_size = Vector2(160, 34)
	deploy.pressed.connect(_confirm)
	foot.add_child(deploy)
	outer.add_child(foot)
