## A spent cartridge casing. Pure physics: inherits a launch impulse from the
## weapon, tumbles, then frees itself after a short lifetime.
class_name Shell
extends RigidBody3D

## Emitted once, on the first floor/wall contact, so the casing tinks instead
## of rattling on every bounce.
signal landed

@export var lifetime: float = 4.0

var _has_landed: bool = false

func _ready() -> void:
	collision_layer = 4
	collision_mask = 1 | 2
	linear_damp = 0.1
	angular_damp = 0.1
	# body_entered needs contact monitoring AND a non-zero contact buffer.
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)
	var timer: Timer = Timer.new()
	timer.one_shot = true
	timer.wait_time = lifetime
	timer.timeout.connect(queue_free)
	add_child(timer)
	timer.start()


func _on_body_entered(_body: Node) -> void:
	if _has_landed:
		return
	_has_landed = true
	landed.emit()
