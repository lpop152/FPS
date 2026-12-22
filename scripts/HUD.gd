## Screen HUD: crosshair, hit marker, ammo and mode readouts.
## Purely reactive — it binds to a Weapon's signals and never calls gameplay logic.
##
## Visual language (see UITheme): near-black translucent plates, thin white
## corner brackets, one fluorescent-green signal colour, condensed uppercase
## tags and blocky tabular numerals. Everything is built in code so the layout
## stays pixel-exact and resolution independent.
class_name HUD
extends CanvasLayer

## Refresh cadence for the FPS readout — avoids a jittery number every frame.
const FPS_REFRESH_INTERVAL: float = 0.25
const MARGIN: float = 24.0
const PANEL_SIZE: Vector2 = Vector2(372.0, 152.0)

## Calibre + action tag per weapon slot; shown at the top-right of the panel.
const SLOT_TAGS: Array[String] = ["5.56 NATO", "9×19", "7.62×39", "12 GAUGE",
		".50 AE", ".308 WIN"]
## Bottom-left control legend; the knife swaps the fire/aim verbs.
const HINT_ARMED: String = "WASD 移动   ·   LMB 射击   ·   RMB 开镜   ·   R 换弹   ·   TAB 换枪   ·   G 收枪掏刀"
const HINT_UNARMED: String = "WASD 移动   ·   LMB 挥刀   ·   1-6 切回枪械   ·   G 收枪状态"
## Amber reads as "special hit" without colliding with the green UI language.
const HEADSHOT_COLOR: Color = Color(1.0, 0.80, 0.30, 1.0)

var _weapon: Weapon
var _player: Player
var _fps_timer: float = 0.0
var _current_slot: int = Weapon.SLOT_AR
var _shot_tween: Tween
var _hit_tween: Tween
## Extra crosshair opening on the frame a shot breaks, on top of the weapon's
## live dispersion. Decays every frame so rapid fire stays readable.
var _crosshair_kick: float = 0.0

var _crosshair: Control
var _crosshair_lines: Array[ColorRect] = []
var _hit_marker: Control
## "爆头 HEADSHOT" callout above the crosshair; doubles as proof the head
## multiplier actually connected.
var _headshot_label: Label
var _headshot_tween: Tween
var _panel: Control
var _panel_frame: UIFrame
var _code_label: Label
var _tag_label: Label
## "1/2" — which of the packed guns is in hand, matching the number keys.
var _carried_label: Label
var _name_label: Label
var _ammo_label: Label
var _reserve_label: Label
var _seg: SegBar
var _silhouettes: Array[Polygon2D] = []
## Flat knife glyph shown instead of a gun silhouette while unarmed.
var _knife_silhouette: Node2D
var _status_label: Label
var _interact_label: Label
var _flash_label: Label
var _fps_value: Label
var _hint_label: Label

## Bottom-left vitals plate. Bound to the player's HealthComponent (which only
## exists in raids); hidden in the range where there is no damage source.
var _health: HealthComponent
var _health_panel: Control
var _hp_label: Label
var _hp_max_label: Label
var _hp_seg: SegBar
## Armour readout: percentage reduction and remaining durability, pooled across
## plate + helmet because both soak the same hit.
var _armor_tag: Label
var _armor_label: Label

## Raid-only widgets: extraction countdown + backpack readout. Both stay hidden
## in the range (no raid loop there) and are revealed by their bind/toggle calls.
var _inventory: InventoryComponent
var _bag_panel: Control
var _bag_slots_label: Label
var _bag_value_label: Label
var _bag_seg: SegBar
var _extract_panel: Control
var _extract_remain_label: Label
var _extract_seg: SegBar
## Raid clock plate (T1): top-centre readout beside the extraction bar. Hidden
## until a raid drives it — the range never calls set_raid_clock().
var _clock_panel: Control
var _clock_label: Label
## Kill confirmation marker (T3): a heavier red sibling of the hit marker so a
## kill reads differently from a plain hit (different size, colour and timing).
var _kill_marker: Control
var _kill_tween: Tween


func bind_weapon(weapon: Weapon) -> void:
	_weapon = weapon
	weapon.ammo_changed.connect(_on_ammo_changed)
	weapon.fire_mode_changed.connect(_on_fire_mode_changed)
	weapon.hit_confirmed.connect(_on_hit_confirmed)
	weapon.headshot_landed.connect(_on_headshot_landed)
	weapon.shot_fired.connect(_on_shot_fired)
	weapon.reload_started.connect(func() -> void: _set_status("RELOADING", UITheme.GREEN))
	weapon.reload_finished.connect(func() -> void: _set_status("", UITheme.GREEN))
	weapon.inspect_started.connect(func() -> void: _set_status("INSPECTING", UITheme.MUTED))
	weapon.inspect_finished.connect(func() -> void: _set_status("", UITheme.MUTED))
	weapon.aim_state_changed.connect(_on_aim_state_changed)
	weapon.weapon_changed.connect(_on_weapon_changed)
	weapon.unarmed_changed.connect(_on_unarmed_changed)
	# The kit may already be knife-only when the scene binds the HUD.
	if weapon.is_unarmed():
		_on_unarmed_changed(true)


## Player reference is kept for future HUD needs; vitals bind through the
## HealthComponent itself (see bind_health) because it is composed at runtime.
func bind_player(_player: Player) -> void:
	pass


## Bind a HealthComponent so the vitals plate tracks real damage. The component
## is composed at runtime by RaidLevel, so this is called after Player exists.
func bind_health(health: HealthComponent) -> void:
	_health = health
	if _health_panel == null:
		return
	_health.health_changed.connect(_on_health_changed)
	_health.died.connect(func(_o: Node3D) -> void: _on_health_changed(0, maxi(1, _health.max_health)))
	_on_health_changed(_health.current, maxi(1, _health.max_health))
	_health_panel.visible = true


## Bind the raid backpack; the panel reveals itself and tracks slot/value.
func bind_inventory(inventory: InventoryComponent) -> void:
	_inventory = inventory
	if _bag_panel == null:
		return
	_inventory.changed.connect(_on_inventory_changed)
	_on_inventory_changed(_inventory.used_cells(), _inventory.capacity(), _inventory.total_value())
	_bag_panel.visible = true


## Drives the extraction countdown bar at the top of the screen. `active` shows
## the plate; `remain` is the raw seconds; `progress` is 0..1 fill.
func set_extraction(active: bool, remain: float, progress: float) -> void:
	if _extract_panel == null:
		return
	_extract_panel.visible = active
	if not active:
		return
	_extract_remain_label.text = "撤离 %.1fs" % maxf(0.0, remain)
	_extract_seg.set_ratio(clampf(progress, 0.0, 1.0))


## Drives the raid clock plate (T1). `remain` is raw seconds; the plate turns
## amber under 60 s and red under 20 s so the last minute reads without math.
func set_raid_clock(remain: float, _total: float) -> void:
	if _clock_panel == null or _clock_label == null:
		return
	var secs: int = maxi(0, int(remain))
	_clock_label.text = "%d:%02d" % [floori(float(secs) / 60.0), secs % 60]
	if secs < 20:
		_clock_label.add_theme_color_override("font_color", UITheme.BAD)
	elif secs < 60:
		_clock_label.add_theme_color_override("font_color", UITheme.WARN)
	else:
		_clock_label.add_theme_color_override("font_color", UITheme.WHITE)
	_clock_panel.visible = true


func _ready() -> void:
	_build_hud()
	_on_weapon_changed(Weapon.SLOT_AR, Weapon.WEAPON_NAMES[Weapon.SLOT_AR], 30, 180, true)


# --------------------------------------------------------------------------- #
# Construction
# --------------------------------------------------------------------------- #
func _build_hud() -> void:
	_build_crosshair()
	_build_hit_marker()
	_build_kill_marker()
	_build_headshot_marker()
	_build_weapon_panel()
	_build_readouts()
	_build_vitals_plate()
	_build_bag_plate()
	_build_extraction_bar()
	_build_raid_clock()

## Bottom-left vitals plate: HP readout + segmented integrity bar. Sits directly
## above the control legend and shares its near-black plate / bracket language.
## Visible from the start at full health (range has no HealthComponent), then
## rebound to the real component when a raid composes one onto the player.
func _build_vitals_plate() -> void:
	_health_panel = Control.new()
	_health_panel.name = "Vitals"
	_health_panel.anchor_left = 0.0
	_health_panel.anchor_right = 0.0
	_health_panel.anchor_top = 1.0
	_health_panel.anchor_bottom = 1.0
	_health_panel.offset_left = MARGIN - 4.0
	_health_panel.offset_right = MARGIN - 4.0 + 300.0
	_health_panel.offset_top = -132.0
	_health_panel.offset_bottom = -66.0
	_health_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_health_panel)

	var frame: UIFrame = UIFrame.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.fill_alpha = 0.84
	frame.fill_color = Color(0.020, 0.026, 0.022)
	frame.bracket_len = 12.0
	frame.top_accent = 0.28
	_health_panel.add_child(frame)

	var strip: ColorRect = ColorRect.new()
	strip.position = Vector2(0, 12)
	strip.size = Vector2(2, 42)
	strip.color = UITheme.GREEN
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_health_panel.add_child(strip)

	var hp_tag: Label = UITheme.label("INTEGRITY", 10, UITheme.MUTED, true, true)
	hp_tag.position = Vector2(14, 5)
	hp_tag.size = Vector2(120, 14)
	_health_panel.add_child(hp_tag)

	_hp_label = UITheme.number("100", 34, UITheme.WHITE)
	_hp_label.position = Vector2(12, 18)
	_hp_label.size = Vector2(100, 40)
	_health_panel.add_child(_hp_label)

	_hp_max_label = UITheme.number("/ 100", 15, UITheme.MUTED)
	_hp_max_label.position = Vector2(96, 36)
	_hp_max_label.size = Vector2(80, 22)
	_health_panel.add_child(_hp_max_label)

	# Full-width integrity gauge under the readout — mirrors the weapon panel's
	# segmented magazine strip so both plates read with the same grammar.
	_hp_seg = SegBar.new()
	_hp_seg.blocks = 18
	_hp_seg.gap = 2.0
	_hp_seg.position = Vector2(16, 56)
	_hp_seg.size = Vector2(272, 5)
	_health_panel.add_child(_hp_seg)

	# Armour chip to the right of the HP readout. Pooled plate + helmet because
	# the raid applies them as one mitigation value.
	_armor_tag = UITheme.label("ARMOR", 9, UITheme.MUTED, true, true)
	_armor_tag.position = Vector2(190, 4)
	_armor_tag.size = Vector2(104, 14)
	_health_panel.add_child(_armor_tag)
	_armor_label = UITheme.number("—", 14, UITheme.FAINT)
	_armor_label.position = Vector2(188, 18)
	_armor_label.size = Vector2(108, 22)
	_health_panel.add_child(_armor_label)

	# The range has no damage system; only raids compose a HealthComponent onto
	# the player. Stay hidden until bind_health() supplies a real component.
	_health_panel.visible = false
	_on_health_changed(100, 100)


## Raid backpack plate, stacked directly above the vitals panel: how many
## slots are used and the running salvage value. Hidden until bind_inventory.
func _build_bag_plate() -> void:
	_bag_panel = Control.new()
	_bag_panel.name = "Backpack"
	_bag_panel.anchor_left = 0.0
	_bag_panel.anchor_right = 0.0
	_bag_panel.anchor_top = 1.0
	_bag_panel.anchor_bottom = 1.0
	_bag_panel.offset_left = MARGIN - 4.0
	_bag_panel.offset_right = MARGIN - 4.0 + 300.0
	_bag_panel.offset_top = -206.0
	_bag_panel.offset_bottom = -140.0
	_bag_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bag_panel)

	var frame: UIFrame = UIFrame.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.fill_alpha = 0.84
	frame.fill_color = Color(0.020, 0.026, 0.022)
	frame.bracket_len = 12.0
	frame.top_accent = 0.28
	_bag_panel.add_child(frame)

	var strip: ColorRect = ColorRect.new()
	strip.position = Vector2(0, 10)
	strip.size = Vector2(2, 46)
	strip.color = UITheme.GREEN
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bag_panel.add_child(strip)

	var tag: Label = UITheme.label("SALVAGE / 背包", 10, UITheme.MUTED, true, true)
	tag.position = Vector2(14, 4)
	tag.size = Vector2(180, 14)
	_bag_panel.add_child(tag)

	_bag_slots_label = UITheme.number("0/12", 15, UITheme.WHITE)
	_bag_slots_label.position = Vector2(12, 18)
	_bag_slots_label.size = Vector2(110, 22)
	_bag_panel.add_child(_bag_slots_label)

	_bag_value_label = UITheme.number("0", 22, UITheme.GREEN)
	_bag_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_bag_value_label.position = Vector2(170, 16)
	_bag_value_label.size = Vector2(120, 28)
	_bag_panel.add_child(_bag_value_label)

	_bag_seg = SegBar.new()
	_bag_seg.blocks = 12
	_bag_seg.gap = 2.0
	_bag_seg.position = Vector2(16, 46)
	_bag_seg.size = Vector2(272, 5)
	_bag_panel.add_child(_bag_seg)

	_bag_panel.visible = false


## Extraction countdown: a centred top plate with a draining segmented bar.
## Sits below the top edge, clear of the PERF block. Hidden outside raids.
func _build_extraction_bar() -> void:
	_extract_panel = Control.new()
	_extract_panel.name = "ExtractionBar"
	_centre_control(_extract_panel, Vector2(360, 58))
	_extract_panel.offset_top = 18.0
	_extract_panel.offset_bottom = 76.0
	_extract_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_extract_panel)

	var frame: UIFrame = UIFrame.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.fill_alpha = 0.88
	frame.fill_color = Color(0.020, 0.030, 0.022)
	frame.bracket_len = 12.0
	frame.top_accent = 0.28
	_extract_panel.add_child(frame)

	var tag: Label = UITheme.label("EXTRACTION", 10, UITheme.GREEN, true, true)
	tag.position = Vector2(14, 6)
	tag.size = Vector2(140, 14)
	_extract_panel.add_child(tag)

	_extract_remain_label = UITheme.number("撤离 3.0s", 18, UITheme.WHITE)
	_extract_remain_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_extract_remain_label.position = Vector2(180, 4)
	_extract_remain_label.size = Vector2(160, 24)
	_extract_panel.add_child(_extract_remain_label)

	_extract_seg = SegBar.new()
	_extract_seg.blocks = 18
	_extract_seg.gap = 2.0
	_extract_seg.position = Vector2(16, 38)
	_extract_seg.size = Vector2(328, 6)
	_extract_seg.filled_color = UITheme.GREEN
	_extract_panel.add_child(_extract_seg)

	_extract_panel.visible = false


## Raid clock plate (T1): top-centre, right of the extraction bar and sharing
## its plate grammar (near-black fill, thin brackets, tabular numerals). Hidden
## until a raid calls set_raid_clock(), so the range HUD is unchanged.
func _build_raid_clock() -> void:
	_clock_panel = Control.new()
	_clock_panel.name = "RaidClock"
	_clock_panel.anchor_left = 0.5
	_clock_panel.anchor_right = 0.5
	_clock_panel.anchor_top = 0.0
	_clock_panel.anchor_bottom = 0.0
	_clock_panel.offset_left = 196.0
	_clock_panel.offset_right = 336.0
	_clock_panel.offset_top = 18.0
	_clock_panel.offset_bottom = 76.0
	_clock_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_clock_panel)

	var frame: UIFrame = UIFrame.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.fill_alpha = 0.88
	frame.fill_color = Color(0.020, 0.030, 0.022)
	frame.bracket_len = 12.0
	frame.top_accent = 0.28
	_clock_panel.add_child(frame)

	var tag: Label = UITheme.label("RAID CLOCK", 10, UITheme.MUTED, true, true)
	tag.position = Vector2(14, 6)
	tag.size = Vector2(120, 14)
	_clock_panel.add_child(tag)

	_clock_label = UITheme.number("5:00", 26, UITheme.WHITE)
	_clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_clock_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_clock_label.position = Vector2(60, 24)
	_clock_label.size = Vector2(62, 30)
	_clock_panel.add_child(_clock_label)

	_clock_panel.visible = false


## Four hairlines + a single green centre dot. Hard edges only.
func _build_crosshair() -> void:
	_crosshair = Control.new()
	_crosshair.name = "Crosshair"
	_centre_control(_crosshair, Vector2(32, 32))
	add_child(_crosshair)

	var specs: Array = [
		[Vector2(14.5, 1.0), Vector2(1.0, 9.0), Vector2(15.5, 2.0)],    # top
		[Vector2(14.5, 22.0), Vector2(1.0, 9.0), Vector2(15.5, 22.0)],  # bottom
		[Vector2(2.0, 15.5), Vector2(9.0, 1.0), Vector2(2.0, 15.5)],    # left
		[Vector2(22.0, 15.5), Vector2(9.0, 1.0), Vector2(22.0, 15.5)],  # right
	]
	for spec: Array in specs:
		var line: ColorRect = ColorRect.new()
		line.size = spec[1]
		line.position = spec[2]
		line.color = Color(0.92, 0.96, 0.90, 0.92)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_crosshair.add_child(line)
		_crosshair_lines.append(line)

	var dot: ColorRect = ColorRect.new()
	dot.name = "Dot"
	dot.size = Vector2(2, 2)
	dot.position = Vector2(15, 15)
	dot.color = UITheme.GREEN
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.add_child(dot)


func _build_hit_marker() -> void:
	_hit_marker = Control.new()
	_hit_marker.name = "HitMarker"
	_centre_control(_hit_marker, Vector2(24, 24))
	_hit_marker.visible = false
	_hit_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hit_marker)
	# Four short 45° ticks tucked into the crosshair gap — compact enough to read
	# as a confirmation flash instead of a second crosshair.
	var quads: Array = [
		[Vector2(3.5, 3.5), -PI * 0.25],
		[Vector2(20.5, 3.5), PI * 0.25],
		[Vector2(3.5, 20.5), PI * 0.25],
		[Vector2(20.5, 20.5), -PI * 0.25],
	]
	for q: Array in quads:
		var bar: ColorRect = ColorRect.new()
		bar.size = Vector2(6, 2)
		bar.pivot_offset = Vector2(3, 1)
		bar.position = q[0]
		bar.rotation = q[1]
		bar.color = UITheme.GREEN
		_hit_marker.add_child(bar)


## Kill confirmation marker (T3): same four 45° ticks as the hit marker, but
## 1.6× larger and in BAD red. A hit should stay light (it fires on every
## bullet); a kill is at most 17 times a raid and deserves the louder tick.
func _build_kill_marker() -> void:
	_kill_marker = Control.new()
	_kill_marker.name = "KillMarker"
	_centre_control(_kill_marker, Vector2(40, 40))
	_kill_marker.visible = false
	_kill_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_kill_marker)
	var quads: Array = [
		[Vector2(5.6, 5.6), -PI * 0.25],
		[Vector2(32.8, 5.6), PI * 0.25],
		[Vector2(5.6, 32.8), PI * 0.25],
		[Vector2(32.8, 32.8), -PI * 0.25],
	]
	for q: Array in quads:
		var bar: ColorRect = ColorRect.new()
		bar.size = Vector2(9.6, 3.2)
		bar.pivot_offset = Vector2(4.8, 1.6)
		bar.position = q[0]
		bar.rotation = q[1]
		bar.color = UITheme.BAD
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_kill_marker.add_child(bar)


## Amber "爆头 HEADSHOT" callout that floats above the crosshair. Deliberately
## separate from the hit marker so a body hit stays subtle and only the head
## multiplier gets the louder treatment.
func _build_headshot_marker() -> void:
	_headshot_label = UITheme.label("爆头  HEADSHOT", 15, HEADSHOT_COLOR, true, true)
	_headshot_label.name = "HeadshotMarker"
	_headshot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_headshot_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_headshot_label.visible = false
	_headshot_label.modulate.a = 0.0
	_centre_control(_headshot_label, Vector2(260, 24))
	# Lift it clear of the crosshair gap.
	_headshot_label.offset_top -= 62
	_headshot_label.offset_bottom -= 62
	add_child(_headshot_label)


func _on_headshot_landed() -> void:
	if _headshot_label == null:
		return
	if _headshot_tween != null and _headshot_tween.is_valid():
		_headshot_tween.kill()
	_headshot_label.visible = true
	_headshot_label.modulate.a = 1.0
	_headshot_label.scale = Vector2(1.28, 1.28)
	_headshot_tween = create_tween()
	_headshot_tween.set_parallel(true)
	_headshot_tween.tween_property(_headshot_label, "scale", Vector2.ONE, 0.10)
	_headshot_tween.tween_property(_headshot_label, "modulate:a", 0.0, 0.42) \
			.set_delay(0.26)
	_headshot_tween.set_parallel(false)
	_headshot_tween.tween_callback(func() -> void:
		if _headshot_label != null:
			_headshot_label.visible = false)


## Bottom-right weapon plate: code, calibre tag, magazine count and a blocky
## segmented magazine gauge.
func _build_weapon_panel() -> void:
	_panel = Control.new()
	_panel.name = "WeaponPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_anchor_bottom_right(_panel, PANEL_SIZE, MARGIN)
	add_child(_panel)

	_panel_frame = UIFrame.new()
	_panel_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel_frame.fill_alpha = 0.86
	_panel_frame.fill_color = Color(0.043, 0.058, 0.047)
	_panel_frame.bracket_len = 12.0
	_panel_frame.top_accent = 0.20
	_panel.add_child(_panel_frame)

	# Green state bar on the left edge: reads as the panel's "powered" strip.
	var strip: ColorRect = ColorRect.new()
	strip.position = Vector2(0, 10)
	strip.size = Vector2(2, 22)
	strip.color = UITheme.GREEN
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(strip)

	_code_label = UITheme.label("AR-15", 19, UITheme.WHITE, true, true)
	_code_label.position = Vector2(14, 8)
	_code_label.size = Vector2(150, 24)
	_panel.add_child(_code_label)

	_tag_label = UITheme.label("5.56 NATO", UITheme.T_TAG, UITheme.GREEN, true, true)
	_tag_label.position = Vector2(16, 32)
	_tag_label.size = Vector2(150, 14)
	_panel.add_child(_tag_label)

	# Packed-gun position ("2 / 2"): the number keys pick by this index, so the
	# HUD states it instead of leaving players to guess slot numbers.
	_carried_label = UITheme.label("1/1", UITheme.T_TAG, UITheme.MUTED, true, true)
	_carried_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_carried_label.position = Vector2(262, 32)
	_carried_label.size = Vector2(96, 14)
	_panel.add_child(_carried_label)

	# Right-aligned action type sits on the same line as the model code.
	_name_label = UITheme.label("突击步枪", 11, UITheme.TEXT, false, false)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_name_label.position = Vector2(180, 12)
	_name_label.size = Vector2(178, 16)
	_panel.add_child(_name_label)

	var rule: ColorRect = ColorRect.new()
	rule.position = Vector2(14, 52)
	rule.size = Vector2(PANEL_SIZE.x - 28, 1)
	rule.color = UITheme.LINE_SOFT
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(rule)

	var mag_tag: Label = UITheme.label("MAG", 9, UITheme.MUTED, true, true)
	mag_tag.position = Vector2(14, 60)
	mag_tag.size = Vector2(80, 12)
	_panel.add_child(mag_tag)

	_ammo_label = UITheme.number("30", 44, UITheme.WHITE)
	_ammo_label.position = Vector2(12, 68)
	_ammo_label.size = Vector2(110, 52)
	_panel.add_child(_ammo_label)

	_reserve_label = UITheme.number("/ 180", 17, UITheme.MUTED)
	_reserve_label.position = Vector2(78, 92)
	_reserve_label.size = Vector2(120, 24)
	_panel.add_child(_reserve_label)

	_seg = SegBar.new()
	_seg.blocks = 12
	_seg.position = Vector2(16, 126)
	_seg.size = Vector2(190, 4)
	_panel.add_child(_seg)

	# Weapon silhouette, drawn flat in the signal green at low alpha.
	var silo_root: Control = Control.new()
	silo_root.position = Vector2(232, 64)
	silo_root.size = Vector2(126, 66)
	silo_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(silo_root)
	for i: int in range(Weapon.WEAPON_NAMES.size()):
		var poly: Polygon2D = Polygon2D.new()
		poly.color = Color(0.647, 1.0, 0.180, 0.55)
		poly.scale = Vector2(0.52, 0.52)
		poly.position = Vector2.ZERO
		poly.visible = i == 0
		silo_root.add_child(poly)
		_silhouettes.append(poly)
	_build_silhouettes()

	# Knife glyph: same silo, same flat green, so an empty hands slot still
	# reads as "you are holding something" rather than a broken panel.
	_knife_silhouette = Node2D.new()
	_knife_silhouette.name = "KnifeSilhouette"
	_knife_silhouette.scale = Vector2(0.86, 0.86)
	_knife_silhouette.position = Vector2(14, 4)
	_knife_silhouette.visible = false
	silo_root.add_child(_knife_silhouette)
	_knife_part("Blade", PackedVector2Array([
		Vector2(2, 30), Vector2(58, 24), Vector2(72, 30), Vector2(58, 36), Vector2(2, 33),
	]))
	_knife_part("Guard", PackedVector2Array([
		Vector2(70, 20), Vector2(76, 20), Vector2(76, 40), Vector2(70, 40),
	]))
	_knife_part("Grip", PackedVector2Array([
		Vector2(76, 24), Vector2(116, 26), Vector2(116, 34), Vector2(76, 36),
	]))


func _build_readouts() -> void:
	# Top-left performance block.
	var perf: Control = Control.new()
	perf.name = "Perf"
	_anchor_top_left(perf, Vector2(150, 40), MARGIN - 6.0, 14.0)
	perf.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(perf)

	var perf_rule: ColorRect = ColorRect.new()
	perf_rule.size = Vector2(1, 30)
	perf_rule.position = Vector2(0, 2)
	perf_rule.color = UITheme.GREEN
	perf.add_child(perf_rule)

	var perf_tag: Label = UITheme.label("PERF", 9, UITheme.MUTED, true, true)
	perf_tag.position = Vector2(10, 0)
	perf_tag.size = Vector2(80, 12)
	perf.add_child(perf_tag)

	_fps_value = UITheme.number("--", 21, UITheme.TEXT)
	_fps_value.position = Vector2(10, 12)
	_fps_value.size = Vector2(70, 26)
	perf.add_child(_fps_value)

	var fps_unit: Label = UITheme.label("FPS", 9, UITheme.FAINT, true, true)
	fps_unit.position = Vector2(56, 22)
	fps_unit.size = Vector2(40, 12)
	perf.add_child(fps_unit)

	# Bottom-left control legend.
	var legend: Control = Control.new()
	legend.name = "Legend"
	legend.anchor_top = 1.0
	legend.anchor_bottom = 1.0
	legend.offset_left = MARGIN - 4.0
	legend.offset_right = MARGIN + 470.0
	legend.offset_top = -58.0
	legend.offset_bottom = -16.0
	legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(legend)

	var legend_rule: ColorRect = ColorRect.new()
	legend_rule.size = Vector2(28, 1)
	legend_rule.position = Vector2(0, 2)
	legend_rule.color = UITheme.GREEN
	legend.add_child(legend_rule)

	# Near-black plate keeps the legend readable over the bright concrete floor
	# without printing a grey sticker on top of the render.
	var legend_plate: ColorRect = ColorRect.new()
	legend_plate.position = Vector2(-8, 8)
	legend_plate.size = Vector2(452, 40)
	legend_plate.color = Color(0.020, 0.026, 0.022, 0.84)
	legend_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend.add_child(legend_plate)
	legend.move_child(legend_plate, 1)

	_hint_label = UITheme.label(
			HINT_ARMED,
			11, UITheme.TEXT, false, false)
	_hint_label.position = Vector2(0, 10)
	_hint_label.size = Vector2(470, 18)
	legend.add_child(_hint_label)

	var legend_line2: Label = UITheme.label(
			"N 检视   ·   B 切换射击模式   ·   ESC 系统菜单",
			10, UITheme.MUTED, false, false)
	legend_line2.position = Vector2(0, 27)
	legend_line2.size = Vector2(470, 18)
	legend.add_child(legend_line2)

	# Centre status (reload / inspect) — sits just under the crosshair.
	_status_label = UITheme.label("", 13, UITheme.GREEN, true, true)
	_centre_control(_status_label, Vector2(300, 24))
	_status_label.offset_top = 34
	_status_label.offset_bottom = 58
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_status_label)

	# Interaction prompt — bracketed plate, centred below the reticle.
	_interact_label = UITheme.label("", 14, UITheme.GREEN, true, false)
	_interact_label.add_theme_stylebox_override("normal",
			UITheme.box(Color(0.024, 0.031, 0.026, 0.82), UITheme.GREEN, 1,
					Vector4(14, 7, 14, 7)))
	_centre_control(_interact_label, Vector2(420, 34))
	_interact_label.offset_top = 74
	_interact_label.offset_bottom = 108
	_interact_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_interact_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_interact_label)

	_flash_label = UITheme.label("", 13, UITheme.GREEN_BRIGHT, true, false)
	_centre_control(_flash_label, Vector2(460, 26))
	_flash_label.offset_top = 112
	_flash_label.offset_bottom = 138
	_flash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_flash_label)


## Shared side-view silhouettes, flat polygons with no texture.
func _build_silhouettes() -> void:
	_silhouettes[0].polygon = PackedVector2Array([
		Vector2(4, 40), Vector2(4, 48), Vector2(70, 48), Vector2(70, 52),
		Vector2(112, 52), Vector2(112, 58), Vector2(126, 58), Vector2(126, 108),
		Vector2(146, 108), Vector2(146, 58), Vector2(160, 58), Vector2(160, 96),
		Vector2(172, 96), Vector2(172, 58), Vector2(196, 58), Vector2(196, 34),
		Vector2(160, 34), Vector2(160, 28), Vector2(112, 28), Vector2(108, 34),
		Vector2(70, 34), Vector2(70, 40),
	])
	_silhouettes[1].polygon = PackedVector2Array([
		Vector2(4, 30), Vector2(4, 44), Vector2(104, 44), Vector2(104, 50),
		Vector2(118, 50), Vector2(118, 58), Vector2(104, 58), Vector2(104, 66),
		Vector2(86, 66), Vector2(92, 112), Vector2(124, 112), Vector2(124, 122),
		Vector2(72, 122), Vector2(68, 64), Vector2(48, 64), Vector2(54, 88),
		Vector2(40, 90), Vector2(30, 64), Vector2(4, 64),
	])
	_silhouettes[2].polygon = PackedVector2Array([
		Vector2(4, 40), Vector2(4, 46), Vector2(74, 46), Vector2(74, 42),
		Vector2(112, 42), Vector2(112, 47), Vector2(128, 47), Vector2(128, 56),
		Vector2(150, 56), Vector2(158, 104), Vector2(176, 108), Vector2(170, 58),
		Vector2(184, 58), Vector2(188, 92), Vector2(196, 94), Vector2(198, 56),
		Vector2(214, 56), Vector2(214, 32), Vector2(196, 32), Vector2(196, 38),
		Vector2(128, 38), Vector2(128, 34), Vector2(74, 34), Vector2(74, 40),
	])
	_silhouettes[3].polygon = PackedVector2Array([
		Vector2(4, 40), Vector2(4, 48), Vector2(66, 48), Vector2(66, 44),
		Vector2(112, 44), Vector2(112, 56), Vector2(136, 56), Vector2(136, 105),
		Vector2(154, 105), Vector2(154, 56), Vector2(184, 56), Vector2(184, 34),
		Vector2(140, 34), Vector2(140, 38), Vector2(66, 38), Vector2(66, 40),
	])
	_silhouettes[4].polygon = PackedVector2Array([
		Vector2(4, 28), Vector2(4, 46), Vector2(110, 46), Vector2(110, 54),
		Vector2(124, 54), Vector2(124, 62), Vector2(106, 62), Vector2(106, 70),
		Vector2(84, 70), Vector2(96, 116), Vector2(132, 116), Vector2(132, 126),
		Vector2(70, 126), Vector2(64, 68), Vector2(44, 68), Vector2(52, 92),
		Vector2(36, 94), Vector2(28, 68), Vector2(4, 68),
	])
	_silhouettes[5].polygon = PackedVector2Array([
		Vector2(4, 42), Vector2(4, 50), Vector2(76, 50), Vector2(76, 46),
		Vector2(124, 46), Vector2(124, 56), Vector2(138, 56), Vector2(138, 97),
		Vector2(152, 97), Vector2(152, 56), Vector2(188, 56), Vector2(188, 34),
		Vector2(138, 34), Vector2(138, 28), Vector2(76, 28), Vector2(76, 42),
		Vector2(92, 22), Vector2(126, 22), Vector2(126, 30), Vector2(92, 30),
	])


func _knife_part(node_name: String, points: PackedVector2Array) -> void:
	var poly: Polygon2D = Polygon2D.new()
	poly.name = node_name
	poly.polygon = points
	poly.color = Color(0.647, 1.0, 0.180, 0.55)
	_knife_silhouette.add_child(poly)


func _centre_control(c: Control, s: Vector2) -> void:
	c.anchor_left = 0.5
	c.anchor_right = 0.5
	c.anchor_top = 0.5
	c.anchor_bottom = 0.5
	c.offset_left = -s.x * 0.5
	c.offset_right = s.x * 0.5
	c.offset_top = -s.y * 0.5
	c.offset_bottom = s.y * 0.5
	c.pivot_offset = s * 0.5


func _anchor_bottom_right(c: Control, s: Vector2, m: float) -> void:
	c.anchor_left = 1.0
	c.anchor_right = 1.0
	c.anchor_top = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = -s.x - m
	c.offset_right = -m
	c.offset_top = -s.y - m
	c.offset_bottom = -m


func _anchor_top_left(c: Control, s: Vector2, x: float, y: float) -> void:
	c.anchor_left = 0.0
	c.anchor_right = 0.0
	c.anchor_top = 0.0
	c.anchor_bottom = 0.0
	c.offset_left = x
	c.offset_right = x + s.x
	c.offset_top = y
	c.offset_bottom = y + s.y


# --------------------------------------------------------------------------- #
# Runtime
# --------------------------------------------------------------------------- #
func _process(delta: float) -> void:
	_update_crosshair(delta)
	_fps_timer += delta
	if _fps_timer < FPS_REFRESH_INTERVAL:
		return
	_fps_timer = 0.0
	var fps: int = Engine.get_frames_per_second()
	_fps_value.text = "%d" % fps
	if fps >= 55:
		_fps_value.add_theme_color_override("font_color", UITheme.TEXT)
	elif fps >= 30:
		_fps_value.add_theme_color_override("font_color", UITheme.WARN)
	else:
		_fps_value.add_theme_color_override("font_color", UITheme.BAD)


## Crosshair width follows the weapon's real dispersion, so the player can see
## the difference between a tap and a spray without any text.
func _update_crosshair(delta: float) -> void:
	if _crosshair == null:
		return
	_crosshair_kick = maxf(0.0, _crosshair_kick - delta * 3.4)
	var spread: float = _weapon.current_spread() if _weapon != null else 0.0
	var target: float = 1.0 + minf(spread, 0.12) * 13.0 + _crosshair_kick
	var k: float = 1.0 - exp(-22.0 * delta)
	_crosshair.scale = _crosshair.scale.lerp(Vector2(target, target), k)


func _on_weapon_changed(slot: int, display_name: String, current: int, reserve: int, is_auto: bool) -> void:
	if _code_label == null:
		return
	_current_slot = slot
	_code_label.text = Weapon.WEAPON_CODES[slot]
	_tag_label.text = SLOT_TAGS[slot] if slot < SLOT_TAGS.size() else ""
	_name_label.text = display_name
	for i: int in range(_silhouettes.size()):
		_silhouettes[i].visible = i == slot
	if _knife_silhouette != null:
		_knife_silhouette.visible = false
	if _hint_label != null:
		_hint_label.text = HINT_ARMED
	if _carried_label != null and _weapon != null:
		var packed: int = _weapon.carried_count()
		var index: int = _weapon.current_carried_index()
		_carried_label.text = "%d/%d" % [index + 1, packed] if index >= 0 else "—/%d" % packed
	_on_ammo_changed(current, reserve)
	_on_fire_mode_changed(is_auto)


## Knife-only readout. Slot-indexed tables (WEAPON_CODES / SLOT_TAGS /
## silhouettes) don't apply here, so this paints the panel itself.
func _on_unarmed_changed(unarmed: bool) -> void:
	if _code_label == null or not unarmed:
		return
	_current_slot = -1
	_code_label.text = "KNIFE"
	_tag_label.text = "近战 · MELEE"
	_tag_label.add_theme_color_override("font_color", UITheme.GREEN)
	_name_label.text = "战术匕首 · 空手"
	_carried_label.text = "空手"
	for poly: Polygon2D in _silhouettes:
		poly.visible = false
	if _knife_silhouette != null:
		_knife_silhouette.visible = true
	_ammo_label.text = "—"
	_ammo_label.add_theme_color_override("font_color", UITheme.MUTED)
	_reserve_label.text = "/ —"
	_seg.set_ratio(0.0)
	_crosshair.visible = true
	if _hint_label != null:
		_hint_label.text = HINT_UNARMED


func _on_aim_state_changed(is_aiming: bool) -> void:
	# Only the two procedural view-models have centre-aligned iron sights, so
	# hide the screen crosshair for those. The M24 draws its own full-screen
	# scope reticle while scoped, so its crosshair goes too. AK, M870 and the
	# Desert Eagle have no usable centre sight and keep the crosshair in ADS.
	var centred_sight: bool = _current_slot == Weapon.SLOT_AR \
			or _current_slot == Weapon.SLOT_PISTOL \
			or _current_slot == Weapon.SLOT_SNIPER
	_crosshair.visible = not is_aiming or not centred_sight


func _on_ammo_changed(current: int, reserve: int) -> void:
	if _ammo_label == null:
		return
	# An empty magazine pool must not repaint numbers over the knife readout.
	if _weapon != null and _weapon.is_unarmed():
		_ammo_label.text = "—"
		_ammo_label.add_theme_color_override("font_color", UITheme.MUTED)
		_reserve_label.text = "/ —"
		_seg.set_ratio(0.0)
		return
	_ammo_label.text = "%d" % current
	_reserve_label.text = "/ %d" % reserve
	var cap: int = maxi(1, _weapon.current_mag_size() if _weapon != null else 1)
	# Colour is information: white while healthy, amber when low, red when dry.
	var low: bool = current <= maxi(1, int(round(float(cap) * 0.25)))
	_ammo_label.add_theme_color_override("font_color",
			UITheme.BAD if current == 0 else (UITheme.WARN if low else UITheme.WHITE))
	_seg.set_ratio(float(current) / float(cap))


## Armour readout. `armor_pct` / `helmet_pct` are damage-reduction percentages;
## durability is pooled so the player reads one number that actually matters.
func set_armor(armor_pct: int, durability: int, durability_max: int,
		helmet_pct: int, helmet_dur: int, helmet_max: int) -> void:
	if _armor_label == null or _armor_tag == null:
		return
	var pct: int = mini(70, maxi(0, armor_pct) + maxi(0, helmet_pct))
	var dur: int = maxi(0, durability) + maxi(0, helmet_dur)
	var dur_max: int = maxi(1, maxi(0, durability_max) + maxi(0, helmet_max))
	if pct <= 0 or dur <= 0:
		_armor_tag.text = "ARMOR"
		_armor_label.text = "—"
		_armor_label.add_theme_color_override("font_color", UITheme.FAINT)
		return
	_armor_tag.text = "ARMOR+HELM" if helmet_pct > 0 else "ARMOR"
	_armor_label.text = "-%d%%  %d/%d" % [pct, dur, dur_max]
	var ratio: float = float(dur) / float(dur_max)
	_armor_label.add_theme_color_override("font_color",
			UITheme.GREEN if ratio > 0.35 else UITheme.BAD)


## Mirror the weapon ammo rule: white when healthy, amber when hurt, red when
## critical. The segmented bar shares the same colour so the plate reads at a
## glance without having to parse the number.
func _on_health_changed(current: int, maximum: int) -> void:
	if _hp_label == null:
		return
	var max_val: int = maxi(1, maximum)
	var hp: int = clampi(current, 0, max_val)
	var ratio: float = float(hp) / float(max_val)
	_hp_label.text = "%d" % hp
	_hp_max_label.text = "/ %d" % max_val
	var tone: Color = UITheme.WHITE if ratio > 0.5 \
			else (UITheme.WARN if ratio > 0.25 else UITheme.BAD)
	_hp_label.add_theme_color_override("font_color", tone)
	_hp_seg.filled_color = tone
	_hp_seg.set_ratio(ratio)


## Backpack readout mirrors the weapon/health grammar: white slots, green
## value, segmented slot gauge that turns amber as the bag fills up.
func _on_inventory_changed(used: int, capacity: int, value: int) -> void:
	if _bag_slots_label == null:
		return
	_bag_slots_label.text = "%d/%d" % [used, capacity]
	_bag_value_label.text = "%d" % value
	var ratio: float = float(used) / float(maxi(1, capacity))
	_bag_seg.filled_color = UITheme.WHITE if ratio < 0.6 \
			else (UITheme.WARN if ratio < 0.9 else UITheme.BAD)
	_bag_seg.set_ratio(ratio)


func _on_fire_mode_changed(is_auto: bool) -> void:
	if _current_slot < 0:
		return
	_tag_label.text = "%s  %s" % [SLOT_TAGS[_current_slot], "AUTO" if is_auto else "SEMI"]
	_tag_label.add_theme_color_override("font_color",
			UITheme.GREEN if is_auto else UITheme.WARN)


func _on_shot_fired() -> void:
	# Sharp warm flash on the crosshair; the width itself is driven by the
	# weapon's dispersion in _update_crosshair so it never lies about accuracy.
	if _shot_tween != null and _shot_tween.is_valid():
		_shot_tween.kill()
	_crosshair_kick = 0.42
	for line: ColorRect in _crosshair_lines:
		line.color = UITheme.GREEN_BRIGHT
	_shot_tween = create_tween()
	_shot_tween.tween_method(_tint_crosshair, 1.0, 0.0, 0.14)


func _tint_crosshair(t: float) -> void:
	for line: ColorRect in _crosshair_lines:
		line.color = Color(0.92, 0.96, 0.90, 0.92).lerp(UITheme.GREEN_BRIGHT, t)


func _on_hit_confirmed() -> void:
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_marker.visible = true
	_hit_marker.scale = Vector2(1.5, 1.5)
	_hit_tween = create_tween()
	_hit_tween.set_parallel(true)
	_hit_tween.tween_property(_hit_marker, "scale", Vector2.ONE, 0.09)
	_hit_tween.set_parallel(false)
	_hit_tween.tween_interval(0.10)
	_hit_tween.finished.connect(func() -> void: _hit_marker.visible = false)


## Kill confirmation (T3): the red marker pops at 1.7×, settles in 0.12 s, holds
## briefly and fades. Heavier and slower than the hit marker on purpose.
## `kills` / `total` are accepted for callers that want to caption the beat;
## the text line itself still comes from RaidLevel's flash_message().
func on_kill_confirmed(_kills: int, _total: int) -> void:
	if _kill_marker == null:
		return
	if _kill_tween != null and _kill_tween.is_valid():
		_kill_tween.kill()
	_kill_marker.modulate.a = 1.0
	_kill_marker.visible = true
	_kill_marker.scale = Vector2(1.7, 1.7)
	_kill_tween = create_tween()
	_kill_tween.tween_property(_kill_marker, "scale", Vector2.ONE, 0.12)
	_kill_tween.tween_interval(0.25)
	_kill_tween.tween_property(_kill_marker, "modulate:a", 0.0, 0.30)
	_kill_tween.finished.connect(func() -> void:
		if _kill_marker != null:
			_kill_marker.visible = false)


func _set_status(text: String, color: Color) -> void:
	_status_label.text = text
	_status_label.add_theme_color_override("font_color", color)


## Show/hide the world-interaction prompt (ammo box / workbench).
func set_interact_prompt(text: String) -> void:
	_interact_label.text = text
	_interact_label.visible = text != ""


## Brief transient message (e.g. "+120 步枪弹"), then fade back to blank.
func flash_message(text: String) -> void:
	_flash_label.text = text
	_flash_label.modulate.a = 0.95
	var tween: Tween = create_tween()
	tween.tween_interval(1.2)
	tween.tween_property(_flash_label, "modulate:a", 0.0, 0.6)
