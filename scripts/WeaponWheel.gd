## Hold-TAB radial weapon wheel.
## Hold TAB to freeze gameplay and show one segment per weapon; move the mouse
## toward a segment (or scroll) to highlight it; release TAB to confirm, or press
## ESC to cancel. Runs with PROCESS_MODE_ALWAYS so it works while paused.
class_name WeaponWheel
extends CanvasLayer

## Segment centres in SCREEN degrees: 0 = right, 90 = down. Built at startup
## from Weapon.WEAPON_NAMES so adding guns never requires editing this file.
var SEG_ANGLES: Array[float] = []
var _segment_count: int = 0
## Node pool size (one per arsenal entry); only _segment_count of them are shown.
var _max_segments: int = 0
const R_INNER: float = 56.0
const R_OUTER: float = 168.0
const LABEL_RADIUS: float = 118.0
const MIN_SELECT_RADIUS: float = 44.0
const HALF_SPAN: float = 27.0
## Calibre micro-labels, indexed like Weapon.WEAPON_CODES.
const SEG_CALIBRES: Array[String] = [
	"5.56 NATO", "9×19", "7.62×39", "12 GAUGE", ".50 AE", ".308 WIN",
]

var _weapon: Weapon
var _menu: PauseMenu
var _open: bool = false
## Set by Main while the gunsmith UI owns input, so TAB can't open the wheel.
var input_locked: bool = false
var _selected: int = 0
var _dial: Node2D
var _wedges: Array[Polygon2D] = []
var _seg_labels: Array[Label] = []
var _seg_subs: Array[Label] = []
var _center_label: Label
var _hub_ammo: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 30
	visible = false
	_build_ui()


## Wire to gameplay systems after Main has created them.
func bind(weapon: Weapon, menu: PauseMenu) -> void:
	_weapon = weapon
	_menu = menu


func is_open() -> bool:
	return _open


# --------------------------------------------------------------------------- #
# UI construction
# --------------------------------------------------------------------------- #
func _build_ui() -> void:
	# Nodes are allocated for the whole arsenal once; _layout_segments() then
	# reveals only the packed guns, so the wheel never offers dead wedges.
	_max_segments = Weapon.WEAPON_NAMES.size()
	_segment_count = _max_segments

	var dim: ColorRect = ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.008, 0.011, 0.009, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	_dial = Node2D.new()
	_dial.name = "Dial"
	add_child(_dial)

	# One donut wedge per weapon (geometry is (re)built by _layout_segments).
	for i: int in range(_max_segments):
		var wedge: Polygon2D = Polygon2D.new()
		wedge.name = "Wedge%d" % i
		_dial.add_child(wedge)
		_wedges.append(wedge)

	# Centre hub.
	var hub: Polygon2D = Polygon2D.new()
	hub.name = "Hub"
	hub.polygon = _circle_polygon(50.0, 36)
	hub.color = Color(0.031, 0.043, 0.035, 0.96)
	_dial.add_child(hub)

	# Thin outer + hub rings: the wheel reads as a targeting dial, not a menu.
	for spec: Array in [[R_OUTER + 6.0, Color(1, 1, 1, 0.22)], [R_INNER - 6.0, Color(1, 1, 1, 0.14)],
			[52.0, Color(0.647, 1.0, 0.180, 0.55)]]:
		var ring: Line2D = Line2D.new()
		ring.width = 1.0
		ring.default_color = spec[1]
		ring.closed = true
		var radius: float = spec[0]
		for i: int in range(64):
			var a: float = TAU * float(i) / 64.0
			ring.add_point(Vector2(cos(a), sin(a)) * radius)
		_dial.add_child(ring)

	# Four cardinal ticks outside the dial.
	for i: int in range(4):
		var a: float = TAU * float(i) / 4.0
		var tick: Line2D = Line2D.new()
		tick.width = 1.0
		tick.default_color = Color(0.647, 1.0, 0.180, 0.65)
		tick.add_point(Vector2(cos(a), sin(a)) * (R_OUTER + 10.0))
		tick.add_point(Vector2(cos(a), sin(a)) * (R_OUTER + 18.0))
		_dial.add_child(tick)

	# Selected-weapon name in the hub.
	_center_label = Label.new()
	_center_label.name = "CenterLabel"
	_center_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_center_label.position = Vector2(-76, -26)
	_center_label.size = Vector2(152, 34)
	_center_label.add_theme_font_override("font", UITheme.font_mono())
	_center_label.add_theme_font_size_override("font_size", 18)
	_center_label.add_theme_color_override("font_color", UITheme.GREEN)
	_dial.add_child(_center_label)

	# Hub readout: live magazine count under the code, so the wheel stays a data
	# plate rather than a decorative dial.
	_hub_ammo = Label.new()
	_hub_ammo.name = "HubAmmo"
	_hub_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hub_ammo.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hub_ammo.position = Vector2(-76, 6)
	_hub_ammo.size = Vector2(152, 18)
	_hub_ammo.add_theme_font_override("font", UITheme.font_mono())
	_hub_ammo.add_theme_font_size_override("font_size", 11)
	_hub_ammo.add_theme_color_override("font_color", UITheme.MUTED)
	_dial.add_child(_hub_ammo)

	# Per-segment name labels. Text/position are refreshed per open, because the
	# visible wedges map to whatever guns the player packed.
	for i: int in range(_max_segments):
		var label: Label = Label.new()
		label.name = "Label%d" % i
		label.text = Weapon.WEAPON_CODES[i]
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_override("font", UITheme.font_bold())
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", UITheme.TEXT)
		label.size = Vector2(96, 30)
		_dial.add_child(label)
		_seg_labels.append(label)

		var sub: Label = Label.new()
		sub.name = "Sub%d" % i
		sub.text = SEG_CALIBRES[i]
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub.add_theme_font_override("font", UITheme.font())
		sub.add_theme_font_size_override("font_size", 9)
		sub.add_theme_color_override("font_color", UITheme.MUTED)
		sub.size = Vector2(96, 14)
		_dial.add_child(sub)
		_seg_subs.append(sub)

	# Help line below the dial.
	var hint: Label = Label.new()
	hint.name = "Hint"
	hint.text = "移动鼠标选择   ·   松开 TAB 确认   ·   ESC 取消"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.position = Vector2(-160, R_OUTER + 12)
	hint.size = Vector2(320, 28)
	hint.add_theme_font_override("font", UITheme.font())
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = Color(0.80, 0.845, 0.80, 0.75)
	_dial.add_child(hint)

	_layout_segments(_max_segments)


## Distributes [param count] wedges evenly around the dial and repositions their
## labels. Called on every open with the number of packed guns, so the wheel is
## always a 1:1 picture of the loadout instead of the whole arsenal.
func _layout_segments(count: int) -> void:
	count = clampi(count, 1, _max_segments)
	_segment_count = count
	SEG_ANGLES.clear()
	var step: float = 360.0 / float(count)
	for i: int in range(count):
		SEG_ANGLES.append(-90.0 + step * float(i))
	for i: int in range(_max_segments):
		var used: bool = i < count
		_wedges[i].visible = used
		_seg_labels[i].visible = used
		_seg_subs[i].visible = used
		if not used:
			continue
		_wedges[i].polygon = _wedge_polygon(SEG_ANGLES[i], HALF_SPAN, R_INNER, R_OUTER)
		var a: float = deg_to_rad(SEG_ANGLES[i])
		var p: Vector2 = Vector2(cos(a), sin(a)) * LABEL_RADIUS
		_seg_labels[i].position = p - Vector2(48, 22)
		_seg_subs[i].position = p - Vector2(48, -12)


static func _wedge_polygon(center_deg: float, half_deg: float,
		r_inner: float, r_outer: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	var a0: float = deg_to_rad(center_deg - half_deg)
	var a1: float = deg_to_rad(center_deg + half_deg)
	var steps: int = 20
	for i: int in range(steps + 1):
		var a: float = a0 + (a1 - a0) * float(i) / float(steps)
		pts.append(Vector2(cos(a), sin(a)) * r_outer)
	for i: int in range(steps, -1, -1):
		var a: float = a0 + (a1 - a0) * float(i) / float(steps)
		pts.append(Vector2(cos(a), sin(a)) * r_inner)
	return pts


static func _circle_polygon(radius: float, steps: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(steps):
		var a: float = TAU * float(i) / float(steps)
		pts.append(Vector2(cos(a), sin(a)) * radius)
	return pts


# --------------------------------------------------------------------------- #
# Input
# --------------------------------------------------------------------------- #
func _input(event: InputEvent) -> void:
	if _weapon == null or input_locked:
		return

	if event.is_action_pressed("weapon_wheel"):
		if not _open and (_menu == null or not _menu.is_open()):
			open()
		get_viewport().set_input_as_handled()
		return

	if not _open:
		return

	if event.is_action_released("weapon_wheel"):
		close(true)
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("ui_cancel"):
		close(false)  # ESC cancels, no switch.
		get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseMotion:
		_update_selection((event as InputEventMouseMotion).position)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				_selected = (_selected - 1 + _segment_count) % _segment_count
				_refresh()
			elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_selected = (_selected + 1) % _segment_count
				_refresh()
		get_viewport().set_input_as_handled()


func _update_selection(mouse_pos: Vector2) -> void:
	var d: Vector2 = mouse_pos - _dial.position
	if d.length() < MIN_SELECT_RADIUS:
		return  # Keep current while the cursor sits in the hub.
	var deg: float = rad_to_deg(atan2(d.y, d.x))
	for i: int in range(_segment_count):
		if absf(_angle_diff(deg, SEG_ANGLES[i])) <= HALF_SPAN:
			if i != _selected:
				_selected = i
				_refresh()
			return


static func _angle_diff(a: float, b: float) -> float:
	var d: float = fmod(a - b + 180.0, 360.0)
	if d < 0.0:
		d += 360.0
	return d - 180.0


# --------------------------------------------------------------------------- #
# Open / close
# --------------------------------------------------------------------------- #
func open() -> void:
	if _open:
		return
	# Knife-only means there is nothing to switch to; don't freeze the game for
	# a wheel with no wedges.
	if _weapon == null or _weapon.carried_count() <= 0:
		return
	_open = true
	# One wedge per packed gun; the ring is ordered like the 1..N keys.
	_layout_segments(_weapon.carried_count())
	_selected = maxi(0, _weapon.current_carried_index())
	visible = true
	if _menu != null:
		_menu.input_locked = true
	_dial.position = get_viewport().get_visible_rect().size * 0.5
	get_tree().paused = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	Input.warp_mouse(_dial.position)
	_refresh()


func close(confirm: bool) -> void:
	if not _open:
		return
	_open = false
	visible = false
	get_tree().paused = false
	if _menu != null:
		_menu.input_locked = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if confirm and _weapon != null:
		_weapon.switch_to_carried(_selected)


func _refresh() -> void:
	for i: int in range(_segment_count):
		var selected: bool = i == _selected
		# Selected wedge gets the only saturated fill in the wheel.
		_wedges[i].color = Color(0.647, 1.0, 0.180, 0.20) if selected \
				else Color(0.031, 0.043, 0.035, 0.90)
		_seg_labels[i].add_theme_color_override("font_color",
				UITheme.GREEN if selected else UITheme.MUTED)
		_seg_labels[i].scale = Vector2(1.14, 1.14) if selected else Vector2.ONE
		if i < _seg_subs.size():
			_seg_subs[i].add_theme_color_override("font_color",
					UITheme.GREEN_DIM if selected else UITheme.MUTED)
		# "1 AR15" so the wedge index matches the number key that picks it.
		var gun: int = _carried_slot(i)
		_seg_labels[i].text = "%d  %s" % [i + 1, Weapon.WEAPON_CODES[gun]]
		_seg_subs[i].text = SEG_CALIBRES[gun]
	_center_label.text = Weapon.WEAPON_CODES[_carried_slot(_selected)]
	if _hub_ammo != null:
		var mag: int = 0
		var reserve: int = 0
		if _weapon != null:
			mag = int(_weapon.get("ammo"))
			reserve = int(_weapon.get("reserve"))
		_hub_ammo.text = "%d / %d" % [mag, reserve]


## Absolute model slot behind the N-th visible wedge, with a safe fallback so a
## stale index can never read out of bounds.
func _carried_slot(index: int) -> int:
	if _weapon == null:
		return clampi(index, 0, Weapon.WEAPON_NAMES.size() - 1)
	var slot: int = _weapon.carried_slot_at(index)
	return slot if slot >= 0 else _weapon.current_slot
