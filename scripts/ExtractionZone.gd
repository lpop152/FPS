## Extraction pad. An Area3D that reports player presence; the dwell timer is
## owned by RaidLevel so the zone stays a dumb, reusable sensor.
class_name ExtractionZone
extends Area3D

@export var zone_id: StringName = &"extract_alpha"
@export var radius: float = 2.0

var _inside: bool = false
var _beacon: MeshInstance3D
var _glow: OmniLight3D


func _ready() -> void:
	monitoring = true
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = radius
	shape.height = 2.4
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = Vector3(0, 1.2, 0)
	add_child(col)
	_build_visuals()
	body_entered.connect(_on_body)
	body_exited.connect(_off_body)


func is_player_inside() -> bool:
	return _inside


func set_active(active: bool) -> void:
	if _glow == null:
		return
	_glow.light_energy = 1.2 if active else 0.5
	if _beacon != null:
		var m: StandardMaterial3D = _beacon.material_override as StandardMaterial3D
		if m != null:
			m.emission_energy_multiplier = 1.4 if active else 0.5


func _on_body(body: Node3D) -> void:
	if body is Player:
		_inside = true
		EventBus.extraction_changed.emit(true, zone_id, 0.0)


func _off_body(body: Node3D) -> void:
	if body is Player:
		_inside = false
		EventBus.extraction_changed.emit(false, zone_id, 0.0)


func _build_visuals() -> void:
	var pad: StandardMaterial3D = _mat(Color(0.10, 0.16, 0.10), 0.3, 0.55)
	var ring: StandardMaterial3D = _mat(Color(0.62, 0.95, 0.16), 0.0, 0.4)
	ring.emission_enabled = true
	ring.emission = Color(0.45, 0.9, 0.12)
	ring.emission_energy_multiplier = 1.2

	var disc: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.06
	disc.mesh = cyl
	disc.position = Vector3(0, 0.05, 0)
	disc.material_override = pad
	add_child(disc)

	for r: float in [radius * 0.95, radius * 0.72]:
		var torus: MeshInstance3D = MeshInstance3D.new()
		var tm: TorusMesh = TorusMesh.new()
		tm.inner_radius = r - 0.05
		tm.outer_radius = r
		tm.rings = 24
		torus.mesh = tm
		torus.position = Vector3(0, 0.1, 0)
		torus.rotation_degrees = Vector3(90, 0, 0)
		torus.material_override = ring
		add_child(torus)

	_beacon = MeshInstance3D.new()
	var bm: CylinderMesh = CylinderMesh.new()
	bm.top_radius = 0.12
	bm.bottom_radius = 0.12
	bm.height = 2.2
	_beacon.mesh = bm
	_beacon.position = Vector3(0, 1.2, 0)
	_beacon.material_override = ring
	add_child(_beacon)

	var light: OmniLight3D = OmniLight3D.new()
	light.position = Vector3(0, 1.4, 0)
	light.light_color = Color(0.5, 1.0, 0.2)
	light.light_energy = 1.2
	light.omni_range = 4.0
	light.shadow_enabled = false
	add_child(light)
	_glow = light


func _mat(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m
