## Owns all bullet-hole decals and caps their count.
## Weapon calls spawn_hole(); old decals are reclaimed first-in-first-out so a
## long firefight can never grow the scene without bound.
##
## Lifetime is owned HERE, never by the decal itself. A decal that frees itself
## silently leaves a dangling reference in _holes; popping that freed instance
## into a typed variable raises "Trying to assign invalid previously freed
## instance" (the crash seen in the 13:07 session log). Instead the decal emits
## expired BEFORE it is freed and this manager drops the reference first.
class_name BulletHoleManager
extends Node3D

const MAX_HOLES: int = 96

## Untyped on purpose: a Variant may legally hold a reference to a freed
## object, while a typed Array[BulletHole] makes indexing it raise errors.
var _holes: Array = []


## `size_scale` shrinks the decal for non-bullet impacts (a knife leaves a
## score mark, not a bullet hole). Applied after place() because that call
## rebuilds the decal's basis from the surface normal.
func spawn_hole(point: Vector3, normal: Vector3, size_scale: float = 1.0) -> void:
	_prune_invalid()
	var hole: BulletHole = BulletHole.new()
	add_child(hole)
	if not hole.expired.is_connected(_on_hole_expired):
		hole.expired.connect(_on_hole_expired)
	hole.place(point, normal)
	if not is_equal_approx(size_scale, 1.0):
		hole.scale = Vector3.ONE * maxf(0.05, size_scale)
	_holes.append(hole)
	# Recycle the oldest decals from the FRONT. Disconnect first so a tween that
	# is still running on a recycled decal cannot emit back into this manager.
	while _holes.size() > MAX_HOLES:
		var oldest = _holes.pop_front()
		if is_instance_valid(oldest):
			if oldest.expired.is_connected(_on_hole_expired):
				oldest.expired.disconnect(_on_hole_expired)
			oldest.queue_free()


## Fired by a decal at the end of its fade, before it frees itself.
func _on_hole_expired(hole) -> void:
	var idx: int = _holes.find(hole)
	if idx >= 0:
		_holes.remove_at(idx)


func _prune_invalid() -> void:
	for i in range(_holes.size() - 1, -1, -1):
		if not is_instance_valid(_holes[i]):
			_holes.remove_at(i)


## Remove every decal immediately (used on scene reset if ever needed).
func clear_all() -> void:
	for h in _holes:
		if is_instance_valid(h):
			if h.expired.is_connected(_on_hole_expired):
				h.expired.disconnect(_on_hole_expired)
			h.queue_free()
	_holes.clear()
