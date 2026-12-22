## Timed-treatment readout. A dumb view driven by RaidLevel: it never reads
## health or inventory itself, it only displays name / planned heal / progress.
class_name MedUseBar
extends CanvasLayer


var _box: PanelContainer
var _title: Label
var _bar: SegBar


func _ready() -> void:
	layer = 32
	visible = false
	_build()


func begin(med_name: String, duration: float, planned_heal: int) -> void:
	visible = true
	_title.text = "治疗中 · %s · +%d · %.1fs" % [med_name, planned_heal, duration]
	_bar.set_ratio(0.0)


func set_progress(progress: float) -> void:
	_bar.set_ratio(progress)


func end() -> void:
	visible = false
	_bar.set_ratio(0.0)


func _build() -> void:
	var root: Control = Control.new()
	root.name = "MedUseRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_box = PanelContainer.new()
	_box.name = "Plate"
	_box.set_anchors_preset(Control.PRESET_CENTER)
	_box.position = Vector2(-200, 108)
	_box.size = Vector2(400, 64)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_stylebox_override("panel", UITheme.box(
			Color(0.022, 0.032, 0.026, 0.96), UITheme.GREEN, 1,
			Vector4(12, 10, 12, 10)))
	root.add_child(_box)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_box.add_child(column)

	_title = UITheme.label("治疗中", 13, UITheme.GREEN, true, true)
	column.add_child(_title)

	_bar = SegBar.new()
	_bar.name = "Progress"
	_bar.custom_minimum_size = Vector2(0, 12)
	_bar.filled_color = UITheme.GREEN
	column.add_child(_bar)
