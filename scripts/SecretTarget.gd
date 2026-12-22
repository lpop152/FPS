## A hidden photo plate tucked in a dark corner of the range. Unlike regular
## targets it never tips or resets — every hit simply pays out a fixed bounty.
##
## Self-contained: it builds its own frame/photo/flash subtrees in _ready(), so
## it can be instanced anywhere with no external wiring beyond the photo texture.
## Follows the same duck-typed damage protocol as Target/Enemy: the weapon calls
## take_hit() on whatever its ray hits. This component does NOT touch MetaSave
## directly; it emits a typed signal and lets the scene assembler decide what
## a reward means. That keeps the meta layer out of gameplay nodes.
class_name SecretTarget
extends StaticBody3D

## Emitted on every confirmed hit. [param amount] is the credits to grant.
signal secret_hit(amount: int)

## Credits paid per hit. Configured by Main at assembly time.
@export var reward: int = 1000
## Photo texture shown on the plate. Injected by Main so this node stays
## reusable and testable without hard-coding an asset path.
@export var photo_texture: Texture2D

var _flash_mat: StandardMaterial3D
var _hit_tween: Tween


func _ready() -> void:
	# Same layer as range targets so Bullet.HIT_MASK (2 | 8) reaches it.
	collision_layer = 2
	collision_mask = 0
	_build_visual()
	_build_collision()


## Builds the framed photo entirely from code — no imported scene dependency.
func _build_visual() -> void:
	var frame: Node3D = Node3D.new()
	frame.name = "Frame"
	add_child(frame)

	var backing: MeshInstance3D = MeshInstance3D.new()
	backing.name = "Backing"
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(1.5, 1.9, 0.1)
	backing.mesh = box
	backing.position = Vector3(0, 0, -0.06)
	backing.material_override = _mat(Color(0.1, 0.11, 0.13), 0.5, 0.5)
	frame.add_child(backing)

	var photo: MeshInstance3D = MeshInstance3D.new()
	photo.name = "Photo"
	var quad: PlaneMesh = PlaneMesh.new()
	quad.size = Vector2(1.32, 1.72)
	photo.mesh = quad
	var photo_mat: StandardMaterial3D = _mat(Color(0.85, 0.85, 0.85), 0.0, 0.85)
	if photo_texture != null:
		photo_mat.albedo_texture = photo_texture
	photo.material_override = photo_mat
	frame.add_child(photo)

	var flash: MeshInstance3D = MeshInstance3D.new()
	flash.name = "Flash"
	var fq: PlaneMesh = PlaneMesh.new()
	fq.size = Vector2(1.36, 1.76)
	flash.mesh = fq
	var flash_mat: StandardMaterial3D = _mat(Color(1, 0.85, 0.4), 0.0, 0.5)
	flash_mat.emission_enabled = true
	flash_mat.emission = Color(1, 0.82, 0.35)
	flash_mat.emission_energy_multiplier = 0.0
	flash.material_override = flash_mat
	flash.position = Vector3(0, 0, 0.012)
	frame.add_child(flash)
	_flash_mat = flash_mat

	# A small warm lamp in front of the plate (local +Z = face normal) makes the
	# corner findable without flooding the aisle. Omni avoids spotlight-aim
	# mistakes and washes the photo plus a little of the wall behind it.
	var lamp: OmniLight3D = OmniLight3D.new()
	lamp.name = "Spot"
	lamp.position = Vector3(0, 0.55, 1.1)
	lamp.light_color = Color(1.0, 0.86, 0.62)
	lamp.light_energy = 14.0
	lamp.omni_range = 7.0
	lamp.shadow_enabled = false
	frame.add_child(lamp)

	var label: Label3D = Label3D.new()
	label.name = "Tag"
	label.text = "★ 彩蛋 · 射击得分"
	label.font_size = 48
	label.modulate = Color(1.0, 0.85, 0.4)
	label.position = Vector3(0, 1.18, 0.02)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = false
	frame.add_child(label)


## A single box shape on the body itself (a shape under a plain Node3D is
## ignored by the physics server).
func _build_collision() -> void:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(1.45, 1.85, 0.2)
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	add_child(col)


## Weapon ray / blade entry point. Damage and headshot are ignored on purpose:
## this is a "per hit" reward plate, not a damageable combatant.
func take_hit(_amount: int = 1, _headshot: bool = false) -> void:
	secret_hit.emit(maxi(0, reward))
	_pulse()


## Brief warm glow so repeated hits read clearly even in the dim corner.
func _pulse() -> void:
	if _flash_mat == null:
		return
	if _hit_tween != null and _hit_tween.is_valid():
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_property(_flash_mat, "emission_energy_multiplier", 1.4, 0.05)
	_hit_tween.tween_property(_flash_mat, "emission_energy_multiplier", 0.0, 0.35)


func _mat(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	return mat
