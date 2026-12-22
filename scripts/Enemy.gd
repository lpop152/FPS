## Hostile sentinel with a four-state alert machine (P8) and cover tactics (P10).
##
## Before P8 the sentinel was a turret with legs: it patrolled, and the instant
## a raycast touched the player it walked straight at him and fired on a fixed
## cadence. That reads as "the target shoots back", never as "someone is hunting
## you" — because the hostile never *searched*, never reacted to sound, never
## moved once it had you, and could be killed while standing perfectly still.
##
##   IDLE    — patrol a small radius around the spawn anchor.
##   SUSPECT — heard something. Walks to the noise, then scans around for a bit.
##   SEARCH  — lost sight of you. Sweeps several points around your last known
##             position before giving up and drifting home.
##   COMBAT  — has eyes on you: keeps a preferred distance, strafes, fires in
##             bursts, and — since P10 — breaks off to a prop and fights from
##             behind it when it is wounded or has traded enough rounds.
##
## Cover is the part that changes the fight most. `RoomGenerator.cover_spots`
## lists every legal stand point beside a solid prop. A hostile scores them by
## distance, by whether the prop actually sits between it and the player, and by
## whether the player can still see the crouched body. Low props are fought from
## a crouch (stand up to shoot), tall props from a sidestep (slide out to
## shoot). Either way the rhythm is hide → peek → fire → hide, which gives the
## player a window to push or flank instead of a fixed duel.
##
## The body is built from boxes on a small joint hierarchy (hips → torso → head
## and shoulders, hips → thighs → shins) and animated procedurally: walk/run
## cycle driven by real speed, an aim pose, recoil, a flinch on impact, and a
## fall-over death. No imported rig, no animation player — the whole thing is
## about 120 lines of transforms in _animate_body().
##
## Hostiles live on collision layer 8 (not 2 like the world). Several of them can
## therefore share a room without shoving each other into the geometry, while
## still stopping every player bullet — see Bullet.HIT_MASK.
class_name Enemy
extends CharacterBody3D

## Audio cues. Carried as typed signals so the sentinel never reaches into the
## sound bus itself — RaidLevel owns the wiring, AudioManager owns playback.
## World position rides along so the listener can play these in 3D.
signal fired(world_position: Vector3)
signal wounded(world_position: Vector3, headshot: bool)
signal alerted(world_position: Vector3)
signal died_at(world_position: Vector3)
## Magazine ran dry and a fresh one is going in. Fired at the *start* of the
## pause so the reload sound lands right after the last shot, not after it.
signal reloading(world_position: Vector3)

enum State { IDLE, SUSPECT, SEARCH, COMBAT }

@export var enemy_id: StringName = &"sentinel_01"
## 100 HP, matching the player's pool (see Combat). Weapon damage in
## Weapon._slot_config is tuned against this: AR 24 (5 body / 3 head), AK 30
## (4 / 2), Deagle 55 (2 / 1), M24 85 (2 / 1), shotgun 13 per pellet.
@export var max_health: int = Combat.ENEMY_MAX_HEALTH
## 16 body / 32 head against a 100 HP operator: six clean body hits, four head
## hits, before armour soaks its share.
@export var damage: int = Combat.ENEMY_DAMAGE
@export var sight_range: float = 22.0
## Horizontal field of view, total degrees. The old check was omni-directional:
## a hostile facing a wall still noticed a player behind it, which made every
## room lethal on entry and made approach angles meaningless. 140 is wide
## enough that walking into a room head-on is a mistake, narrow enough that a
## flank is worth taking.
@export var fov_degrees: float = 140.0
## Inside this radius the hostile notices you regardless of facing — breathing
## down its neck should not be invisible just because its back is turned.
@export var awareness_radius: float = 2.6
## Deployment grace: for the first moments of a raid no hostile can see you.
## Without it a layout can spawn the player in the doorway of a guarded room,
## which reads as "killed on load" rather than as a fight.
@export var spawn_grace: float = 1.6
@export var bullet_speed: float = 90.0
@export var patrol_speed: float = 2.2
@export var chase_speed: float = 3.6

## --- Perception ---------------------------------------------------------- #
const NAV_INTERVAL: float = 0.25
const SENSE_INTERVAL: float = 0.12
const PATROL_RADIUS: float = 4.0
## 二层驻点（多层导航 1.2.0）：在 y>=1.5 的平台/走道上生成时，nav 层与地面不连通。
## 该层敌人只在驻点附近小范围走动（不追到层边沿想下楼）、不找地面掩体、不倒退/侧移
## 下平台边沿；对异层玩家以本层 nav 最近可达点为界（UPPER_LEASH）。
const UPPER_LAYER_Y: float = 1.5
const UPPER_PATROL_RADIUS: float = 1.0
const UPPER_LEASH: float = 4.5
## How long the hostile keeps shooting at a position it can no longer see
## before switching from "pursue" to "search".
const LOST_PATIENCE: float = 3.0
## Longest it will spend walking toward a noise before drifting home.
const SUSPECT_PATIENCE: float = 9.0
## Scanning time once it reaches the noise, so walking into a room after a
## gunshot is genuinely dangerous instead of a free peek.
const LOOK_AROUND: float = 2.4
const SEARCH_DURATION: float = 8.0
const SEARCH_POINTS: int = 3

## --- Combat -------------------------------------------------------------- #
## Preferred stand-off distance. Close enough to be threatening, far enough that
## a knife rush is a commitment rather than a free kill.
const PREFERRED_RANGE: float = 7.0
## Dead zone around PREFERRED_RANGE where it strafes instead of closing.
const ENGAGE_BAND: float = 2.5
const STRAFE_SPEED: float = 2.4
## First-contact delay before the first shot. This is the player's window to
## break line of sight or return fire — without it a hostile that rounds a
## corner feels like an instant-death trap.
const REACTION_MIN: float = 0.50
const REACTION_MAX: float = 0.90
## Burst, then a long pause. The pause is what makes repositioning possible;
## the burst is what makes standing in the open costly.
const BURST_SIZE: int = 2
const BURST_GAP: float = 0.16
const BURST_RECOVER_MIN: float = 2.4
const BURST_RECOVER_MAX: float = 3.4
## A box holds six bursts. Small enough that a normal firefight actually
## reaches a reload (the player gets to hear it and push), large enough that
## the sentinel is not constantly clicking. Reserve is intentionally unlimited:
## running a hostile permanently dry would turn a fight into target practice.
const MAG_SIZE: int = 12
## Time to swap a magazine. Holds fire but never holds movement — reloading
## behind a prop is exactly the window a player should be able to exploit.
const RELOAD_TIME: float = 2.1
## Being shot interrupts the current burst and briefly staggers the legs.
const STAGGER_TIME: float = 0.2
## Soft separation so two hostiles never occupy the same square metre.
const SEPARATION_RADIUS: float = 1.7

## --- Cover --------------------------------------------------------------- #
## Furthest a hostile will run to reach a prop. Beyond this it fights where it
## stands — otherwise a wounded sentinel spends the whole fight jogging.
const COVER_RANGE: float = 9.0
const COVER_MIN_DIST: float = 1.4
## Charged closer than this and the prop becomes a coffin: break out instead.
const COVER_BREAK_DIST: float = 3.4
const COVER_HOLD_MIN: float = 5.5
const COVER_HOLD_MAX: float = 9.0
const COVER_HIDE_MIN: float = 1.15
const COVER_HIDE_MAX: float = 2.1
const COVER_PEEK_MIN: float = 1.0
const COVER_PEEK_MAX: float = 1.7
## Sliding in and out of a tall spot is a sidestep, not a sprint.
const COVER_SLIDE_SPEED: float = 2.35
## Safety valve: a cover goal that cannot be reached (navmesh island, prop that
## appeared mid-path) must not lock the AI in travel forever.
const COVER_TRAVEL_TIMEOUT: float = 6.0

## --- Rig ----------------------------------------------------------------- #
## Hip joint height when standing. Everything else hangs off this.
const HIP_Y: float = 0.88
## How far the hips drop in a full crouch. With 0.84 m of leg this is a deep
## squat: the knees fold to 1.9 rad and the two segments still reach the floor.
const CROUCH_DROP: float = 0.40
const STAND_HEIGHT: float = 1.80
const CROUCH_HEIGHT: float = 1.30
const GUN_POS: Vector3 = Vector3(0.02, -0.50, -0.02)

var _state: int = State.IDLE
var _nav: NavigationAgent3D
var _nav_region: NavigationRegion3D
var _home: Vector3 = Vector3.ZERO
## 生成在二层（y>=1.5）时为 true：见 UPPER_* 常量说明。
var _upper: bool = false
var _patrol_point: Vector3 = Vector3.ZERO
var _last_seen: Vector3 = Vector3.ZERO
var _noise_point: Vector3 = Vector3.ZERO
var _search_points: Array[Vector3] = []
var _search_index: int = 0
var _search_timer: float = 0.0
var _suspect_timer: float = 0.0
var _look_timer: float = 0.0
var _scan_phase: float = 0.0
var _scan_base: float = 0.0

var _sense_sees: bool = false
var _lost_timer: float = 0.0
var _nav_timer: float = 0.0
var _sense_timer: float = 0.0
var _patrol_timer: float = 0.0

var _aim_delay: float = 0.0
var _burst_left: int = BURST_SIZE
var _shot_timer: float = 0.0
var _recover_timer: float = 0.0
var _mag_rounds: int = MAG_SIZE
## Counts down the magazine swap; > 0 means the muzzle is busy. Advanced in
## _physics_process, not in _try_fire, so a reload also finishes while the
## hostile is behind cover or searching.
var _reload_timer: float = 0.0
## 0..1 bell curve used to dip the rifle mid-swap.
var _reload_pose: float = 0.0
var _stagger_timer: float = 0.0
var _strafe_dir: float = 1.0
var _strafe_timer: float = 0.0
var _flip_guard: float = 0.0
## Counts down the deployment grace; negative means perception is live.
var _grace_timer: float = 0.0

## --- Cover state --------------------------------------------------------- #
var _cover: Array = []
var _cover_goal: Dictionary = {}
var _cover_spot: Dictionary = {}
var _cover_travel_t: float = 0.0
var _cover_hold: float = 0.0
var _cover_hidden_t: float = 0.0
var _cover_peek_t: float = 0.0
var _cover_cooldown: float = 0.0
var _cover_peeked: bool = false
## Set when a round lands: the next combat tick looks for cover regardless of
## the random roll, so being shot visibly changes what the hostile does.
var _wants_cover: bool = false

## --- Animation state ----------------------------------------------------- #
var _rig: Node3D
var _hips: Node3D
var _torso: Node3D
var _head: Node3D
var _shoulder_l: Node3D
var _shoulder_r: Node3D
var _hip_l: Node3D
var _hip_r: Node3D
var _knee_l: Node3D
var _knee_r: Node3D
var _gun: Node3D
var _walk_phase: float = 0.0
var _breathe: float = 0.0
var _move_blend: float = 0.0
var _aim_blend: float = 0.0
var _crouch_blend: float = 0.0
var _crouch_target: float = 0.0
var _recoil: float = 0.0
var _flinch: float = 0.0
var _dead_t: float = 0.0

var _health: HealthComponent
var _player: Node3D
var _eyes: Node3D
var _col: CollisionShape3D
var _capsule: CapsuleShape3D
var _dead: bool = false
var _muzzle_flash: MeshInstance3D
## Shared armor material: tinting it flashes the whole silhouette at once.
var _armor_mat: StandardMaterial3D
## Visor glow doubles as the alert readout at a distance: green idle, amber
## suspicious, red engaged. The billboard glyph above the head spells it out.
var _accent_mat: StandardMaterial3D
var _icon: Label3D
## Billboarded integrity strip above the head so damage is visible, not guessed.
var _hp_bar: Node3D
var _hp_fill: MeshInstance3D
var _hp_fill_mat: StandardMaterial3D


func setup(target: Node3D, sight_multiplier: float = 1.0,
		nav_region: NavigationRegion3D = null,
		cover_spots: Array = []) -> void:
	_player = target
	sight_range *= maxf(0.1, sight_multiplier)
	_nav_region = nav_region
	_cover = cover_spots
	_home = global_position
	_patrol_point = _home
	_upper = global_position.y >= UPPER_LAYER_Y


func _ready() -> void:
	collision_layer = 8
	# Only collide with the world (2) and the player's floor — never with other
	# hostiles, which is what lets three of them share a doorway.
	collision_mask = 2
	add_to_group(&"hostiles")
	_health = HealthComponent.new()
	_health.name = "Health"
	_health.max_health = max_health
	add_child(_health)
	_health.died.connect(_on_died)
	_build_body()
	_nav = NavigationAgent3D.new()
	_nav.name = "NavAgent"
	_nav.path_desired_distance = 0.35
	_nav.target_desired_distance = 0.55
	_nav.avoidance_enabled = false  # separation is applied manually below
	add_child(_nav)
	_burst_left = BURST_SIZE
	_mag_rounds = MAG_SIZE
	_strafe_timer = randf_range(0.4, 1.4)
	_cover_cooldown = randf_range(0.6, 1.8)
	_grace_timer = spawn_grace
	EventBus.noise_emitted.connect(_on_noise)
	_update_alert_cues()


func _exit_tree() -> void:
	if EventBus.noise_emitted.is_connected(_on_noise):
		EventBus.noise_emitted.disconnect(_on_noise)


func take_hit(amount: int = 1, headshot: bool = false) -> void:
	if _dead:
		return
	_health.take_damage(amount)
	_flash_hit(headshot)
	_update_health_bar()
	wounded.emit(global_position, headshot)
	# Being shot tells the hostile exactly where the shot came from. It never
	# snaps to combat instantly — there is still a short reaction window — but
	# it stops pretending it did not notice.
	_last_seen = _player.global_position if _player != null else global_position
	_lost_timer = 0.0
	if _state != State.COMBAT:
		_enter_combat(0.25)
	elif randf() < 0.45 and _flip_guard <= 0.0:
		_flip_strafe()
	_stagger_timer = STAGGER_TIME
	_flinch = 1.0
	# The round knocks the muzzle off target: whatever burst was running is cut.
	_recover_timer = maxf(_recover_timer, 0.35)
	# Return fire is the strongest argument for finding a wall to stand behind.
	_wants_cover = true


## World-space line above which a hit counts as a headshot. Weapon reads this
## through duck typing so the hit test stays actor-agnostic. Drops with the
## crouch, so a hostile folded behind a barrier cannot be headshot through the
## empty air above it.
func head_height() -> float:
	return lerpf(Combat.ENEMY_HEAD_HEIGHT, 1.14, _crouch_blend)


## True while this hostile is alive and actively fighting the player. RaidLevel
## uses it to hold the perk draft until the firefight is actually over (T4).
func is_engaged() -> bool:
	return not _dead and _state == State.COMBAT


## Red emissive pulse on impact. A headshot flashes white-hot and longer so the
## hit that did double damage is unmistakable.
func _flash_hit(headshot: bool = false) -> void:
	if _armor_mat == null:
		return
	_armor_mat.emission_enabled = true
	_armor_mat.emission = Color(1.0, 0.92, 0.70) if headshot else Color(1.0, 0.20, 0.12)
	_armor_mat.emission_energy_multiplier = 2.6 if headshot else 1.5
	var tween: Tween = create_tween()
	tween.tween_property(_armor_mat, "emission_energy_multiplier", 0.0,
			0.28 if headshot else 0.16)


func _physics_process(delta: float) -> void:
	if _dead:
		_animate_death(delta)
		return
	if _player == null:
		return
	_sense_timer -= delta
	_nav_timer -= delta
	_patrol_timer -= delta
	_strafe_timer -= delta
	_flip_guard -= delta
	_stagger_timer -= delta
	_grace_timer -= delta
	_cover_cooldown -= delta
	# A magazine swap is a world timer, not a firing timer: it must finish even
	# while the hostile is running to cover or searching after losing sight.
	if _reload_timer > 0.0:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			_reload_timer = 0.0
			_mag_rounds = MAG_SIZE
	_crouch_target = 0.0

	# Vision is sampled at a fixed rate — cheaper than a raycast every frame.
	if _sense_timer <= 0.0:
		_sense_timer = SENSE_INTERVAL
		_sense_sees = _can_see_player()
		if _sense_sees:
			_last_seen = _player.global_position
			_lost_timer = 0.0
			if _state != State.COMBAT:
				_enter_combat()
		else:
			_lost_timer += SENSE_INTERVAL

	match _state:
		State.IDLE:
			_tick_idle()
		State.SUSPECT:
			_tick_suspect(delta)
		State.SEARCH:
			_tick_search(delta)
		State.COMBAT:
			_tick_combat(delta)

	_animate_body(delta)


# --- States --------------------------------------------------------------- #
func _tick_idle() -> void:
	if _patrol_timer <= 0.0 or global_position.distance_to(_patrol_point) < 0.9:
		_patrol_timer = randf_range(2.5, 5.0)
		# 二层驻点：只在本层驻点附近小幅走动（PATROL_RADIUS 4m 的随机点多半不在本层 nav 上）。
		var rad: float = UPPER_PATROL_RADIUS if _upper else PATROL_RADIUS
		_patrol_point = _home + Vector3(
				randf_range(-rad, rad), 0.0,
				randf_range(-rad, rad))
	_navigate_to(_patrol_point, patrol_speed)


func _tick_suspect(delta: float) -> void:
	_suspect_timer -= delta
	# Scanning at the noise source: stand still and sweep the muzzle across the
	# room. This is the moment a player hiding in the corner gets spotted.
	if _look_timer > 0.0:
		_look_timer -= delta
		_scan_phase += delta * 2.6
		global_rotation.y = _scan_base + sin(_scan_phase) * 1.0
		_stop()
		if _look_timer <= 0.0:
			_return_home()
		return
	if _suspect_timer <= 0.0:
		_return_home()
		return
	var flat: Vector3 = _noise_point - global_position
	flat.y = 0.0
	if flat.length() < 1.4:
		_look_timer = LOOK_AROUND
		_scan_base = global_rotation.y
		_scan_phase = 0.0
		return
	_navigate_to(_noise_point, patrol_speed * 1.45)


func _tick_search(delta: float) -> void:
	_search_timer -= delta
	if _search_timer <= 0.0:
		_return_home()
		return
	if _search_points.is_empty():
		_build_search_points()
		_search_index = 0
	var target: Vector3 = _search_points[_search_index]
	var flat: Vector3 = target - global_position
	flat.y = 0.0
	if flat.length() < 1.2:
		_search_index += 1
		if _search_index >= _search_points.size():
			# Keep sweeping if there is time left; the pattern refreshes around
			# the last known position instead of wandering off.
			_build_search_points()
			_search_index = 0
		_look_timer = 0.0
		return
	_navigate_to(target, chase_speed * 0.8)


func _tick_combat(delta: float) -> void:
	var to_player: Vector3 = _player.global_position - global_position
	to_player.y = 0.0
	var dist: float = to_player.length()
	_aim_delay -= delta

	# --- 1. Decide to break off and fight from a prop --------------------- #
	# 二层层驻点不去抢地面上的掩体点（_cover 全是地面掩体，异层不可达）。
	if not _upper and _cover_spot.is_empty() and _cover_goal.is_empty() and _sense_sees \
			and _cover_cooldown <= 0.0 and _should_take_cover(dist):
		_seek_cover()

	# --- 2. Travelling to cover ------------------------------------------ #
	if not _cover_goal.is_empty():
		if _advance_to_cover(delta):
			return  # still running; no shooting while repositioning
		_face(to_player)
		_try_fire(delta)
		return

	# --- 3. Fighting from cover ------------------------------------------ #
	if not _cover_spot.is_empty():
		_tick_cover(delta, dist, to_player)
		return

	# --- 4. Open-ground combat (unchanged from P8) ----------------------- #
	if not _sense_sees:
		if _lost_timer >= LOST_PATIENCE:
			_enter_search()
			return
		_navigate_to(_last_seen, chase_speed * 0.95)
		return

	_move_in_combat(dist, to_player)
	# Movement helpers steer the body; the muzzle must always stay on the
	# player regardless of which way the legs are going.
	_face(to_player)
	_try_fire(delta)


func _move_in_combat(dist: float, to_player: Vector3) -> void:
	var slow: float = 0.35 if _stagger_timer > 0.0 else 1.0
	# 二层层驻点：窄走道上不用自由倒退/侧移（会走下平台边沿）；始终沿本层 nav 走位，
	# 异层目标由 nav 自动止于本层最近可达点，再受 UPPER_LEASH 约束。
	if _upper:
		_navigate_to(_player.global_position, chase_speed * slow)
		return
	if dist > PREFERRED_RANGE + ENGAGE_BAND:
		# Closing distance has to go through doorways, so use the navmesh.
		_navigate_to(_player.global_position, chase_speed * slow)
		return
	if dist < PREFERRED_RANGE - ENGAGE_BAND:
		# Backing straight off only needs a direction, and a nav path would
		# fight the retreat when a wall is right behind.
		var back: Vector3 = -to_player.normalized()
		_steer(back, patrol_speed * 1.15 * slow)
		return
	if _strafe_timer <= 0.0:
		_strafe_timer = randf_range(0.9, 1.9)
		_strafe_dir = 1.0 if randf() < 0.5 else -1.0
	var side: Vector3 = Vector3(-to_player.z, 0.0, to_player.x).normalized() * _strafe_dir
	_steer(side, STRAFE_SPEED * slow)
	# Walking into a doorframe or wall: pick the other direction instead of
	# grinding against it until the timer runs out.
	if is_on_wall() and _flip_guard <= 0.0:
		_flip_strafe()


# --- Cover ---------------------------------------------------------------- #
## Wounded hostiles always look for a wall; healthy ones do it now and then, so
## the fight keeps changing shape without turning into a game of hide-and-seek.
func _should_take_cover(dist: float) -> bool:
	if _cover.is_empty() or dist < 3.0 or _stagger_timer > 0.0:
		return false
	if _wants_cover:
		return true
	var ratio: float = float(_health.current) / float(maxi(1, max_health))
	if ratio < 0.55:
		return true
	return randf() < 0.3


func _seek_cover() -> void:
	_wants_cover = false
	var spot: Dictionary = _pick_cover()
	if spot.is_empty():
		_cover_cooldown = randf_range(1.6, 3.0)
		return
	_cover_goal = spot
	_cover_travel_t = COVER_TRAVEL_TIMEOUT
	_cover_cooldown = randf_range(7.0, 10.0)
	# Force an immediate repath: the agent may still be following the old goal.
	_nav_timer = 0.0


## Scores every registered spot. Geometric filters first (cheap), raycast last
## and only for the best handful — a raid has 100+ spots and this runs on up to
## four hostiles.
func _pick_cover() -> Dictionary:
	var taken: Array[Vector3] = []
	for other: Node in get_tree().get_nodes_in_group(&"hostiles"):
		if other == self or not is_instance_valid(other):
			continue
		var foe: Enemy = other as Enemy
		if foe == null:
			continue
		if not foe._cover_spot.is_empty():
			var taken_pos: Vector3 = foe._cover_spot["pos"]
			taken.append(taken_pos)
		elif not foe._cover_goal.is_empty():
			var goal_pos: Vector3 = foe._cover_goal["pos"]
			taken.append(goal_pos)

	var scored: Array[Dictionary] = []
	for spot: Dictionary in _cover:
		var pos: Vector3 = spot["pos"]
		var out: Vector3 = spot["out"]
		var to_p: Vector3 = _player.global_position - pos
		to_p.y = 0.0
		var d_player: float = to_p.length()
		if d_player < 2.2 or d_player > 18.0:
			continue
		# The player has to be on the far side of the prop, otherwise the
		# "cover" is a wall the hostile is standing beside for no reason.
		if to_p.normalized().dot(out) > -0.25:
			continue
		var d_self: float = pos.distance_to(global_position)
		if d_self < COVER_MIN_DIST or d_self > COVER_RANGE:
			continue
		var occupied: bool = false
		for t: Vector3 in taken:
			if t.distance_to(pos) < 1.5:
				occupied = true
				break
		if occupied:
			continue
		var score: float = 2.4 - absf(d_self - 3.0) * 0.55 + minf(d_player, 10.0) * 0.08
		if bool(spot["tall"]):
			score += 0.6
		if not _prop_between(pos, float(spot["top"])):
			continue
		scored.append({"spot": spot, "score": score})

	if scored.is_empty():
		return {}
	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) > float(b["score"]))
	return scored[0]["spot"]


## True when the player cannot see the body the hostile would present at this
## spot. Crouched behind a low barrier the silhouette is ~0.8 m; behind a tall
## prop the whole point is that nothing shows.
func _prop_between(pos: Vector3, top: float) -> bool:
	if _player == null:
		return false
	var height: float = 1.15 if top >= 1.5 else 1.10
	var from: Vector3 = _player.global_position + Vector3(0, 1.45, 0)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			from, pos + Vector3(0, height, 0))
	query.collision_mask = 2
	query.exclude = [self]
	return not get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## Runs to the chosen spot. Returns true while still travelling.
func _advance_to_cover(delta: float) -> bool:
	_cover_travel_t -= delta
	var pos: Vector3 = _cover_goal["pos"]
	var flat: Vector3 = pos - global_position
	flat.y = 0.0
	# The navmesh is cut 2 m wide around props, so the agent can finish a metre
	# short of the prop face. Take over with direct steering from there — the
	# last stretch never crosses a doorway.
	if flat.length() <= 1.45:
		_cover_spot = _cover_goal
		_cover_goal = {}
		_cover_peeked = false
		_cover_hidden_t = randf_range(COVER_HIDE_MIN, COVER_HIDE_MAX)
		_cover_hold = randf_range(COVER_HOLD_MIN, COVER_HOLD_MAX)
		_stop()
		return false
	if _cover_travel_t <= 0.0:
		# Unreachable: give up quietly rather than grinding against a wall.
		_cover_goal = {}
		_cover_cooldown = randf_range(2.0, 3.5)
		return false
	_navigate_to(pos, chase_speed)
	return true


## Hide → peek → fire → hide. The peek is what exposes the muzzle, so the
## burst only runs while the hostile is actually out of cover.
func _tick_cover(delta: float, dist: float, to_player: Vector3) -> void:
	_cover_hold -= delta
	var tall: bool = bool(_cover_spot["tall"])

	# Charged, out of patience, or shot around the side: leave on our feet.
	if dist < COVER_BREAK_DIST or _cover_hold <= 0.0 or _cover_exposed():
		_leave_cover()
		return

	if _cover_peeked:
		_cover_peek_t -= delta
		if _cover_peek_t <= 0.0:
			_cover_peeked = false
			_cover_hidden_t = randf_range(COVER_HIDE_MIN, COVER_HIDE_MAX)
	else:
		_cover_hidden_t -= delta
		if _cover_hidden_t <= 0.0:
			_cover_peeked = true
			_cover_peek_t = randf_range(COVER_PEEK_MIN, COVER_PEEK_MAX)

	var pos: Vector3 = _cover_spot["pos"]
	var goal: Vector3 = pos
	if tall:
		# Full-height prop: step past the edge, shoot, step back.
		if _cover_peeked:
			var peek: Vector3 = _cover_spot["peek"]
			goal = pos + peek
		_crouch_target = 0.0
	else:
		# Chest-high prop: duck while hidden, stand up to shoot over it.
		_crouch_target = 0.0 if _cover_peeked else 1.0

	var flat: Vector3 = goal - global_position
	flat.y = 0.0
	if flat.length() > 0.16:
		_steer(flat, COVER_SLIDE_SPEED)
	else:
		_stop()
	_face(to_player)
	if _cover_peeked:
		_try_fire(delta)


## The player walked around the prop, so the cover no longer covers anything.
func _cover_exposed() -> bool:
	if _player == null:
		return false
	var pos: Vector3 = _cover_spot["pos"]
	var height: float = 1.15 if bool(_cover_spot["tall"]) else 1.10
	var from: Vector3 = _player.global_position + Vector3(0, 1.45, 0)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			from, pos + Vector3(0, height, 0))
	query.collision_mask = 2
	query.exclude = [self]
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


func _leave_cover() -> void:
	_cover_spot = {}
	_cover_goal = {}
	_cover_peeked = false
	_cover_travel_t = 0.0
	_cover_cooldown = randf_range(4.0, 6.5)


# --- Transitions ---------------------------------------------------------- #
func _enter_combat(reaction: float = -1.0) -> void:
	var was: int = _state
	_state = State.COMBAT
	_recover_timer = 0.0
	_burst_left = BURST_SIZE
	_shot_timer = 0.0
	if was != State.COMBAT:
		alerted.emit(global_position)
		_aim_delay = reaction if reaction >= 0.0 \
				else randf_range(REACTION_MIN, REACTION_MAX)
		# Trade a burst or two in the open first; diving for cover the instant
		# it spots you reads as cowardice, not tactics.
		_cover_cooldown = randf_range(1.8, 3.2)
	else:
		_aim_delay = minf(_aim_delay, 0.15)
	_update_alert_cues()


func _enter_search() -> void:
	_state = State.SEARCH
	_search_timer = SEARCH_DURATION
	_search_points.clear()
	_search_index = 0
	_leave_cover()
	_wants_cover = false
	_update_alert_cues()


func _return_home() -> void:
	_state = State.IDLE
	_patrol_point = _home
	_patrol_timer = 0.0
	_look_timer = 0.0
	_aim_delay = 0.0
	_leave_cover()
	_wants_cover = false
	_update_alert_cues()


func _flip_strafe() -> void:
	_strafe_dir = -_strafe_dir
	_strafe_timer = randf_range(0.9, 1.6)
	_flip_guard = 0.35


# --- Hearing -------------------------------------------------------------- #
## The raid level broadcasts what the player did; every hostile inside the
## radius rolls to investigate. Close noises almost always pull, distant ones
## only sometimes — otherwise one gunshot would empty the whole level into the
## same doorway.
func _on_noise(pos: Vector3, radius: float, kind: StringName) -> void:
	if _dead or _player == null or _state == State.COMBAT:
		return
	if _sense_sees:
		return  # sight already owns the decision
	var flat: Vector3 = pos - global_position
	flat.y = 0.0
	var dist: float = flat.length()
	if dist > radius:
		return
	var closeness: float = 1.0 - clampf(dist / maxf(radius, 0.001), 0.0, 1.0)
	var chance: float = 0.4 + 0.6 * closeness
	if kind == &"gunshot":
		chance = maxf(chance, 0.95)
	if randf() > chance:
		return
	_noise_point = pos + Vector3(randf_range(-1.4, 1.4), 0.0, randf_range(-1.4, 1.4))
	_suspect_timer = SUSPECT_PATIENCE
	_look_timer = 0.0
	if _state == State.SUSPECT:
		return  # already walking somewhere; just retarget below the guard
	_state = State.SUSPECT
	_update_alert_cues()


# --- Movement ------------------------------------------------------------- #
func _stop() -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	move_and_slide()


## Turn the torso to a world direction. Kept separate from the movement helpers
## so the muzzle can track the player while the legs strafe or retreat.
func _face(to_player: Vector3) -> void:
	if absf(to_player.x) + absf(to_player.z) > 0.001:
		global_rotation.y = atan2(-to_player.x, -to_player.z)


## Direct steering for close-range combat moves that never cross a doorway.
func _steer(dir: Vector3, speed: float) -> void:
	dir.y = 0.0
	if dir.length() > 0.001:
		dir = dir.normalized()
	var push: Vector3 = _separation()
	velocity.x = dir.x * speed + push.x * 1.2
	velocity.z = dir.z * speed + push.z * 1.2
	move_and_slide()


## Soft repulsion from other hostiles. Collision layers deliberately ignore
## siblings, so without this three enemies converging on one player would all
## stand in the same square metre.
func _separation() -> Vector3:
	var push: Vector3 = Vector3.ZERO
	for other: Node in get_tree().get_nodes_in_group(&"hostiles"):
		if other == self or not is_instance_valid(other):
			continue
		var d: Vector3 = global_position - (other as Node3D).global_position
		d.y = 0.0
		var l: float = d.length()
		if l > 0.001 and l < SEPARATION_RADIUS:
			push += (d / l) * ((SEPARATION_RADIUS - l) / SEPARATION_RADIUS)
	return push


## Follows the explicit room/doorway navmesh. Falls back to direct steering if
## no region was supplied, so the sentinel never freezes on a missing bake.
func _navigate_to(target: Vector3, speed: float) -> void:
	if _nav == null or _nav_region == null:
		var flat: Vector3 = target - global_position
		flat.y = 0.0
		if flat.length() > 0.6:
			flat = flat.normalized()
			velocity.x = flat.x * speed
			velocity.z = flat.z * speed
			global_rotation.y = atan2(-flat.x, -flat.z)
		else:
			velocity.x = 0.0
			velocity.z = 0.0
		move_and_slide()
		return

	if _nav_timer <= 0.0:
		_nav_timer = NAV_INTERVAL
		_nav.target_position = target
	if _nav.is_navigation_finished():
		_stop()
		return
	var next: Vector3 = _nav.get_next_path_position()
	if _upper and Vector2(next.x - _home.x, next.z - _home.z).length() > UPPER_LEASH:
		# 二层驻点：不追离驻点超过 UPPER_LEASH 的路径点（异层/远处目标只会把本层路径拉到
		# 走道尽头——守驻点而不是贴边张望）。
		_stop()
		return
	var dir: Vector3 = next - global_position
	dir.y = 0.0
	if dir.length() > 0.05:
		dir = dir.normalized()
		velocity.x = dir.x * speed
		velocity.z = dir.z * speed
		global_rotation.y = atan2(-dir.x, -dir.z)
	else:
		velocity.x = 0.0
		velocity.z = 0.0
	move_and_slide()


func _build_search_points() -> void:
	_search_points.clear()
	for i: int in SEARCH_POINTS:
		var ang: float = TAU * float(i) / float(SEARCH_POINTS) + randf_range(-0.4, 0.4)
		var rad: float = randf_range(1.8, 3.2)
		_search_points.append(_last_seen + Vector3(cos(ang) * rad, 0.0, sin(ang) * rad))


# --- Perception ----------------------------------------------------------- #
func _can_see_player() -> bool:
	if _player == null:
		return false
	if _grace_timer > 0.0:
		return false
	var flat: Vector3 = _player.global_position - global_position
	flat.y = 0.0
	var dist: float = flat.length()
	if dist > sight_range or dist < 0.001:
		return false
	# Facing check. Only skipped at point-blank range, where proximity alone is
	# enough to notice someone.
	if dist > awareness_radius:
		var to: Vector3 = flat / dist
		var fwd: Vector3 = -global_transform.basis.z
		fwd.y = 0.0
		if fwd.length_squared() > 0.0001 \
				and fwd.normalized().dot(to) < cos(deg_to_rad(fov_degrees * 0.5)):
			return false
	return _has_line_of_sight()


func _has_line_of_sight() -> bool:
	if _player == null:
		return false
	# Sample from a fixed head height rather than the animated eye node: a
	# crouched hostile must not go blind, or it would abandon the cover it just
	# dove behind because its own shoulders blocked the view.
	var eye_pos: Vector3 = global_position + Vector3(0, 1.62, 0)
	var target_pos: Vector3 = (_player as Node3D).global_position + Vector3(0, 1.3, 0)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(eye_pos, target_pos)
	query.collision_mask = 2  # world geometry only; hostiles are on layer 8
	query.exclude = [self]
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	return hit.is_empty()


func _process(_delta: float) -> void:
	# Keep the integrity strip facing the player from any angle. look_at points
	# local -Z at the camera; the quads are flipped by PI so their face points
	# back at it, and the fill grows from the left edge in that local space.
	if _hp_bar == null or _dead:
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		_hp_bar.look_at(cam.global_position, Vector3.UP)


# --- Firing --------------------------------------------------------------- #
func _try_fire(delta: float) -> void:
	# A dry magazine takes priority over the post-burst pause, so the swap
	# sound lands right after the last shot instead of several seconds later.
	if _reload_timer > 0.0:
		return
	if _mag_rounds <= 0:
		_begin_reload()
		return
	if _aim_delay > 0.0 or _stagger_timer > 0.0 or _recover_timer > 0.0:
		return
	_shot_timer -= delta
	if _shot_timer > 0.0:
		return
	_fire()
	_mag_rounds -= 1
	_burst_left -= 1
	if _burst_left <= 0:
		_burst_left = BURST_SIZE
		_recover_timer = randf_range(BURST_RECOVER_MIN, BURST_RECOVER_MAX)
		_shot_timer = 0.0
	else:
		_shot_timer = BURST_GAP


## Swap in a fresh magazine. The sentinel keeps walking, strafing and seeking
## cover during the pause — only the trigger is locked. Reserve is unlimited.
func _begin_reload() -> void:
	_reload_timer = RELOAD_TIME
	_burst_left = BURST_SIZE
	_shot_timer = 0.0
	_recover_timer = 0.0
	reloading.emit(global_position)


func _fire() -> void:
	if _player == null:
		return
	_recoil = 1.0
	var origin: Vector3 = global_position + Vector3(0, 1.62, 0)
	if _eyes != null:
		origin = _eyes.global_position
	# Mostly chest shots, sometimes a deliberate head shot. Without this the
	# sentinel would only ever aim at 1.1 m, and a headshot on the player could
	# never happen in practice no matter what the hit test said.
	var aim_height: float = 1.10
	if randf() < Combat.ENEMY_HEAD_AIM_CHANCE:
		aim_height = Combat.PLAYER_HEAD_HEIGHT + 0.12
	var target: Vector3 = (_player as Node3D).global_position + Vector3(0, aim_height, 0)
	var flat: Vector3 = (target - origin).normalized()
	# Small inaccuracy so bursts don't stack into a single pixel.
	flat = (flat + Vector3(randf_range(-0.02, 0.02), randf_range(-0.01, 0.01),
			randf_range(-0.02, 0.02))).normalized()

	var bullet: Bullet = Bullet.new()
	bullet.name = "HostileRound"
	get_tree().root.add_child(bullet)
	bullet.hit_mask = 1 | 2  # strike the player (layer 1), stop on walls (layer 2)
	bullet.launch(origin, flat, bullet_speed, 2.0, 30.0, damage)
	bullet.impact.connect(_on_round_impact)
	fired.emit(origin)
	if _muzzle_flash != null:
		_muzzle_flash.visible = true
		var flash: MeshInstance3D = _muzzle_flash
		flash.get_parent().create_tween().tween_callback(func() -> void:
			if is_instance_valid(flash):
				flash.visible = false)


func _on_round_impact(hit: Dictionary) -> void:
	var collider: Object = hit.get("collider")
	if not (collider is Player):
		return
	# Same head line the player shoots at: a round that lands above 1.5 m on the
	# operator doubles. The player node's origin sits at the feet, so the test
	# is world-height based and stays correct while walking or crouching.
	var point: Vector3 = hit.get("position", global_position)
	var headshot: bool = Combat.is_head_hit(collider as Node3D, point,
			Combat.PLAYER_HEAD_HEIGHT)
	var dealt: int = Combat.damage_for(int(hit.get("damage", damage)), headshot)
	EventBus.player_damaged.emit(dealt, headshot)


func _on_died(_owner: Node3D) -> void:
	if _dead:
		return
	_dead = true
	remove_from_group(&"hostiles")
	# A corpse must not stop bullets or block the living: the fall animation
	# still plays, but the body leaves every collision query.
	collision_layer = 0
	if _col != null:
		_col.disabled = true
	EventBus.enemy_killed.emit(enemy_id, global_position)
	died_at.emit(global_position)
	if _hp_bar != null:
		_hp_bar.visible = false
	if _icon != null:
		_icon.visible = false
	if _muzzle_flash != null:
		_muzzle_flash.visible = false
	velocity = Vector3.ZERO


# --- Animation ------------------------------------------------------------ #
## Procedural locomotion. Nothing here is authored: the leg cycle is driven by
## actual ground speed, the aim pose blends in with the combat state, and the
## flinch / recoil channels are one-frame impulses that decay.
func _animate_body(delta: float) -> void:
	if _rig == null:
		return
	var spd: float = Vector2(velocity.x, velocity.z).length()
	var target_move: float = clampf(spd / maxf(chase_speed, 0.01), 0.0, 1.0)
	_move_blend = lerpf(_move_blend, target_move, minf(1.0, delta * 10.0))
	_crouch_blend = lerpf(_crouch_blend, _crouch_target, minf(1.0, delta * 8.0))
	var aim_target: float = 1.0 if _state == State.COMBAT and _cover_goal.is_empty() \
			else (0.55 if _state == State.COMBAT else 0.0)
	_aim_blend = lerpf(_aim_blend, aim_target, minf(1.0, delta * 6.0))
	_recoil = maxf(0.0, _recoil - delta * 8.0)
	_flinch = maxf(0.0, _flinch - delta * 4.5)
	# Bell curve across the swap: the rifle dips and comes back up as the fresh
	# magazine seats. Purely cosmetic — the trigger lock is in _try_fire.
	_reload_pose = sin((1.0 - _reload_timer / RELOAD_TIME) * PI) \
			if _reload_timer > 0.0 else 0.0
	_breathe += delta
	_walk_phase += delta * lerpf(1.7, 9.2, _move_blend)

	var c: float = _crouch_blend
	var f: float = _flinch
	# Leg swing shrinks in a crouch: the same amplitude would splay the knees.
	var amp: float = lerpf(0.06, 0.78, _move_blend) * (1.0 - 0.7 * c)
	var swing: float = sin(_walk_phase) * amp

	# --- Hips: bob with the stride, drop with the crouch ------------------ #
	var bob: float = absf(sin(_walk_phase)) * 0.05 * _move_blend
	_hips.position.y = HIP_Y - CROUCH_DROP * c + bob
	_hips.position.z = 0.05 * c
	_hips.rotation.x = 0.0

	# --- Torso: lean into the run, fold forward in cover, kick on recoil -- #
	_torso.rotation.x = 0.16 * _move_blend + 0.34 * c - 0.10 * f - 0.07 * _recoil \
			+ sin(_breathe * 1.7) * 0.015 * (1.0 - _move_blend)
	_torso.rotation.z = -0.20 * f
	_torso.rotation.y = sin(_walk_phase) * 0.06 * _move_blend

	# --- Head: scan when idle, snap down when hit ------------------------- #
	_head.rotation.y = sin(_breathe * 0.6) * 0.26 * (1.0 - _aim_blend) * (1.0 - _move_blend)
	_head.rotation.x = -0.12 * f + 0.10 * c + 0.16 * _reload_pose

	# --- Legs ------------------------------------------------------------- #
	# Squat geometry: thigh forward + knee back by the same angle keeps the foot
	# under the hip, so the body drops 0.84 * (1 - cos(0.96)) ≈ 0.40 m without
	# the feet sinking through the floor plate.
	var hip_bend: float = 0.96 * c
	var knee_bend: float = 1.90 * c
	_hip_l.rotation.x = swing + hip_bend
	_hip_r.rotation.x = -swing + hip_bend * 0.92
	_knee_l.rotation.x = -maxf(0.0, -sin(_walk_phase)) * amp * 1.8 - 0.06 - knee_bend
	_knee_r.rotation.x = -maxf(0.0, sin(_walk_phase)) * amp * 1.8 - 0.06 - knee_bend * 0.94

	# --- Arms: counter-swing on the move, both hands to the gun in combat -- #
	var right_x: float = lerpf(0.05 - swing * 0.75, 1.42, _aim_blend)
	var left_x: float = lerpf(0.05 + swing * 0.75, 1.26, _aim_blend)
	_shoulder_r.rotation.x = right_x - 0.30 * _recoil - 0.34 * _reload_pose
	_shoulder_l.rotation.x = left_x - 0.22 * _reload_pose
	_shoulder_r.rotation.z = -0.14 * _aim_blend
	_shoulder_l.rotation.z = 0.44 * _aim_blend
	if _gun != null:
		_gun.position = GUN_POS + Vector3(0,
				0.075 * _recoil - 0.11 * _reload_pose, 0)
		_gun.rotation.x = -0.42 * _reload_pose

	# --- Body height follows the crouch ----------------------------------- #
	var height: float = lerpf(STAND_HEIGHT, CROUCH_HEIGHT, c)
	if _capsule != null and absf(_capsule.height - height) > 0.03:
		_capsule.height = height
		if _col != null:
			_col.position.y = height * 0.5
	# Billboard furniture rides down with the head so it never floats in space.
	var drop: float = CROUCH_DROP * c
	if _hp_bar != null:
		_hp_bar.position.y = 2.08 - drop
	if _icon != null:
		_icon.position.y = 2.42 - drop


## Falls backward away from whatever killed it, limbs going slack, then sinks
## out of the world. Three quarters of a second of fall, a beat of stillness so
## the kill reads, then removal — no instant pop-out.
func _animate_death(delta: float) -> void:
	if _rig == null:
		return
	_dead_t += delta
	var fall: float = clampf(_dead_t / 0.52, 0.0, 1.0)
	var e: float = ease(fall, 0.4)
	_rig.rotation.x = -1.52 * e
	_rig.position.y = 0.16 * e
	_rig.position.z = 0.0
	_recoil = 0.0

	var k: float = minf(1.0, delta * 7.0)
	_hip_l.rotation.x = lerpf(_hip_l.rotation.x, -0.55, k)
	_hip_r.rotation.x = lerpf(_hip_r.rotation.x, 0.32, k)
	_knee_l.rotation.x = lerpf(_knee_l.rotation.x, -0.70, k)
	_knee_r.rotation.x = lerpf(_knee_r.rotation.x, -0.25, k)
	_shoulder_l.rotation.x = lerpf(_shoulder_l.rotation.x, 0.75, k)
	_shoulder_l.rotation.z = lerpf(_shoulder_l.rotation.z, 1.05, k)
	_shoulder_r.rotation.x = lerpf(_shoulder_r.rotation.x, 0.95, k)
	_shoulder_r.rotation.z = lerpf(_shoulder_r.rotation.z, -0.95, k)
	_head.rotation.x = lerpf(_head.rotation.x, 0.40, k)
	_torso.rotation.x = lerpf(_torso.rotation.x, 0.10, k)
	_torso.rotation.z = lerpf(_torso.rotation.z, 0.22, k)

	# Beat, then sink through the floor plate.
	if _dead_t > 2.1:
		_rig.position.y -= delta * 1.5
	if _dead_t > 3.2:
		queue_free()


# --- Construction --------------------------------------------------------- #
## Joint hierarchy, not a flat pile of boxes. Every pivot exists so the
## animation pass can rotate it: hips carry the body, the torso leans, the head
## tracks, the shoulders swing the arms (the right one also carries the rifle),
## and each leg is thigh → knee → shin.
func _build_body() -> void:
	var armor: StandardMaterial3D = _mat(Color(0.25, 0.29, 0.25), 0.30, 0.58)
	_armor_mat = armor
	var trim: StandardMaterial3D = _mat(Color(0.13, 0.15, 0.14), 0.42, 0.52)
	var accent: StandardMaterial3D = _mat(Color(0.55, 0.75, 0.18), 0.0, 0.4)
	accent.emission_enabled = true
	accent.emission = Color(0.5, 0.9, 0.16)
	accent.emission_energy_multiplier = 0.7
	_accent_mat = accent

	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig)

	_hips = Node3D.new()
	_hips.name = "Hips"
	_hips.position = Vector3(0, HIP_Y, 0)
	_rig.add_child(_hips)

	_torso = Node3D.new()
	_torso.name = "TorsoPivot"
	_hips.add_child(_torso)
	_part(_torso, "Torso", Vector3(0.56, 0.72, 0.34), Vector3(0, 0.33, 0), armor)
	_part(_torso, "ChestRig", Vector3(0.34, 0.24, 0.10), Vector3(0, 0.36, -0.19), trim)
	_part(_torso, "Belt", Vector3(0.58, 0.08, 0.36), Vector3(0, 0.01, 0), trim)
	_part(_torso, "Backpack", Vector3(0.30, 0.30, 0.14), Vector3(0, 0.38, 0.21), trim)

	_head = Node3D.new()
	_head.name = "HeadPivot"
	_head.position = Vector3(0, 0.70, 0)
	_torso.add_child(_head)
	_part(_head, "Head", Vector3(0.26, 0.30, 0.26), Vector3(0, 0.15, 0), armor)
	_part(_head, "Helmet", Vector3(0.30, 0.12, 0.30), Vector3(0, 0.28, 0), trim)
	_part(_head, "Visor", Vector3(0.22, 0.07, 0.04), Vector3(0, 0.16, -0.145), accent)

	# Eye node: the line of sight / muzzle origin. Lives on the head so a lean
	# carries it, but perception samples a fixed height (see _has_line_of_sight).
	var eyes: Node3D = Node3D.new()
	eyes.name = "Eyes"
	eyes.position = Vector3(0, 0.16, -0.18)
	_head.add_child(eyes)
	_eyes = eyes

	for side: float in [-1.0, 1.0]:
		var shoulder: Node3D = Node3D.new()
		shoulder.name = "Shoulder%s" % ("L" if side < 0.0 else "R")
		shoulder.position = Vector3(side * 0.36, 0.58, 0)
		_torso.add_child(shoulder)
		_part(shoulder, "Pad", Vector3(0.20, 0.16, 0.24), Vector3(side * 0.02, 0.0, 0), trim)
		_part(shoulder, "Arm", Vector3(0.15, 0.56, 0.15), Vector3(0, -0.30, 0), armor)
		_part(shoulder, "Glove", Vector3(0.16, 0.12, 0.16), Vector3(0, -0.58, 0), trim)
		if side > 0.0:
			_shoulder_r = shoulder
		else:
			_shoulder_l = shoulder

	# Rifle rides in the right hand. Long axis is local -Y, so wherever the
	# shoulder points the barrel points — including straight down at rest.
	_gun = Node3D.new()
	_gun.name = "Rifle"
	_gun.position = GUN_POS
	_shoulder_r.add_child(_gun)
	_part(_gun, "Receiver", Vector3(0.075, 0.46, 0.10), Vector3(0, -0.20, 0), trim)
	_part(_gun, "Barrel", Vector3(0.045, 0.34, 0.055), Vector3(0, -0.52, 0), trim)
	_part(_gun, "Magazine", Vector3(0.055, 0.20, 0.09), Vector3(0, -0.10, 0.10), trim)
	_part(_gun, "Stock", Vector3(0.06, 0.20, 0.08), Vector3(0, 0.06, 0), armor)
	var muzzle: MeshInstance3D = _part(_gun, "MuzzleFlash", Vector3(0.16, 0.16, 0.16),
			Vector3(0, -0.72, 0), accent)
	muzzle.visible = false
	_muzzle_flash = muzzle

	for side: float in [-1.0, 1.0]:
		var hip: Node3D = Node3D.new()
		hip.name = "Hip%s" % ("L" if side < 0.0 else "R")
		hip.position = Vector3(side * 0.15, 0.0, 0)
		_hips.add_child(hip)
		_part(hip, "Thigh", Vector3(0.19, 0.42, 0.19), Vector3(0, -0.21, 0), armor)

		var knee: Node3D = Node3D.new()
		knee.name = "Knee%s" % ("L" if side < 0.0 else "R")
		knee.position = Vector3(0, -0.42, 0)
		hip.add_child(knee)
		_part(knee, "Shin", Vector3(0.17, 0.42, 0.17), Vector3(0, -0.21, 0), trim)
		_part(knee, "Boot", Vector3(0.19, 0.10, 0.28), Vector3(0, -0.40, -0.05), trim)

		if side > 0.0:
			_hip_r = hip
			_knee_r = knee
		else:
			_hip_l = hip
			_knee_l = knee

	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.35
	_capsule.height = STAND_HEIGHT
	_col = CollisionShape3D.new()
	_col.shape = _capsule
	_col.position = Vector3(0, STAND_HEIGHT * 0.5, 0)
	add_child(_col)

	_build_alert_icon()
	_build_health_bar()


## One mesh on a parent pivot: the whole body is this call repeated.
func _part(parent: Node3D, name: String, size: Vector3, pos: Vector3,
		mat: Material) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.position = pos
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	parent.add_child(mesh)
	return mesh


## A single glyph above the head, the cheapest possible "is it aware of me".
## The visor colour is the long-range read; this is the confirmation.
func _build_alert_icon() -> void:
	_icon = Label3D.new()
	_icon.name = "AlertIcon"
	_icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_icon.font_size = 128
	_icon.pixel_size = 0.0032
	_icon.outline_size = 28
	_icon.outline_modulate = Color(0.02, 0.02, 0.02, 0.9)
	_icon.no_depth_test = false
	_icon.position = Vector3(0, 2.42, 0)
	_icon.text = ""
	_icon.visible = false
	add_child(_icon)


## Visor tint + glyph follow the state machine. Amber "?" means it heard you
## and is coming to look; red "!" means it has eyes on you.
func _update_alert_cues() -> void:
	if _accent_mat != null:
		match _state:
			State.COMBAT:
				_accent_mat.emission = Color(1.0, 0.22, 0.12)
				_accent_mat.emission_energy_multiplier = 0.9
			State.SUSPECT, State.SEARCH:
				_accent_mat.emission = Color(1.0, 0.62, 0.10)
				_accent_mat.emission_energy_multiplier = 0.8
			_:
				_accent_mat.emission = Color(0.5, 0.9, 0.16)
				_accent_mat.emission_energy_multiplier = 0.7
	if _icon == null:
		return
	match _state:
		State.COMBAT:
			_icon.text = "!"
			_icon.modulate = Color(1.0, 0.32, 0.24, 0.95)
			_icon.visible = true
		State.SUSPECT, State.SEARCH:
			_icon.text = "?"
			_icon.modulate = Color(1.0, 0.78, 0.26, 0.9)
			_icon.visible = true
		_:
			_icon.text = ""
			_icon.visible = false


## Two stacked quads: a dark backing and a green fill that shrinks from the
## right. Kept unshaded so room lighting cannot wash the readout out.
func _build_health_bar() -> void:
	_hp_bar = Node3D.new()
	_hp_bar.name = "HealthBar"
	_hp_bar.position = Vector3(0, 2.08, 0)
	add_child(_hp_bar)

	var bg_mat: StandardMaterial3D = StandardMaterial3D.new()
	bg_mat.albedo_color = Color(0.015, 0.025, 0.020, 0.88)
	bg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bg_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var bg: MeshInstance3D = _bar_quad("Backing", 0.92, 0.10, bg_mat)
	bg.rotation.y = PI  # flip so the +Z face looks back down local -Z at camera
	_hp_bar.add_child(bg)

	_hp_fill_mat = StandardMaterial3D.new()
	_hp_fill_mat.albedo_color = Color(0.55, 0.95, 0.18)
	_hp_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_hp_fill = _bar_quad("Fill", 0.86, 0.06, _hp_fill_mat)
	_hp_fill.position.z = -0.003  # toward the camera, in front of the backing
	_hp_fill.rotation.y = PI
	_hp_bar.add_child(_hp_fill)
	_update_health_bar()


func _bar_quad(name: String, w: float, h: float, mat: Material) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = name
	# QuadMesh faces +Z (a vertical billboard). PlaneMesh would face +Y and the
	# strip would render edge-on to the camera — an invisible hairline.
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(w, h)
	mi.mesh = quad
	mi.material_override = mat
	return mi


func _update_health_bar() -> void:
	if _hp_fill == null or _hp_fill_mat == null or _health == null:
		return
	var ratio: float = clampf(float(_health.current) / float(maxi(1, _health.max_health)), 0.0, 1.0)
	_hp_fill.scale.x = maxf(0.001, ratio)
	# Scaling a centred plane keeps its centre, so shift left by half the lost
	# width to pin the left edge and let the strip drain right-to-left.
	_hp_fill.position.x = -(1.0 - ratio) * 0.43
	_hp_fill_mat.albedo_color = Color(0.55, 0.95, 0.18) if ratio > 0.35 \
			else Color(1.0, 0.25, 0.15)


func _mat(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m
