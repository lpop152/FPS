## Full-screen backpack screen. Left: operator mannequin + two carried guns.
## Middle: the player's grid bag. Right: an opened container's grid (or a hint).
## Items drag between the two grids, R rotates the selected one, and the red
## strip discards items into the physical world. All widgets are built in code
## in the shared near-black / signal-green visual language.
class_name InventoryUI
extends CanvasLayer

## Fired when an item is dropped to the ground; owner spawns a DroppedItem.
signal discard_to_world(item: LootItem, source: InventoryComponent)
## Fired when the player selects one of the carried weapon/knife slots.
signal weapon_slot_selected(index: int)
## An ammo box dropped onto a gun slot; RaidLevel owns the reserve pool.
signal ammo_dropped_to_weapon(item: LootItem, source: InventoryComponent, slot_index: int)
signal closed

var _player_inv: InventoryComponent
var _container_inv: InventoryComponent
## Secure container grid (or null when none is equipped). Anything dragged here
## survives death, so it is deliberately small and visually distinct.
var _secure_inv: InventoryComponent
var _open: bool = false

var _root: Control
var _mannequin: MannequinPanel
var _bag_grid: GridPanel
var _container_grid: GridPanel
var _container_hint: Control
var _secure_box: Control
var _secure_grid: GridPanel
var _drop_zone: DropZone
var _detail_name: Label
var _detail_meta: Label
var _detail_value: Label
var _value_total: Label


func _ready() -> void:
	layer = 20
	_build()
	_root.visible = false


## Whether the screen is currently open (used by RaidLevel to gate gameplay).
func is_open() -> bool:
	return _open


## The container grid currently displayed on the right, or null.
func current_container() -> InventoryComponent:
	return _container_inv


func open(player_inv: InventoryComponent, container_inv: InventoryComponent,
		weapons: Array[Dictionary], secure_inv: InventoryComponent = null) -> void:
	var was_open: bool = _open
	if _player_inv != null and _player_inv.changed.is_connected(_on_bag_changed):
		_player_inv.changed.disconnect(_on_bag_changed)
	_player_inv = player_inv
	_container_inv = container_inv
	if _player_inv != null and not _player_inv.changed.is_connected(_on_bag_changed):
		_player_inv.changed.connect(_on_bag_changed)
	_bag_grid.bind(player_inv)
	_bag_grid.selected = null
	if player_inv != null:
		_bag_grid.title = "背包 / BACKPACK  %d×%d" % [player_inv.columns, player_inv.rows]
		_bag_grid.queue_redraw()
	if container_inv != null:
		_container_grid.visible = true
		_container_hint.visible = false
		_container_grid.bind(container_inv, 40.0)
		_container_grid.selected = null
	else:
		_container_grid.visible = false
		_container_hint.visible = true
	set_secure_grid(secure_inv)
	_mannequin.set_weapons(weapons)
	_refresh_detail(null)
	_refresh_total()
	_root.visible = true
	_open = true
	if not was_open:
		EventBus.push_modal()
		_modal_registered = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


## Shows / hides the secure container grid. Called on open and whenever the
## player consumes a med out of it, so the panel never shows stale contents.
func set_secure_grid(inv: InventoryComponent) -> void:
	_secure_inv = inv
	var has: bool = inv != null and inv.columns > 0 and inv.rows > 0
	if _secure_box != null:
		_secure_box.visible = has
	if has and _secure_grid != null:
		_secure_grid.bind(inv, 34.0)
		_secure_grid.queue_redraw()


func close() -> void:
	if not _open:
		return
	_open = false
	_root.visible = false
	_container_inv = null
	if _modal_registered:
		EventBus.pop_modal()
		_modal_registered = false
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	closed.emit()


## True while this screen has registered itself as a cursor-owning modal.
var _modal_registered: bool = false


## Handles R (rotate) while open. Returns true if the key was consumed.
func handle_key(event: InputEvent) -> bool:
	if not _open or not event is InputEventKey or not event.pressed:
		return false
	var key: InputEventKey = event as InputEventKey
	if key.keycode == KEY_ESCAPE:
		close()
		return true
	if key.keycode == KEY_R:
		if _bag_grid.selected != null and _bag_grid.rotate_selected():
			_refresh_detail(_bag_grid.selected)
		elif _container_grid.visible and _container_grid.selected != null \
				and _container_grid.rotate_selected():
			_refresh_detail(_container_grid.selected)
		elif _secure_box != null and _secure_box.visible \
				and _secure_grid.selected != null and _secure_grid.rotate_selected():
			_refresh_detail(_secure_grid.selected)
		return true
	return false


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build() -> void:
	_root = Control.new()
	_root.name = "InventoryRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.008, 0.012, 0.010, 0.90)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)

	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.position = Vector2(-588, -340)
	panel.size = Vector2(1176, 680)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.022, 0.032, 0.026, 0.98)
	sb.border_color = UITheme.GREEN
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(panel)

	var outer: VBoxContainer = VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	panel.add_child(outer)

	# Header strip.
	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	header.custom_minimum_size = Vector2(0, 52)
	outer.add_child(header)
	var title: Label = UITheme.label("战术背包 / TACTICAL INVENTORY", 20, UITheme.GREEN, true, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var wrap: Button = UITheme.button("[TAB] 关闭", false)
	wrap.pressed.connect(close)
	header.add_child(wrap)

	var body: HBoxContainer = HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(body)

	# ---- Left: mannequin -------------------------------------------------- #
	var left: VBoxContainer = VBoxContainer.new()
	left.custom_minimum_size = Vector2(268, 0)
	body.add_child(left)
	_mannequin = MannequinPanel.new()
	_mannequin.custom_minimum_size = Vector2(268, 470)
	_mannequin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mannequin.weapon_selected.connect(func(i: int) -> void: weapon_slot_selected.emit(i))
	_mannequin.ammo_dropped.connect(func(item: LootItem, source: InventoryComponent,
			idx: int) -> void: ammo_dropped_to_weapon.emit(item, source, idx))
	left.add_child(_mannequin)

	# ---- Middle: backpack + detail + discard ------------------------------ #
	var mid: VBoxContainer = VBoxContainer.new()
	mid.custom_minimum_size = Vector2(330, 0)
	mid.add_theme_constant_override("separation", 10)
	body.add_child(mid)
	_bag_grid = GridPanel.new()
	_bag_grid.title = "背包 / BACKPACK  6×5"
	mid.add_child(_bag_grid)
	mid.add_child(_build_detail())
	_drop_zone = DropZone.new()
	_drop_zone.custom_minimum_size = Vector2(0, 46)
	_drop_zone.discard.connect(func(item: LootItem, source: InventoryComponent) -> void:
		discard_to_world.emit(item, source)
		_refresh_total())
	mid.add_child(_drop_zone)

	# ---- Right: container + summary --------------------------------------- #
	var right: VBoxContainer = VBoxContainer.new()
	right.custom_minimum_size = Vector2(300, 0)
	right.add_theme_constant_override("separation", 10)
	body.add_child(right)
	_container_grid = GridPanel.new()
	_container_grid.title = "容器 / CONTAINER  4×4"
	_container_grid.accent = UITheme.WARN
	right.add_child(_container_grid)
	_container_grid.selection_changed.connect(_on_selection_changed)
	_bag_grid.item_double_clicked.connect(_on_item_double_clicked)
	_container_grid.item_double_clicked.connect(_on_item_double_clicked)
	_container_hint = _build_hint()
	right.add_child(_container_hint)
	_build_secure_block(right)
	right.add_child(_build_summary())

	# Footer help line.
	var footer: Label = UITheme.label(
			"拖拽物品（实时占位预览）  ·  弹药盒拖到左侧对应枪械栏上备弹（余量保留）  ·  双击容器/安全箱物品自动装入背包  ·  双击背包自动整理  ·  [R] 旋转  ·  长按 [5] 医疗轮盘  ·  [TAB] 关闭",
			10, UITheme.MUTED, false, false)
	footer.custom_minimum_size = Vector2(0, 30)
	outer.add_child(footer)


func _build_detail() -> Control:
	var box: PanelContainer = PanelContainer.new()
	box.custom_minimum_size = Vector2(0, 92)
	box.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.030, 0.042, 0.034, 0.95), UITheme.LINE_SOFT, 1,
					Vector4(12, 8, 12, 8)))
	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	box.add_child(v)
	_detail_name = UITheme.label("未选中物品", 14, UITheme.MUTED, true, false)
	v.add_child(_detail_name)
	_detail_meta = UITheme.label("左键选中 / 拖拽移动", 11, UITheme.FAINT, false, false)
	v.add_child(_detail_meta)
	_detail_value = UITheme.number("—", 20, UITheme.GREEN)
	v.add_child(_detail_value)

	_bag_grid.selection_changed.connect(_on_selection_changed)
	return box


func _build_hint() -> Control:
	var box: PanelContainer = PanelContainer.new()
	box.custom_minimum_size = Vector2(0, 120)
	box.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.024, 0.034, 0.028, 0.95), UITheme.LINE_SOFT, 1,
					Vector4(12, 10, 12, 10)))
	var v: VBoxContainer = VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	box.add_child(v)
	var tag: Label = UITheme.label("CONTAINER", 11, UITheme.WARN, true, true)
	v.add_child(tag)
	var t: Label = UITheme.label("未打开容器\n\n靠近补给箱按 [F] 搜刮，\n容器网格会在这里展开。",
			13, UITheme.MUTED, false, false)
	v.add_child(t)
	return box


## Secure container block: title strip + grid, hidden when nothing is equipped.
func _build_secure_block(parent: Control) -> void:
	_secure_box = VBoxContainer.new()
	_secure_box.visible = false
	_secure_box.add_theme_constant_override("separation", 4)
	parent.add_child(_secure_box)
	var tag: Label = UITheme.label("安全箱 / SECURE · 死亡不丢失", 10, UITheme.WARN, true, true)
	_secure_box.add_child(tag)
	_secure_grid = GridPanel.new()
	_secure_grid.title = ""
	_secure_grid.accent = UITheme.WARN
	_secure_box.add_child(_secure_grid)
	_secure_grid.selection_changed.connect(_on_selection_changed)
	_secure_grid.item_double_clicked.connect(_on_item_double_clicked)


func _build_summary() -> Control:
	var box: PanelContainer = PanelContainer.new()
	box.custom_minimum_size = Vector2(0, 78)
	box.add_theme_stylebox_override("panel",
			UITheme.box(Color(0.030, 0.042, 0.034, 0.95), UITheme.LINE_SOFT, 1,
					Vector4(12, 8, 12, 8)))
	var v: VBoxContainer = VBoxContainer.new()
	box.add_child(v)
	var tag: Label = UITheme.label("携带价值 / HAUL VALUE", 10, UITheme.MUTED, true, true)
	v.add_child(tag)
	_value_total = UITheme.number("0", 28, UITheme.GREEN)
	v.add_child(_value_total)
	return box


# --------------------------------------------------------------------------- #
# Refresh helpers
# --------------------------------------------------------------------------- #
## Double-click means "quickly sort this into the backpack". From a container
## it auto-fits into the first free footprint; from the backpack it repacks the
## whole grid dense, big items first.
func _on_item_double_clicked(item: LootItem, source: InventoryComponent) -> void:
	if item == null or source == null:
		return
	if source != _player_inv and _player_inv != null:
		var origin: Dictionary = source.placement_of(item)
		if not origin.is_empty():
			source.remove(item)
		if _player_inv.add(item):
			_refresh_total()
			return
		# No room: put it back exactly where it was.
		if not origin.is_empty():
			source.place(item, origin["pos"], bool(origin["rotated"]))
	elif source == _player_inv:
		if _player_inv.auto_arrange():
			_refresh_total()


func _on_selection_changed(item: LootItem) -> void:
	# Clear the other grid's selection so only one item is highlighted at once.
	if _bag_grid.selected != null and _bag_grid.selected != item:
		_bag_grid.selected = null
		_bag_grid.queue_redraw()
	if _container_grid.selected != null and _container_grid.selected != item:
		_container_grid.selected = null
		_container_grid.queue_redraw()
	if _secure_grid != null and _secure_grid.selected != null \
			and _secure_grid.selected != item:
		_secure_grid.selected = null
		_secure_grid.queue_redraw()
	_refresh_detail(item)


func _refresh_detail(item: LootItem) -> void:
	if item == null:
		_detail_name.text = "未选中物品"
		_detail_name.add_theme_color_override("font_color", UITheme.MUTED)
		_detail_meta.text = "左键选中 / 拖拽移动 / 双击快速装入或整理 / R 旋转"
		_detail_value.text = "—"
		return
	_detail_name.text = item.display_name
	_detail_name.add_theme_color_override("font_color", item.color())
	_detail_meta.text = "%s   %d×%d 格" % [item.rarity_name(), item.size.x, item.size.y]
	if item.kind == LootItem.Kind.AMMO:
		_detail_meta.text += "   ·   余 %d 发（拖到对应枪械栏装填）" % maxi(
				0, int(item.data.get("rounds", 0)))
	_detail_value.text = "%d" % item.value


func _on_bag_changed(_used: int, _capacity: int, _value: int) -> void:
	_refresh_total()


func _refresh_total() -> void:
	if _value_total == null:
		return
	var total: int = _player_inv.total_value() if _player_inv != null else 0
	if _secure_inv != null and _secure_box != null and _secure_box.visible:
		total += _secure_inv.total_value()
	_value_total.text = "%d" % total
