## First-person player controller: WASD movement, mouse look, pointer lock.
## Movement concerns only; all shooting lives in the Weapon child node.
class_name Player
extends CharacterBody3D

## Emitted when the mouse sensitivity is changed at runtime.
signal sensitivity_changed(value: float)
## Emitted once per step based on travelled distance (not per frame).
signal footstep
## Emitted when a ledge vault starts / ends. Audio and hints ride on these so
## the controller never reaches into the sound or HUD layers directly.
signal climb_started
signal climb_finished

const MIN_SENSITIVITY: float = 0.0004
const MAX_SENSITIVITY: float = 0.0100
const SENSITIVITY_STEP: float = 0.0004

## Indoor CQB pacing: 3.4 m/s walk / 5.6 m/s sprint. The old 5.5 / 8.5 made
## every room a sprint and made cover pointless — you crossed the engage band
## before the AI finished its reaction delay.
@export var walk_speed: float = 6.4
@export var run_speed: float = 9.6
@export var jump_velocity: float = 5.0
@export var gravity: float = 18.0
@export var mouse_sensitivity: float = 0.0022

## Traversal tuning. The station's platforms sit ~2 m above the concourse,
## higher than a bare 5 m/s jump can reach; a short mantle closes that gap.
## Step-up keeps low seams and curb-height lips from catching the capsule.
@export var step_height: float = 0.42
@export var mantle_min_height: float = 0.45
@export var mantle_max_height: float = 1.75
@export var mantle_duration: float = 0.36

@onready var _head: Node3D = $Head
@onready var _camera: Camera3D = $Head/Cam

## View-bob component: owns the phase/amplitude math, this controller only
## applies its offset. Position-only by design — the weapon ray is built from
## the camera's basis, so rotating the camera here would bend every shot.
var _headbob: HeadBob
var _cam_base_pos: Vector3 = Vector3.ZERO

## Ledge vault state. The camera only ever moves in local position during a
## climb — its basis stays untouched so weapon rays remain perfectly accurate.
var _mantle_active: bool = false
var _mantle_t: float = 0.0
var _mantle_from: Vector3 = Vector3.ZERO
var _mantle_to: Vector3 = Vector3.ZERO
var _climb_hands: Node3D = null

## Distance walked per footstep. Running covers it faster -> denser steps.
@export var step_distance: float = 2.1

var _pitch: float = 0.0
var _step_accum: float = 0.0

# --- Real recoil --------------------------------------------------------- #
# The mouse-controlled `_pitch`/body yaw is the player's *intended* aim.
# Recoil is a second, additive layer on the head's rotation that climbs while
# firing and eases back once the shooter stops. During a burst the kicks
# outpace recovery so the view climbs — the player must pull the mouse down
# ("压枪") to keep shots on target. When firing stops, the recoil layer decays
# to zero but the lowered intended aim remains: classic recoil-control feel.
var _recoil_pitch: float = 0.0
var _recoil_yaw: float = 0.0
## Fast "snap" layer on top of the slower climb. Each shot now gives a sharp
## one-frame jolt that settles in ~0.1s; sustained fire still climbs via the
## layer above, but individual rounds feel like they hit the shoulder.
var _snap_pitch: float = 0.0
var _snap_yaw: float = 0.0
const SNAP_DECAY: float = 26.0
const MAX_SNAP_PITCH: float = 0.05
const MAX_SNAP_YAW: float = 0.035
var _recoil_recover_timer: float = 0.0
var _recoil_recover_speed: float = 7.0
var _recoil_recover_delay: float = 0.09
## Run-scoped movement multiplier from roguelite perks. Base speeds are captured
## on ready so repeated applications never compound with themselves.
##var _base_walk_speed: float = 3.4
##var _base_run_speed: float = 5.6
var _base_walk_speed: float = 6.4
var _base_run_speed: float = 9.6

var _speed_mult: float = 1.0
# Hard ceilings keep the view inside a realistic recoil cone. Even holding the
# trigger forever can never flip the camera over — real firearms settle into a
# stable climb, they don't rotate the shooter.
const MAX_RECOIL_PITCH: float = 0.23   # ~13.2 deg total climb
const MAX_RECOIL_YAW: float = 0.15     # ~8.6 deg total sway

func _ready() -> void:
	_base_walk_speed = walk_speed
	_base_run_speed = run_speed
	_headbob = HeadBob.new()
	_headbob.name = "HeadBob"
	add_child(_headbob)
	if is_instance_valid(_camera):
		_cam_base_pos = _camera.position
		_build_climb_hands()
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## Applies this run's movement perk multiplier (idempotent).
func set_speed_multiplier(mult: float) -> void:
	_speed_mult = maxf(0.4, mult)
	walk_speed = _base_walk_speed * _speed_mult
	run_speed = _base_run_speed * _speed_mult


## Mouse look goes in _input (not _unhandled_input): the HUD's centered,
## full-screen UI Controls would otherwise consume MouseMotion before this
## node ever sees it, making the view feel completely dead.
func _input(event: InputEvent) -> void:
	# --- Mouse look ---
	if is_instance_valid(_head) and event is InputEventMouseMotion \
			and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var motion: InputEventMouseMotion = event as InputEventMouseMotion
		# Godot's forward is -Z. Moving the mouse right should turn right,
		# which is a NEGATIVE rotation around Y (right-hand rule).
		rotate_y(-motion.relative.x * mouse_sensitivity)
		_pitch = clampf(_pitch - motion.relative.y * mouse_sensitivity,
				deg_to_rad(-89.0), deg_to_rad(89.0))
		_apply_view_rotation()

	# Click the viewport to recapture the cursor (e.g. after alt-tab). The
	# pause menu owns ESC now, so we never touch ui_cancel here — otherwise
	# ESC would both open the menu and release the cursor.
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT \
			and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED \
			and EventBus.modal_ui_count == 0:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

	# --- Sensitivity adjustment ---
	if event.is_action_pressed("sens_up"):
		adjust_sensitivity(SENSITIVITY_STEP)
	elif event.is_action_pressed("sens_down"):
		adjust_sensitivity(-SENSITIVITY_STEP)


func _process(delta: float) -> void:
	if _recoil_recover_timer > 0.0:
		_recoil_recover_timer -= delta
	var active: bool = absf(_recoil_pitch) > 0.00001 \
			or absf(_recoil_yaw) > 0.00001 \
			or absf(_snap_pitch) > 0.00001 \
			or absf(_snap_yaw) > 0.00001
	if active:
		# Recovery now runs CONTINUOUSLY (not only after a delay). During a
		# burst the per-shot kicks still outpace it so the view climbs, but a
		# permanent counter-force guarantees the cone can never run away.
		var decay: float = exp(-_recoil_recover_speed * delta)
		_recoil_pitch *= decay
		_recoil_yaw *= decay
		# The snap layer bleeds off much faster so each round feels distinct.
		var snap_decay: float = exp(-SNAP_DECAY * delta)
		_snap_pitch *= snap_decay
		_snap_yaw *= snap_decay
		if absf(_snap_pitch) < 0.00001:
			_snap_pitch = 0.0
		if absf(_snap_yaw) < 0.00001:
			_snap_yaw = 0.0
		_apply_view_rotation()
	_apply_headbob(delta)


## Feeds real horizontal travel to the bob component and applies its offset to
## the camera's LOCAL position. Never touches rotation — the weapon's raycast
## reads the camera basis, so a rocking camera would bend every shot.
func _apply_headbob(delta: float) -> void:
	if _headbob == null or not is_instance_valid(_camera):
		return
	var planar: float = Vector2(velocity.x, velocity.z).length()
	var moving: bool = is_on_floor() and planar > 0.2
	# 0 at a walk, 1 at a full sprint. Slower (modifier-penalised) movement
	# clamps to the gentle walk bob rather than under-flowing the lerp.
	var pace: float = clampf((planar - walk_speed)
			/ maxf(run_speed - walk_speed, 0.01), 0.0, 1.0)
	_headbob.advance(delta, planar * delta, moving, pace)
	var offset: Vector3 = _headbob.offset
	if _mantle_active:
		# Dip then rise: the classic first-person vault. Position-only keeps
		# the aim ray stable while the hands do the visible work.
		var arc: float = sin(PI * clampf(_mantle_t, 0.0, 1.0))
		offset += Vector3(0.0, -0.13 * arc, 0.05 * arc)
	_camera.position = _cam_base_pos + offset


func _apply_view_rotation() -> void:
	if not is_instance_valid(_head):
		return
	_head.rotation.x = _pitch + _recoil_pitch + _snap_pitch
	_head.rotation.y = _recoil_yaw + _snap_yaw


## Called by Weapon on every shot. `pitch_kick` is positive (view climbs up),
## `yaw_kick` is the horizontal sway. The recovery profile is set per weapon.
func add_recoil(pitch_kick: float, yaw_kick: float) -> void:
	# Clamp to a fixed cone: no matter how long the trigger is held, the view
	# settles at a bounded climb instead of rotating past vertical.
	_recoil_pitch = clampf(_recoil_pitch + pitch_kick, -MAX_RECOIL_PITCH, MAX_RECOIL_PITCH)
	_recoil_yaw = clampf(_recoil_yaw + yaw_kick, -MAX_RECOIL_YAW, MAX_RECOIL_YAW)
	# Snap is additive for the first ~0.1 s, then bleeds away on its own.
	# Clamped separately so even a pistol round cannot whip the view around.
	_snap_pitch = clampf(_snap_pitch + pitch_kick * 0.55, -MAX_SNAP_PITCH, MAX_SNAP_PITCH)
	_snap_yaw = clampf(_snap_yaw + yaw_kick * 0.55, -MAX_SNAP_YAW, MAX_SNAP_YAW)
	_recoil_recover_timer = _recoil_recover_delay
	_apply_view_rotation()


## Configure how fast this weapon's recoil settles after the trigger is let go.
func set_recoil_profile(recover_speed: float, recover_delay: float) -> void:
	_recoil_recover_speed = recover_speed
	_recoil_recover_delay = recover_delay


## True while a recent shot is still holding the recoil layer up.
func is_recoil_active() -> bool:
	return _recoil_recover_timer > 0.0 or absf(_recoil_pitch) > 0.0005 \
			or absf(_snap_pitch) > 0.0005


func _physics_process(delta: float) -> void:
	# A vault is a short scripted traversal: ignore gravity and input until it
	# finishes so the capsule cannot be shoved back off the ledge mid-climb.
	if _mantle_active:
		_advance_mantle(delta)
		return
	if not is_on_floor():
		velocity.y -= gravity * delta
	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	# Input.get_vector(neg_x, pos_x, neg_y, pos_y): we pass forward as the
	# NEGATIVE Y argument so that W -> -1 -> local -Z, which is Godot's
	# forward axis. (Previous order mapped W to +Z = backwards.)
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var speed: float = run_speed if Input.is_key_pressed(KEY_SHIFT) else walk_speed
	var direction: Vector3 = (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	_try_step_up(direction)
	move_and_slide()
	# Jumping into a platform edge converts into a vault instead of a dead stop.
	# Only checked airborne: standing against a wall must never auto-climb.
	if not is_on_floor() and velocity.y < 1.5:
		_try_mantle(direction)

	# Footsteps accumulate actual horizontal travel, so they stay in sync with
	# movement speed and stay silent when standing still or purely falling.
	var planar_speed: float = Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and planar_speed > 0.5:
		_step_accum += planar_speed * delta
		if _step_accum >= step_distance:
			_step_accum -= step_distance
			footstep.emit()
	else:
		_step_accum = 0.0


## Two low-poly gloves live on the camera and stay hidden outside a vault.
## They are meshes only: no physics, no ray targets, no aim disturbance.
func _build_climb_hands() -> void:
	var rig: Node3D = Node3D.new()
	rig.name = "ClimbHands"
	rig.visible = false
	_camera.add_child(rig)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.13, 0.15, 1.0)
	mat.roughness = 0.85
	for i: int in 2:
		var side: float = -1.0 if i == 0 else 1.0
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3(0.13, 0.26, 0.18)
		var hand: MeshInstance3D = MeshInstance3D.new()
		hand.name = "Hand%d" % i
		hand.mesh = box
		hand.material_override = mat
		hand.position = Vector3(0.34 * side, -0.62, -0.52)
		hand.rotation.z = -0.35 * side
		rig.add_child(hand)
	_climb_hands = rig


func _animate_climb_hands(t: float) -> void:
	if _climb_hands == null:
		return
	var reach: float = sin(PI * clampf(t, 0.0, 1.0))
	for i: int in _climb_hands.get_child_count():
		var hand: MeshInstance3D = _climb_hands.get_child(i) as MeshInstance3D
		if hand == null:
			continue
		var side: float = -1.0 if i == 0 else 1.0
		hand.position = Vector3(0.34 * side - 0.07 * side * reach,
				-0.62 + 0.50 * reach, -0.52 + 0.14 * reach)
		hand.rotation.z = -0.35 * side + 0.25 * side * reach


## Curbs and floor-tile lips below half a metre are stepped over instead of
## stopping the capsule dead. A short forward probe plus a downward probe
## makes sure we only climb onto a real walkable surface, never a wall face.
func _try_step_up(direction: Vector3) -> void:
	if not is_on_floor() or direction.length_squared() < 0.01:
		return
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var forward: Vector3 = direction.normalized()
	# Probe at ankle height: a 2 cm lip between two floor slabs lives entirely
	# below a chest-height ray and would otherwise stop the capsule dead.
	var from: Vector3 = global_position + Vector3(0.0, 0.06, 0.0)
	var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			from, from + forward * 0.55, 2)
	var wall: Dictionary = space.intersect_ray(q)
	if wall.is_empty():
		return
	var wall_pos: Vector3 = wall["position"]
	if wall_pos.y - global_position.y > step_height:
		return
	var down_from: Vector3 = wall_pos + forward * 0.22 \
			+ Vector3(0.0, step_height + 0.25, 0.0)
	var q2: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			down_from, down_from + Vector3(0.0, -(step_height + 0.65), 0.0), 2)
	var hit: Dictionary = space.intersect_ray(q2)
	if hit.is_empty():
		return
	var rise: float = (hit["position"] as Vector3).y - global_position.y
	if rise > -0.02 and rise <= step_height:
		global_position.y = maxf(global_position.y,
				(hit["position"] as Vector3).y + 0.03)


## Convert a jump that hits a ledge into a smooth vault. Checks the landing
## surface and headroom before committing, so you cannot phase into a wall or
## climb into a low ceiling.
func _try_mantle(direction: Vector3) -> bool:
	if _mantle_active or direction.length_squared() < 0.01:
		return false
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var forward: Vector3 = direction.normalized()
	var from: Vector3 = global_position + Vector3(0.0, 0.55, 0.0)
	var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			from, from + forward * 0.75, 2)
	var wall: Dictionary = space.intersect_ray(q)
	if wall.is_empty():
		return false
	var wall_pos: Vector3 = wall["position"]
	var drop_from: Vector3 = wall_pos + forward * 0.60 \
			+ Vector3(0.0, mantle_max_height + 0.30, 0.0)
	var q2: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			drop_from, drop_from + Vector3(0.0, -(mantle_max_height + 1.40), 0.0), 2)
	var landing: Dictionary = space.intersect_ray(q2)
	if landing.is_empty():
		return false
	var top: float = (landing["position"] as Vector3).y
	var rise: float = top - global_position.y
	if rise < mantle_min_height or rise > mantle_max_height:
		return false
	var head_from: Vector3 = Vector3(drop_from.x, top + 0.12, drop_from.z)
	var q3: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			head_from, head_from + Vector3(0.0, 1.85, 0.0), 2)
	if not space.intersect_ray(q3).is_empty():
		return false
	_mantle_from = global_position
	_mantle_to = Vector3(drop_from.x, top + 0.04, drop_from.z)
	_mantle_t = 0.0
	_mantle_active = true
	if _climb_hands != null:
		_climb_hands.visible = true
	climb_started.emit()
	return true


func _advance_mantle(delta: float) -> void:
	_mantle_t += delta / maxf(mantle_duration, 0.05)
	var t: float = clampf(_mantle_t, 0.0, 1.0)
	var eased: float = t * t * (3.0 - 2.0 * t)
	global_position = _mantle_from.lerp(_mantle_to, eased)
	global_position.y += sin(PI * t) * 0.12
	velocity = Vector3.ZERO
	_animate_climb_hands(t)
	if t >= 1.0:
		_mantle_active = false
		if _climb_hands != null:
			_climb_hands.visible = false
		climb_finished.emit()


## Adjust mouse sensitivity by a relative amount, clamped to a sane range.
func adjust_sensitivity(delta: float) -> void:
	mouse_sensitivity = clampf(mouse_sensitivity + delta, MIN_SENSITIVITY, MAX_SENSITIVITY)
	sensitivity_changed.emit(mouse_sensitivity)


## Camera accessor for the weapon's raycasts and muzzle effects.
func get_camera() -> Camera3D:
	return _camera
