## A piece of salvage abandoned on the floor. StaticBody3D on layer 2 so it can
## be shot at and picked up by the proximity system, but it never blocks the
## player. Carries the exact LootItem (size/value/rarity) that was discarded, so
## picking it up returns the same object — no value is invented or lost.
class_name DroppedItem
extends StaticBody3D

var item: LootItem
var pick_radius: float = 1.8

var _visual: Node3D
var _t: float = 0.0
var _base_y: float = 0.0


func setup(loot: LootItem) -> void:
	item = loot
	name = "DroppedItem"


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	_base_y = global_position.y
	_build_visual()


func get_prompt() -> String:
	var n: String = item.display_name if item != null else "回收物"
	return "[F] 拾取 %s" % n


func _physics_process(delta: float) -> void:
	_t += delta
	if _visual != null:
		_visual.rotation.y += delta * 1.4
		_visual.position.y = _base_y + 0.32 + sin(_t * 2.0) * 0.06


func _build_visual() -> void:
	var col: Color = item.color() if item != null else UITheme.GREEN
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)

	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = col
	mat.metallic = 0.2
	mat.roughness = 0.4
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = 0.9

	# Plinth + hovering core, sized loosely by the item footprint.
	var span: float = 0.24 + 0.06 * float(maxi(item.size.x, item.size.y) if item != null else 1)
	var box: MeshInstance3D = MeshInstance3D.new()
	var bm: BoxMesh = BoxMesh.new()
	bm.size = Vector3(span, span, span)
	box.mesh = bm
	box.material_override = mat
	_visual.add_child(box)

	var ring: MeshInstance3D = MeshInstance3D.new()
	var tm: TorusMesh = TorusMesh.new()
	tm.inner_radius = 0.26
	tm.outer_radius = 0.30
	tm.rings = 20
	ring.mesh = tm
	ring.rotation_degrees.x = 90.0
	ring.material_override = mat
	_visual.add_child(ring)

	var light: OmniLight3D = OmniLight3D.new()
	light.light_color = col
	light.light_energy = 0.9
	light.omni_range = 2.4
	light.shadow_enabled = false
	add_child(light)
