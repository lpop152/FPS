## Composable health: attach as a child to any actor that can take damage.
## Communicates only through signals; never reaches into its owner.
class_name HealthComponent
extends Node

signal health_changed(current: int, maximum: int)
signal died(owner_node: Node3D)

@export var max_health: int = 100

var current: int = 0
var _dead: bool = false


func _ready() -> void:
	current = maxi(1, max_health)


func is_dead() -> bool:
	return _dead


func take_damage(amount: int) -> void:
	if _dead:
		return
	current = maxi(0, current - maxi(0, amount))
	health_changed.emit(current, max_health)
	if current == 0:
		_dead = true
		died.emit(get_parent() as Node3D)


## Grow/shrink the pool mid-run without losing the proportional health the
## player has already earned. Used when a survival perk is picked.
func set_max_health(value: int) -> void:
	var next: int = maxi(1, value)
	if current > 0:
		var ratio: float = float(current) / float(maxi(1, max_health))
		current = clampi(int(round(float(next) * ratio)), 1 if not _dead else 0, next)
	max_health = next
	health_changed.emit(current, max_health)


func heal(amount: int) -> void:
	if _dead:
		return
	current = mini(max_health, current + maxi(0, amount))
	health_changed.emit(current, max_health)
