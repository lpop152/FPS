## Short-lived flash + spark burst at a bullet impact. The node owns every
## child it creates and frees itself when the tween ends, so nothing else holds
## a reference to a freed instance (the lifecycle bug fixed for decals earlier).
class_name ImpactFx
extends Node3D

const SPARK_COUNT: int = 5

var _flash: MeshInstance3D
var _flash_mat: StandardMaterial3D
var _sparks: Array[MeshInstance3D] = []
var _spark_mats: Array[StandardMaterial3D] = []
var _light: OmniLight3D


## `metal = true` for steel targets (hot sparks), false for concrete/dust.
func play(point: Vector3, normal: Vector3, metal: bool) -> void:
	global_position = point
	var n: Vector3 = normal.normalized()
	if n.length_squared() < 0.5:
		n = Vector3.FORWARD
	var up: Vector3 = Vector3.UP
	if absf(n.dot(up)) > 0.99:
		up = Vector3.FORWARD
	global_transform.basis = Basis().looking_at(n, up)

	var tint: Color = Color(1.0, 0.68, 0.24) if metal else Color(1.0, 0.86, 0.58)

	# Bright core that pops for a couple of frames, then vanishes.
	_flash = MeshInstance3D.new()
	var core: SphereMesh = SphereMesh.new()
	core.radius = 0.045
	core.height = 0.09
	_flash.mesh = core
	_flash_mat = _make_material(tint)
	_flash.material_override = _flash_mat
	add_child(_flash)

	# A handful of tiny sparks thrown out along the impact normal.
	for i: int in range(SPARK_COUNT):
		var shard: MeshInstance3D = MeshInstance3D.new()
		var sm: SphereMesh = SphereMesh.new()
		sm.radius = 0.009
		sm.height = 0.018
		shard.mesh = sm
		var mat: StandardMaterial3D = _make_material(tint)
		shard.material_override = mat
		add_child(shard)
		_sparks.append(shard)
		_spark_mats.append(mat)

	# Very short range light so the hit reads even on a bright wall.
	_light = OmniLight3D.new()
	_light.light_color = tint
	_light.omni_range = 1.6
	_light.light_energy = 2.2
	add_child(_light)

	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(_flash, "scale", Vector3.ONE * 2.6, 0.09)
	tw.tween_property(_flash_mat, "albedo_color:a", 0.0, 0.12)
	tw.tween_property(_light, "light_energy", 0.0, 0.10)
	for i: int in range(_sparks.size()):
		var dir: Vector3 = Vector3(
			randf_range(-1.0, 1.0),
			randf_range(-1.0, 1.0),
			randf_range(0.2, 1.0)).normalized()
		tw.tween_property(_sparks[i], "position", dir * randf_range(0.12, 0.26), 0.16)
		tw.tween_property(_spark_mats[i], "albedo_color:a", 0.0, 0.18)
	tw.set_parallel(false)
	tw.tween_interval(0.02)
	tw.finished.connect(queue_free)


static func _make_material(tint: Color) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 1.0)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
