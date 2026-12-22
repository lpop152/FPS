## Roguelite draft screen. Shown after a room is cleared: three perks, pick one.
## Fully modal — the player cannot move, shoot, open the bag or pause until a
## choice is made. The cursor is registered through EventBus like every other
## modal so the player never steals it back on left-click.
class_name ModifierPickupUI
extends CanvasLayer

signal chosen(mod: RaidModifier)

var _open: bool = false
var _choices: Array[RaidModifier] = []
var _cards: Array[Button] = []
var _subtitle: Label
var _cards_row: HBoxContainer


func _ready() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Hidden at start — a full-screen CanvasLayer would otherwise swallow clicks
	# meant for the pause menu, the exact bug MissionUI used to have.
	visible = false
	_build()


func is_open() -> bool:
	return _open


func open(choices: Array[RaidModifier]) -> void:
	if choices.is_empty():
		return
	if _open:
		close()
	_choices = choices
	_refresh_cards()
	_open = true
	visible = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	EventBus.pop_modal()
	_choices.clear()


func _on_card_pressed(index: int) -> void:
	if index < 0 or index >= _choices.size():
		return
	var mod: RaidModifier = _choices[index]
	close()
	chosen.emit(mod)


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
	panel.custom_minimum_size = Vector2(920, 420)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.020, 0.030, 0.024, 0.99)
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
	body.add_theme_constant_override("separation", 10)
	panel.add_child(body)

	body.add_child(UITheme.label("POST-ENGAGEMENT / TACTICAL DRAFT", 10,
			UITheme.MUTED, true, true))
	body.add_child(UITheme.label("选择一项战术强化", 26, UITheme.GREEN, true, true))
	_subtitle = UITheme.label("区域已清除 · 强化仅在本局生效", 12, UITheme.MUTED, false, true)
	body.add_child(_subtitle)

	var rule: ColorRect = ColorRect.new()
	rule.color = UITheme.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	body.add_child(rule)

	_cards_row = HBoxContainer.new()
	_cards_row.add_theme_constant_override("separation", 14)
	_cards_row.custom_minimum_size = Vector2(0, 250)
	body.add_child(_cards_row)
	for i: int in range(3):
		var card: Button = Button.new()
		card.focus_mode = Control.FOCUS_NONE
		card.custom_minimum_size = Vector2(280, 250)
		card.alignment = HORIZONTAL_ALIGNMENT_LEFT
		card.add_theme_font_override("font", UITheme.font_bold())
		card.add_theme_font_size_override("font_size", 14)
		card.add_theme_color_override("font_color", UITheme.WHITE)
		card.add_theme_color_override("font_hover_color", UITheme.BLACK)
		var idx: int = i
		card.pressed.connect(func() -> void: _on_card_pressed(idx))
		_cards_row.add_child(card)
		_cards.append(card)

	body.add_child(UITheme.label("点击一项继续 · 撤离或阵亡后本局强化清空",
			11, UITheme.FAINT, false, true))


func _refresh_cards() -> void:
	for i: int in range(_cards.size()):
		var card: Button = _cards[i]
		if i >= _choices.size():
			card.visible = false
			continue
		card.visible = true
		var mod: RaidModifier = _choices[i]
		var col: Color = mod.color()
		card.text = "[%s]\n\n%s\n\n%s\n\n%s" % [
				mod.rarity_name(), mod.kind_tag(), mod.display_name, mod.description]
		card.add_theme_stylebox_override("normal", UITheme.box(
				Color(col.r * 0.10, col.g * 0.10, col.b * 0.10, 0.96),
				Color(col.r, col.g, col.b, 0.65), 1, Vector4(18, 16, 18, 16)))
		card.add_theme_stylebox_override("hover", UITheme.box(
				col, col, 2, Vector4(18, 16, 18, 16)))
		card.add_theme_stylebox_override("pressed", UITheme.box(
				Color(col.r * 0.8, col.g * 0.8, col.b * 0.8, 1.0), col, 2,
				Vector4(18, 16, 18, 16)))
		card.add_theme_stylebox_override("focus", UITheme.box(
				Color(0, 0, 0, 0), col, 1, Vector4(18, 16, 18, 16)))
	if _subtitle != null:
		_subtitle.text = "区域已清除 · 已获得强化 %d 项 · 请选择一项" \
				% RunState.modifier_stack.picks.size()
