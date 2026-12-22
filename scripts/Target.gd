## A shooting-range target. Can be static or slide side to side.
## Emits hit feedback; the world manages respawn through reset().
class_name Target
extends StaticBody3D

## Emitted every time a bullet hits this target.
signal target_hit(remaining_hits: int)

## Whether this target slides horizontally.
@export var is_moving: bool = false
## Horizontal travel distance (world units) for moving targets.
@export var move_distance: float = 3.0
## Slide speed for moving targets.
@export var move_speed: float = 1.5
## Hits required to "down" the target before it auto-resets.
@export var hits_to_down: int = 3

var _hits_left: int = 0
var _start_x: float = 0.0
var _time: float = 0.0
var _down: bool = false
var _reset_timer: float = 0.0

@onready var _face: MeshInstance3D = $Pivot/Face
@onready var _pivot: Node3D = $Pivot
var _face_material: StandardMaterial3D


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	_start_x = global_position.x
	_hits_left = hits_to_down
	_face_material = _face.material_override as StandardMaterial3D


func _physics_process(delta: float) -> void:
	if is_moving and not _down:
		_time += delta * move_speed
		global_position.x = _start_x + sin(_time) * move_distance
	if _down:
		_reset_timer -= delta
		if _reset_timer <= 0.0:
			_reset()


## Called by the weapon when a bullet or blade lands on this target.
##
## Targets count HITS, not damage. Weapons now deal 20-90 per round against a
## 100 HP sentinel, so subtracting `amount` would flatten a plate in one shot
## and break the range's 3-hit drill. Both extra arguments are accepted only so
## the shared duck-typed call site works; they are intentionally ignored.
func take_hit(_amount: int = 1, _headshot: bool = false) -> void:
	if _down:
		return
	_hits_left -= 1
	target_hit.emit(_hits_left)
	_flash()
	if _hits_left <= 0:
		_down = true
		_reset_timer = 2.0
		_tilt()


func _flash() -> void:
	if _face_material == null:
		return
	var original: Color = _face_material.albedo_color
	_face_material.albedo_color = Color(1.0, 0.9, 0.45)
	var tween: Tween = create_tween()
	tween.tween_property(_face_material, "albedo_color", original, 0.18)
	# A tiny lean on each hit makes the plate visibly take the round instead of
	# only changing colour. Different axis from the fall tilt, so they stack.
	var jolt: Tween = create_tween()
	jolt.tween_property(_pivot, "rotation:z", deg_to_rad(randf_range(-5.0, 5.0)), 0.035)
	jolt.tween_property(_pivot, "rotation:z", 0.0, 0.13)


func _tilt() -> void:
	# Tip the whole assembly (face + rings + stand) around the ground hinge.
	# Slight overshoot then settle makes the plate feel like it was slammed down.
	var tween: Tween = create_tween()
	tween.tween_property(_pivot, "rotation:x", deg_to_rad(-96.0), 0.20).set_ease(Tween.EASE_IN)
	tween.tween_property(_pivot, "rotation:x", deg_to_rad(-90.0), 0.09).set_ease(Tween.EASE_OUT)


func _reset() -> void:
	_down = false
	_hits_left = hits_to_down
	global_position.x = _start_x
	var tween: Tween = create_tween()
	tween.tween_property(_pivot, "rotation:x", 0.0, 0.3).set_ease(Tween.EASE_OUT)
