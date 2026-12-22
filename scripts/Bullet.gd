## A live projectile with a fixed ballistic trajectory.
##
## Unlike the old instant raycast, a bullet now travels over time: it has an
## initial muzzle velocity, is pulled down by gravity, and sweeps a short
## segment raycast every physics frame so it can never tunnel through thin
## geometry. On impact it emits a signal carrying the full hit dictionary so
## the weapon can decide what to do (damage a target, spawn a decal, play a
## sound). It is dependency-free: the tracer mesh and material are built in
## code, so no scene file or external asset is required.
class_name Bullet
extends Node3D

## Emitted once on the first surface contact. Payload is the intersect_ray
## result: {"position": Vector3, "normal": Vector3, "collider": Object, ...}.
signal impact(hit: Dictionary)

## Query layer for range geometry, targets and hostiles. Layers in this project:
##   1 = player, 2 = world/range/targets, 4 = shell casings, 8 = hostiles.
## The player (layer 1) and view-model are excluded so bullets never hit the
## shooter. Hostiles sit on their own layer so several of them can share a room
## without shoving each other around — they still stop every player bullet.
const HIT_MASK: int = 2 | 8

## Per-projectile mask. Player weapons keep the default; hostile bullets widen
## it to 1|2 so they can strike the player but still stop on walls.
var hit_mask: int = HIT_MASK

var velocity: Vector3 = Vector3.ZERO
var gravity: float = 9.8
var max_range: float = 200.0
var damage: int = 1

var _traveled: float = 0.0
var _life: float = 0.0
var _max_life: float = 4.0
var _spawn_pos: Vector3 = Vector3.ZERO
var _dead: bool = false

var _tracer: MeshInstance3D
var _tracer_mat: StandardMaterial3D
# Keep the tracer SHORT and offset well ahead of the muzzle. A long bright
# box spawned near the camera crosses the near plane and gets clipped into a
# huge screen-filling triangle — exactly the yellow wedge seen when firing.
const TRACER_LEN: float = 0.28
const TRACER_FORWARD: float = 0.45


func _ready() -> void:
	_build_tracer()


## Initialise the projectile. Called once right after add_child by Weapon.
## `dir` must be normalised; `speed` in m/s; `grav` positive (pulls -Y).
func launch(origin: Vector3, dir: Vector3, speed: float, grav: float,
		range: float, dmg: int) -> void:
	global_position = origin
	_spawn_pos = origin
	velocity = dir.normalized() * speed
	gravity = grav
	max_range = range
	damage = dmg
	# Lifetime long enough to cross the whole room even at pistol velocity.
	_max_life = maxf(2.0, range / maxf(speed, 1.0) + 0.75)


func _build_tracer() -> void:
	_tracer = MeshInstance3D.new()
	_tracer.name = "Tracer"
	var box: BoxMesh = BoxMesh.new()
	# Long on Z, tiny cross-section: looks like a bright streak in flight.
	box.size = Vector3(0.012, 0.012, TRACER_LEN)
	_tracer.mesh = box
	_tracer_mat = StandardMaterial3D.new()
	_tracer_mat.albedo_color = Color(1.0, 0.82, 0.45, 1.0)
	_tracer_mat.emission_enabled = true
	_tracer_mat.emission = Color(1.0, 0.58, 0.16, 1.0)
	_tracer_mat.emission_energy_multiplier = 3.5
	_tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tracer.material_override = _tracer_mat
	add_child(_tracer)
	_update_tracer_orientation()


func _physics_process(delta: float) -> void:
	if _dead:
		return
	_life += delta

	# Semi-implicit Euler integration of a simple ballistic arc.
	velocity.y -= gravity * delta
	var from: Vector3 = global_position
	var to: Vector3 = from + velocity * delta

	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = hit_mask
	var hit: Dictionary = space.intersect_ray(query)

	if not hit.is_empty():
		_dead = true
		global_position = hit.get("position", to)
		# Carry the shooter's damage through to the target (sniper one-shots,
		# shotgun pellets each contribute 1).
		hit["damage"] = damage
		impact.emit(hit)
		queue_free()
		return

	global_position = to
	_traveled = from.distance_to(_spawn_pos) + from.distance_to(to)
	_update_tracer_orientation()

	# Retire bullets that fly out of range or stick around too long.
	if _traveled >= max_range or _life >= _max_life:
		_dead = true
		queue_free()


## Point the tracer's long axis along the velocity and push it forward so the
## whole streak sits safely in front of the camera (never straddles the near
## plane, which would render as a giant clipped triangle on the screen).
func _update_tracer_orientation() -> void:
	if _tracer == null or velocity.length_squared() < 0.0001:
		return
	var v: Vector3 = velocity.normalized()
	var basis: Basis = Basis().looking_at(v, Vector3.UP)
	_tracer.global_transform.basis = basis
	# looking_at makes local -Z the forward axis; offset along world velocity.
	_tracer.global_position = global_position + v * TRACER_FORWARD
