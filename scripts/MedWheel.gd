## Hold-5 radial medical wheel.
##
## A short tap of 5 is forwarded as a weapon-slot switch (slot 5); holding the
## key freezes gameplay and shows one wedge per usable med in the carried grids.
## Moving the mouse / scrolling picks a wedge, releasing 5 confirms, ESC cancels.
## This is a pure view: it never touches HealthComponent or InventoryComponent
## beyond reading them, and reports the choice upward as a typed signal.
class_name MedWheel
extends CanvasLayer

signal med_confirmed(item: LootItem, grid: InventoryComponent)
signal slot_tapped(carried_index: int)
signal no_meds

const HOLD_TIME: float = 0.35
const MAX_SEGMENTS: int = 8
const R_INNER: float = 58.0
const R_OUTER: float = 170.0
const LABEL_RADIUS: float = 118.0
const MIN_SELECT_RADIUS: float = 44.0
const HALF_SPAN: float = 27.0

var input_locked: bool = false

var _grids: Array[InventoryComponent] = []
var _angles: Array[float] = []
var _entries: Array[Dictionary] = []
var _open: bool = false
var _holding: bool = false
var _hold: float = 0.0
var _selected: int = 0
var _dial: Node2D
var _wedges: Array[Polygon2D] = []
var _labels: Array[Label] = []
var _subs: Array[Label] = []
var _center: Label
var _hint: Label


func _ready() -> void:
	# Must keep listening while other screens pause the SceneTree.
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 31
	visible = false
	_build_ui()


func bind_grids(grids: Array) -> void:
	_grids.clear()
	for g: Variant in grids:
		if g is InventoryComponent:
			_grids.append(g as InventoryComponent)


func is_open() -> bool:
	return _open


# --------------------------------------------------------------------------- #
# Input / hold detection
# --------------------------------------------------------------------------- #
func _process(delta: float) -> void:
	# Other modal screens push EventBus modal count; when RaidLevel is paused it
	# cannot refresh `input_locked`, so this check is the reliable fallback.
	if input_locked or (not _open and EventBus.modal_ui_count > 0):
		_holding = false
		return
	if not _open:
		if not _holding:
			if Input.is_action_just_pressed("med_wheel"):
				_holding = true
				_hold = 0.0
		elif Input.is_action_just_released("med_wheel"):
			_holding = false
			slot_tapped.emit(4)  # key 5 => 5th packed gun (0-based carried index)
		else:
			_hold += delta
			if _hold >= HOLD_TIME:
				_holding = false
				open()
	elif Input.is_action_just_released("med_wheel"):
		confirm()


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed("ui_cancel"):
		cancel()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		_update_selection((event as InputEventMouseMotion).position)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed:
			var n: int = _entries.size()
			if n > 0:
				if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
					_selected = (_selected - 1 + n) % n
					_refresh()
				elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
					_selected = (_selected + 1) % n
					_refresh()
		get_viewport().set_input_as_handled()


func _update_selection(mouse_pos: Vector2) -> void:
	var d: Vector2 = mouse_pos - _dial.position
	if d.length() < MIN_SELECT_RADIUS:
		return
	var deg: float = rad_to_deg(atan2(d.y, d.x))
	for i: int in range(_entries.size()):
		if absf(_angle_diff(deg, _angles[i])) <= HALF_SPAN:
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
	_entries = _collect()
	if _entries.is_empty():
		no_meds.emit()
		return
	_open = true
	_layout(_entries.size())
	_selected = 0
	visible = true
	get_tree().paused = true
	EventBus.push_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_dial.position = get_viewport().get_visible_rect().size * 0.5
	Input.warp_mouse(_dial.position)
	_refresh()


func close(confirm_selection: bool) -> void:
	if not _open:
		return
	var picked: Dictionary = _entries[_selected] if _selected < _entries.size() else {}
	_open = false
	visible = false
	get_tree().paused = false
	EventBus.pop_modal()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if confirm_selection and not picked.is_empty():
		med_confirmed.emit(picked["item"] as LootItem, picked["grid"] as InventoryComponent)


func confirm() -> void:
	close(true)


func cancel() -> void:
	close(false)


func _collect() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for grid: InventoryComponent in _grids:
		if grid == null:
			continue
		for item: LootItem in grid.items():
			if item == null or item.kind != LootItem.Kind.MED:
				continue
			if ItemCatalog.med_remaining(item) <= 0:
				continue
			out.append({"item": item, "grid": grid})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia: LootItem = a["item"]
		var ib: LootItem = b["item"]
		var ta: float = ItemCatalog.med_use_time(ia)
		var tb: float = ItemCatalog.med_use_time(ib)
		if not is_equal_approx(ta, tb):
			return ta < tb
		return ia.rarity < ib.rarity)
	if out.size() <= MAX_SEGMENTS:
		return out
	var trimmed: Array[Dictionary] = []
	for i: int in range(MAX_SEGMENTS):
		trimmed.append(out[i])
	return trimmed


# --------------------------------------------------------------------------- #
# View construction
# --------------------------------------------------------------------------- #
func _build_ui() -> void:
	var dim: ColorRect = ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.008, 0.011, 0.009, 0.76)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	_dial = Node2D.new()
	_dial.name = "Dial"
	add_child(_dial)

	for i: int in range(MAX_SEGMENTS):
		var wedge: Polygon2D = Polygon2D.new()
		wedge.name = "Wedge%d" % i
		_dial.add_child(wedge)
		_wedges.append(wedge)

	var hub: Polygon2D = Polygon2D.new()
	hub.name = "Hub"
	hub.polygon = _circle_polygon(50.0, 36)
	hub.color = Color(0.031, 0.043, 0.035, 0.96)
	_dial.add_child(hub)

	for spec: Array in [[R_OUTER + 6.0, Color(1, 1, 1, 0.22)],
			[R_INNER - 6.0, Color(1, 1, 1, 0.14)],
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

	_center = Label.new()
	_center.name = "CenterLabel"
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_center.position = Vector2(-76, -20)
	_center.size = Vector2(152, 38)
	_center.add_theme_font_override("font", UITheme.font_bold())
	_center.add_theme_font_size_override("font_size", 17)
	_center.add_theme_color_override("font_color", UITheme.GREEN)
	_dial.add_child(_center)

	for i: int in range(MAX_SEGMENTS):
		var label: Label = Label.new()
		label.name = "Label%d" % i
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_override("font", UITheme.font_bold())
		label.add_theme_font_size_override("font_size", 12)
		label.size = Vector2(112, 30)
		_dial.add_child(label)
		_labels.append(label)

		var sub: Label = Label.new()
		sub.name = "Sub%d" % i
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub.add_theme_font_override("font", UITheme.font())
		sub.add_theme_font_size_override("font_size", 9)
		sub.size = Vector2(112, 14)
		_dial.add_child(sub)
		_subs.append(sub)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.text = "移动鼠标选择   ·   松开 5 使用   ·   ESC 取消"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.position = Vector2(-180, R_OUTER + 12)
	_hint.size = Vector2(360, 28)
	_hint.add_theme_font_override("font", UITheme.font())
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.modulate = Color(0.80, 0.845, 0.80, 0.75)
	_dial.add_child(_hint)

	_layout(MAX_SEGMENTS)


func _layout(count: int) -> void:
	count = clampi(count, 1, MAX_SEGMENTS)
	_angles.clear()
	var step: float = 360.0 / float(count)
	for i: int in range(count):
		_angles.append(-90.0 + step * float(i))
	for i: int in range(MAX_SEGMENTS):
		var used: bool = i < count
		_wedges[i].visible = used
		_labels[i].visible = used
		_subs[i].visible = used
		if not used:
			continue
		_wedges[i].polygon = _wedge_polygon(_angles[i], HALF_SPAN, R_INNER, R_OUTER)
		var a: float = deg_to_rad(_angles[i])
		var p: Vector2 = Vector2(cos(a), sin(a)) * LABEL_RADIUS
		_labels[i].position = p - Vector2(56, 22)
		_subs[i].position = p - Vector2(56, -12)


func _refresh() -> void:
	for i: int in range(_entries.size()):
		var selected: bool = i == _selected
		var item: LootItem = _entries[i]["item"]
		_wedges[i].color = Color(0.647, 1.0, 0.180, 0.20) if selected \
				else Color(0.031, 0.043, 0.035, 0.90)
		_labels[i].text = item.display_name.substr(0, 6)
		_labels[i].add_theme_color_override("font_color",
				item.color() if selected else UITheme.MUTED)
		_labels[i].scale = Vector2(1.12, 1.12) if selected else Vector2.ONE
		_subs[i].text = "余%d · %.1fs" % [
				ItemCatalog.med_remaining(item), ItemCatalog.med_use_time(item)]
		_subs[i].add_theme_color_override("font_color",
				UITheme.GREEN_DIM if selected else UITheme.MUTED)
	var picked: LootItem = _entries[_selected]["item"]
	_center.text = picked.display_name.substr(0, 8)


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
