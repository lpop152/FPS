## AR-15 style weapon view-model and combat logic.
## Communicates outward ONLY through typed signals — HUD listens, never calls in.
class_name Weapon
extends Node3D

## Fired every time a round is discharged.
signal shot_fired
## Trigger pulled with an empty magazine (rate-limited by the weapon).
signal dry_fired
## A round hit scenery (wall/floor) rather than a target.
signal bullet_impacted
## A spent casing physically landed on the range floor.
signal shell_landed
## A magazine dropped during reload hit the floor.
signal mag_landed
## A raycast landed on a Target.
signal hit_confirmed
## A hit landed on a head. Emitted just before hit_confirmed so the HUD can
## swap in the stronger headshot cue.
signal headshot_landed
## Ammo state changed: [current in mag], [reserve].
signal ammo_changed(current: int, reserve: int)
## True = full auto, false = semi auto.
signal fire_mode_changed(is_auto: bool)
## Reload lifecycle for HUD prompts.
signal reload_started
signal reload_finished
## Fired at the exact moments the old mag drops and the new one seats.
signal reload_mag_out
signal reload_mag_in
## Inspect animation started / ended.
signal inspect_started
signal inspect_finished
## True when the player is aiming down sights (used to hide the screen crosshair).
signal aim_state_changed(is_aiming: bool)
## Active weapon swapped. HUD uses this to redraw silhouette / name / ammo.
signal weapon_changed(slot: int, display_name: String, current: int, reserve: int, is_auto: bool)
## Knife-only mode entered / left. Emitted instead of weapon_changed while
## unarmed, because HUD slot tables are indexed by gun slot, not by "no gun".
signal unarmed_changed(unarmed: bool)
## A knife swing was thrown (audio hook; the hit itself uses hit_confirmed).
signal melee_swung
## Blade stopped on a solid surface instead of flesh (dull thunk, not a crack).
signal knife_impacted

@export var magazine_size: int = 30
@export var starting_reserve: int = 180
@export var fire_rate: float = 0.1          # seconds between shots (auto)
@export var damage: int = 1                # hits inflicted per bullet
@export var max_range: float = 200.0
@export var spread_hip: float = 0.025      # radians, hip fire
@export var spread_aim: float = 0.004      # radians, while aiming
@export var spread_moving: float = 0.02    # extra spread while moving
@export var recoil_amount: float = 0.03
@export var aim_fov: float = 50.0

# --- ADS alignment: sight line (y=0.10 local) sits dead centre of the screen. ---
@export var aim_position: Vector3 = Vector3(0.0, -0.125, -0.28)
@export var aim_rotation: Vector3 = Vector3.ZERO

# --- Fire shake (view kick), all in the weapon's local space. ---
@export var kick_pitch_deg: float = 2.6    # muzzle climbs up on each shot
@export var kick_yaw_deg: float = 1.1      # random horizontal sway
@export var kick_roll_deg: float = 1.4     # random barrel roll
@export var kick_back: float = 0.035       # weapon pushed toward camera
@export var kick_side: float = 0.012       # random positional jitter
@export var kick_recover: float = 11.0     # higher = faster settle

# --- Muzzle flash as a real light source. Kept short-ranged and modest so it
# lights nearby geometry for a frame without flooding the room yellow. ---
@export var muzzle_light_energy: float = 3.8
@export var muzzle_light_range: float = 3.2

# --- Magazine swap reload timing. ---
@export var reload_tilt_time: float = 0.22
@export var reload_drop_time: float = 0.24
@export var reload_pause_time: float = 0.22
@export var reload_insert_time: float = 0.3

var ammo: int = 0
var reserve: int = 0
var is_auto: bool = true
var is_reloading: bool = false
var is_inspecting: bool = false

# --- Multi weapon support ------------------------------------------------ #
## Per-slot persistent state. 6 weapons, each with its own view-model group.
const SLOT_AR: int = 0
const SLOT_PISTOL: int = 1
const SLOT_RIFLE: int = 2
const SLOT_SHOTGUN: int = 3
const SLOT_DEAGLE: int = 4
const SLOT_SNIPER: int = 5
const WEAPON_NAMES: Array[String] = [
	"AR-15 突击步枪", "M1911 手枪", "AK 突击步枪",
	"M870 霰弹枪", "沙漠之鹰手枪", "M24 狙击步枪"
]
const WEAPON_CODES: Array[String] = [
	"AR-15", "M1911", "AK-47", "M870", "DEAGLE", "M24"
]
## Must match the six view-model group names under ViewKick exactly.
const WEAPON_MODELS: Array[String] = [
	"AR15", "Pistol", "Rifle", "Shotgun", "Deagle", "Sniper"
]
## Independent in-magazine rounds / modes so switching back preserves progress.
## Reserve ammo is NOT per-weapon: it lives in a shared AmmoInventory keyed by
## calibre, so weapons that share a calibre also share a reserve pool.
var _ammo_slots: Array[int] = [30, 16, 30, 6, 8, 5]
## Fallback reserves used only before Main wires in the shared AmmoInventory.
var _reserve_slots: Array[int] = [180, 80, 180, 40, 80, 60]
var _auto_slots: Array[bool] = [true, false, true, false, false, false]
## Which ammo calibre each slot uses.
const SLOT_AMMO_TYPE: Array[int] = [
	AmmoInventory.TYPE_RIFLE, AmmoInventory.TYPE_PISTOL, AmmoInventory.TYPE_RIFLE,
	AmmoInventory.TYPE_SHOTGUN, AmmoInventory.TYPE_PISTOL, AmmoInventory.TYPE_RIFLE
]
var _inventory: AmmoInventory
var current_slot: int = SLOT_AR
## Per-weapon tuning, applied to the @export fields below on switch.
var _slot_config: Array[Dictionary] = []

# --- Unarmed / tactical knife -------------------------------------------- #
## Packing zero guns is a legal loadout: the operator draws a knife. This is a
## real state, not a fallback — set_carried_slots([]) enters it and equipping
## any gun leaves it.
## Knife tuning lives in Combat so the whole damage model stays in one place.
## 20 / 20 / 30 across the chain is a four-cut body kill on a 100 HP sentinel;
## head hits double it.
const MELEE_DAMAGE: int = Combat.KNIFE_DAMAGE
const MELEE_FINISHER_DAMAGE: int = Combat.KNIFE_FINISHER_DAMAGE
const MELEE_RANGE: float = 2.2
## Gap between chained cuts. Holding LMB keeps the combo rolling; the third
## cut lands heavier and locks the wrist a little longer before the next chain.
const MELEE_COOLDOWN: float = 0.34
const MELEE_FINISHER_LOCK: float = 0.52
const MELEE_SWING_TIME: float = 0.26
## After this long without a swing the chain resets to cut #1.
const MELEE_COMBO_HOLD: float = 0.85

## Three-link chain: fast forehand slash, backhand return, overhead chop. The
## next swing starts where the previous one ended, so holding fire reads as a
## continuous combo rather than three disconnected pokes. Rotations in degrees,
## offsets in metres, both relative to the resting knife pose.
const MELEE_SWINGS: Array = [
	{
		"rot_from": Vector3(30.0, 26.0, -6.0),
		"rot_to": Vector3(-26.0, -52.0, 12.0),
		"pos_from": Vector3(0.0, 0.0, 0.0),
		"pos_to": Vector3(-0.135, 0.012, -0.070),
	},
	{
		"rot_from": Vector3(-12.0, -52.0, 10.0),
		"rot_to": Vector3(24.0, 28.0, -8.0),
		"pos_from": Vector3(-0.135, 0.012, -0.070),
		"pos_to": Vector3(0.048, -0.024, -0.030),
	},
	{
		# Finisher: picks up where the backhand ended and drives the blade down
		# through the middle. Starting from the previous follow-through (instead
		# of an overhead wind-up) is what makes three cuts read as one combo.
		"rot_from": Vector3(26.0, 26.0, -6.0),
		"rot_to": Vector3(-46.0, 2.0, 6.0),
		"pos_from": Vector3(0.048, -0.024, -0.030),
		"pos_to": Vector3(0.010, -0.132, -0.168),
	},
]

var _unarmed: bool = false
var _knife: Node3D
var _knife_rest_pos: Vector3 = Vector3.ZERO
var _knife_rest_rot: Vector3 = Vector3.ZERO
var _melee_timer: float = 0.0
## Which link of the chain the *next* swing uses (0..MELEE_SWINGS.size()-1).
var _melee_combo: int = 0
## Link currently being animated; kept separate because _melee_combo advances
## the moment the cut starts, while the pose still has to play out.
var _melee_anim: int = 0
## Counts down while the chain is idle; hitting zero resets it to link #1.
var _melee_combo_hold: float = 0.0
## Swing progress in 0..1, or -1 when idle. Drives the wrist animation.
var _melee_swing: float = -1.0

var _player: Player
var _camera: Camera3D
var _muzzle: Node3D
var _flash: MeshInstance3D
var _flash_b: MeshInstance3D
var _muzzle_light: OmniLight3D
var _view_kick: Node3D
var _reload_rig: Node3D
var _magazine: Node3D
var _shell_scene: PackedScene
var _dropped_mag_scene: PackedScene
var _base_fov: float = 75.0
## Active weapon's magazine capacity (per-slot; M1911 holds 16).
var _current_mag_size: int = 30
## Base (unmodified) per-weapon stats; attachments multiply these each apply.
var _base_stats: Dictionary = {}
## Per-run roguelite multipliers. Injected by RaidLevel from RunState's modifier
## stack; never written to _base_stats, so the range loadout stays untouched.
var run_modifiers: Dictionary = {}
## Projectiles per trigger pull. Shotgun = 8 pellets, everything else = 1.
var _pellet_count: int = 1
## A shotgun shell can land several pellets on one plate; show the hit cue once.
var _shot_hit_emitted: bool = false
var _base_spread_moving: float = 0.02
var _base_pos: Vector3
var _base_rot: Vector3
## Per-weapon hip-fire position (base + slot offset). Kept separate so a big
## downloaded model can sit lower/right on screen without disturbing ADS.
var _hip_pos: Vector3
var _mag_rest_pos: Vector3
var _mag_rest_rot: Vector3
var _recoil_offset: float = 0.0
var _kick_scale: float = 1.0
var _fire_timer: float = 0.0
var _dry_fire_timer: float = 0.0
## Set by the owning scene when gameplay input must not reach the trigger, on
## top of the global modal count (dialogs, inventory, mission panels).
var input_blocked: bool = false
## Seconds the trigger stays dead after a UI gave the pointer back. This eats
## the very click that closed the panel, so clicking "close" never fires a round.
const TRIGGER_COOLDOWN: float = 0.15
var _trigger_cooldown: float = 0.0
var _aiming: bool = false
## True while the M24 is being looked through: the view-model is hidden and the
## screen-space scope takes over. Delayed slightly on aim-in so the rifle is
## still visible while it is being shouldered.
var _scope_hidden: bool = false
var _kick_rot: Vector3 = Vector3.ZERO
var _kick_pos: Vector3 = Vector3.ZERO
var _flash_timer: float = 0.0
var _flash_peak: float = 0.0
## Muzzle-flash brightness multiplier from the equipped muzzle device.
var _flash_scale: float = 1.0
var _optic_layer: CanvasLayer
var _optic_overlay: Control

# --- Real recoil / ballistics (per-slot, applied from _slot_config). ------ #
var _recoil_pitch_deg: float = 1.8       # upward view kick per shot
var _recoil_yaw_deg: float = 0.55        # horizontal sway range per shot
var _recoil_pitch_ramp: float = 0.09     # extra climb accumulated per shot in a spray
var _recoil_recover_speed: float = 4.5   # how fast the view settles when idle
var _recoil_recover_delay: float = 0.08  # grace period before recovery begins
var _spray_index: int = 0                # shot counter within the current spray
var _spray_decay_timer: float = 0.0
var _bullet_speed: float = 220.0
var _bullet_gravity: float = 9.8
var _hole_manager: BulletHoleManager

# --- Shot feel: dispersion bloom + pellet cone (per slot) ----------------- #
## Extra dispersion that grows while the trigger is held down. This is what
## makes spraying a rifle inaccurate while the first shot stays true — one of
## the clearest differences between the weapons.
var _bloom: float = 0.0
var _bloom_per_shot: float = 0.0
var _bloom_max: float = 0.0
var _bloom_recover: float = 0.12          # radians per second
## Fixed cone half-angle for multi-pellet shells (radians).
var _pellet_cone: float = 0.0
## Jitter added to the pellet ring so the pattern is not a perfect rosette.
var _pellet_jitter: float = 0.035


static func _find_player(node: Node) -> Player:
	var current: Node = node
	while current != null:
		if current is Player:
			return current as Player
		current = current.get_parent()
	push_error("Weapon: no Player ancestor found.")
	return null


func _ready() -> void:
	_player = _find_player(self)
	# The camera is this node's direct parent; resolve locally rather than via
	# Player, whose @onready fields are not set until its own _ready().
	_camera = get_parent() as Camera3D
	_base_fov = _camera.fov
	_reload_rig = $ReloadRig
	_view_kick = $ReloadRig/ViewKick
	_base_pos = position
	_base_rot = rotation
	_base_spread_moving = spread_moving
	_shell_scene = preload("res://scenes/Shell.tscn")
	_dropped_mag_scene = preload("res://scenes/DroppedMag.tscn")
	_build_slot_config()
	_build_optic_overlay()
	_build_attachment_models()
	_build_factory_muzzle()
	_build_knife_model()
	for sig: Signal in [reload_started, reload_finished, inspect_started, inspect_finished]:
		sig.connect(_update_optic_overlay)
		sig.connect(_update_ads_optic_visibility)
	# A screen handing the pointer back disarms the trigger for that click.
	if not EventBus.modal_released.is_connected(_on_modal_released):
		EventBus.modal_released.connect(_on_modal_released)
	_apply_slot(SLOT_AR)


## Builds the knife view-model in code — there is no art asset for it, and a
## handful of boxes is all the silhouette needs at view-model distance. Being a
## child of ViewKick means it inherits the same sway / kick layers as the guns.
func _build_knife_model() -> void:
	if _view_kick == null:
		return
	_knife = Node3D.new()
	_knife.name = "Knife"
	_knife.visible = false
	_knife.scale = Vector3(0.92, 0.92, 0.92)
	_view_kick.add_child(_knife)

	# Low metallic on purpose: this view-model is lit by room lamps only, and a
	# near-mirror blade turns into a black stick whenever its face rolls away
	# from a light. Matte-ish steel keeps the silhouette readable mid-swing.
	var steel: StandardMaterial3D = _knife_material(Color(0.74, 0.78, 0.80), 0.38, 0.30)
	var edge: StandardMaterial3D = _knife_material(Color(0.93, 0.96, 0.98), 0.42, 0.14)
	var polymer: StandardMaterial3D = _knife_material(Color(0.10, 0.11, 0.10), 0.10, 0.74)
	var accent: StandardMaterial3D = _knife_material(Color(0.26, 0.35, 0.16), 0.16, 0.60)

	# Same local axes as the guns, but held across the body: the yaw is what
	# keeps the flat of the blade visible instead of pointing it straight away
	# from the camera (which reads as a thin floating stick).
	_knife_box("Grip", Vector3(0.030, 0.038, 0.120), Vector3(0, 0, 0.020), polymer)
	_knife_box("GripWrap", Vector3(0.033, 0.010, 0.070), Vector3(0, -0.008, 0.024), accent)
	_knife_box("Pommel", Vector3(0.034, 0.042, 0.014), Vector3(0, 0, 0.086), steel)
	_knife_box("Guard", Vector3(0.066, 0.014, 0.016), Vector3(0, 0, -0.044), steel)
	_knife_box("Ricasso", Vector3(0.024, 0.028, 0.034), Vector3(0, 0.002, -0.068), steel)
	# A clean two-tone blade reads better than lots of detail at this distance,
	# so the knife is just grip, guard, blade and tip.
	_knife_box("Blade", Vector3(0.012, 0.042, 0.216), Vector3(0.002, 0.000, -0.188), edge)
	_knife_box("Tip", Vector3(0.012, 0.024, 0.034), Vector3(0.002, -0.008, -0.294), edge)

	_knife_rest_pos = Vector3(0.030, -0.075, -0.280)
	_knife_rest_rot = Vector3(deg_to_rad(20.0), deg_to_rad(45.0), deg_to_rad(-70.0))
	_reset_knife_pose()


func _knife_material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	return mat


func _knife_box(node_name: String, size: Vector3, offset: Vector3,
		mat: Material) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = offset
	# View-model only: it must never cast world shadows or read as scenery.
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_knife.add_child(mi)


func _reset_knife_pose() -> void:
	if _knife == null:
		return
	_knife.position = _knife_rest_pos
	_knife.rotation = _knife_rest_rot


## True while the operator carries no guns and holds the tactical knife.
func is_unarmed() -> bool:
	return _unarmed


## One source of truth for every per-weapon difference. Values mirror the old
## @export fields so all existing fire / spread / ADS logic keeps working.
func _build_slot_config() -> void:
	_slot_config = [
		{
			"model": "AR15",
			"fire_rate": fire_rate, "spread_hip": spread_hip, "spread_aim": spread_aim,
			"aim_fov": aim_fov, "aim_position": aim_position, "kick_scale": 1.0,
			# User-tuned hip pose, moved here from the model group's transform so
			# it applies only while hip-firing and never offsets the ADS sights.
			"mag_size": 30, "hip_offset": Vector3(0.098186, 0.0, 0.060568),
			"recoil_pitch": 1.8, "recoil_yaw": 0.45, "recoil_ramp": 0.07,
			"recover_speed": 6.0, "recover_delay": 0.06,
			"bullet_speed": 320.0, "bullet_gravity": 9.8,
			# Balanced: the first round is pinpoint, sustained fire blooms
			# slowly and recovers quickly. The most forgiving auto rifle.
			"bloom": 0.0020, "bloom_max": 0.018, "bloom_recover": 0.20,
			"damage": Combat.AR_DAMAGE,
		},
		{
			"model": "Pistol",
			"fire_rate": 0.28, "spread_hip": 0.016, "spread_aim": 0.0030,
			# Sight tops (local y=0.12) must land on the screen centre (y=0),
			# mirroring the AR-15 geometry. The old (0,-0.075,-0.24) left the
			# slide top straddling the crosshair and hid the whole sight picture.
			"aim_fov": 58.0, "aim_position": Vector3(0.0, -0.12, -0.35),
			"kick_scale": 1.5,
			"mag_size": 16, "hip_offset": Vector3(0.135580, -0.039893, 0.010870),
			# Pistol: heavy single-shot jump (semi-auto, no ramp to accumulate).
			"recoil_pitch": 3.2, "recoil_yaw": 0.9, "recoil_ramp": 0.0,
			"recover_speed": 7.0, "recover_delay": 0.06,
			"bullet_speed": 260.0, "bullet_gravity": 9.8,
			# Semi-auto: each shot blooms hard, but a 0.25 s pause is enough
			# for the sights to settle — reward deliberate tapping.
			"bloom": 0.0080, "bloom_max": 0.020, "bloom_recover": 0.34,
			"damage": Combat.PISTOL_DAMAGE,
		},
		{
			# Downloaded CC0 model (Quaternius). Rotated 180 deg in the scene so
			# its +Z muzzle points down the camera's -Z forward axis.
			# The mesh is much bigger than the procedural view-models: its local
			# AABB is z=[-0.409,+0.409], y=[0,+0.259]. The old AR-15 ADS position
			# (-0.28 z) left the stock at camera z≈+0.13 — the camera sat INSIDE
			# the gun and saw its cross-section. Pull the whole weapon forward so
			# the stock sits at z≈-0.17 and the top rail rests just below centre.
			"model": "Rifle",
			"fire_rate": 0.11, "spread_hip": 0.020, "spread_aim": 0.0032,
			"aim_fov": 52.0, "aim_position": Vector3(0.0, -0.30, -0.58),
			"kick_scale": 1.15, "mag_size": 30,
			# Hip pose = original lower-right drop + the user's additional group/
			# model nudges (converted into camera space). ADS is unaffected.
			"hip_offset": Vector3(0.043240, -0.156299, 0.133479),
			# AK: hardest to control — steeper climb + wider sway, but still
			# bounded by Player's recoil cone so it never flips the view.
			"recoil_pitch": 2.4, "recoil_yaw": 0.75, "recoil_ramp": 0.12,
			"recover_speed": 4.2, "recover_delay": 0.09,
			"bullet_speed": 310.0, "bullet_gravity": 9.8,
			# Slowest bloom recovery of the rifles: the second and third rounds
			# of a burst already wander, so short taps are the way to use it.
			"bloom": 0.0034, "bloom_max": 0.030, "bloom_recover": 0.10,
			"damage": Combat.AK_DAMAGE,
		},
		{
			# Kenney CC0 shotgun. 8 pellets per shell: devastating up close,
			# very wide spread, deliberately poor at range.
			"model": "Shotgun",
			"fire_rate": 0.85, "spread_hip": 0.030, "spread_aim": 0.010,
			"aim_fov": 60.0, "aim_position": Vector3(0.0, -0.24, -0.40),
			"kick_scale": 2.0, "mag_size": 6,
			"hip_offset": Vector3(0.07, -0.14, 0.10),
			"recoil_pitch": 4.5, "recoil_yaw": 1.2, "recoil_ramp": 0.0,
			"recover_speed": 6.5, "recover_delay": 0.10,
			"bullet_speed": 220.0, "bullet_gravity": 9.8,
			# 8 pellets in a 1.1 deg cone: fist-sized cluster at 5 m, about
			# 40 cm across at 20 m. No bloom — the cone IS the pattern.
			"pellets": 8, "damage": Combat.SHOTGUN_PELLET_DAMAGE, "pellet_cone": 0.020,
			"bloom": 0.0, "bloom_max": 0.0, "bloom_recover": 0.2,
		},
		{
			# Quaternius CC0 pistol, scaled down into a chunky .44 hand cannon.
			"model": "Deagle",
			"fire_rate": 0.32, "spread_hip": 0.016, "spread_aim": 0.0028,
			"aim_fov": 55.0, "aim_position": Vector3(0.0, -0.20, -0.25),
			"kick_scale": 2.2, "mag_size": 8,
			"hip_offset": Vector3(0.13, -0.12, 0.04),
			"recoil_pitch": 4.8, "recoil_yaw": 1.1, "recoil_ramp": 0.0,
			"recover_speed": 6.0, "recover_delay": 0.08,
			"bullet_speed": 300.0, "bullet_gravity": 9.8,
			"damage": Combat.DEAGLE_DAMAGE,
			# Hand cannon: the biggest single-shot punch of the sidearms.
			"bloom": 0.0140, "bloom_max": 0.028, "bloom_recover": 0.24,
		},
		{
			# Kenney CC0 sniper. Slow bolt-action rhythm, tightest spread,
			# highest muzzle velocity and enough damage to drop a plate in one.
			"model": "Sniper",
			"fire_rate": 1.2, "spread_hip": 0.030, "spread_aim": 0.0005,
			# The factory scope is a real 3x optic: 75 -> 26 degrees.
			"aim_fov": 26.0, "aim_position": Vector3(0.0, -0.19, -0.35),
			"kick_scale": 2.4, "mag_size": 5,
			"hip_offset": Vector3(0.08, -0.16, 0.20),
			"recoil_pitch": 5.5, "recoil_yaw": 1.4, "recoil_ramp": 0.0,
			"recover_speed": 4.0, "recover_delay": 0.12,
			"bullet_speed": 520.0, "bullet_gravity": 9.8,
			"damage": Combat.SNIPER_DAMAGE,
			# Bolt action: zero bloom, near-zero aimed dispersion. One shot,
			# one hit — the only gun where the reticle is literally the impact.
			"bloom": 0.0, "bloom_max": 0.0, "bloom_recover": 0.2,
		},
	]
	# Older configs omit these; default them so every slot has the same keys.
	for cfg: Dictionary in _slot_config:
		if not cfg.has("pellets"):
			cfg["pellets"] = 1
		if not cfg.has("damage"):
			cfg["damage"] = 1
		if not cfg.has("bloom"):
			cfg["bloom"] = 0.0
		if not cfg.has("bloom_max"):
			cfg["bloom_max"] = 0.0
		if not cfg.has("bloom_recover"):
			cfg["bloom_recover"] = 0.2
		if not cfg.has("pellet_cone"):
			cfg["pellet_cone"] = 0.0

# --- Attachment / gunsmith system ---------------------------------------- #
## Four mod slots shared by all weapons. Each option is a dictionary of
## multiplicative stat modifiers applied on top of the weapon's base config.
## Missing keys default to 1.0 (no change).
const ATT_SLOT_NAMES: Array[String] = ["枪管", "枪口", "准镜", "枪托"]
## Option labels per slot; index 0 is always the stock/default part.
const ATT_OPTIONS: Array[Array] = [
	# 0 Barrel: accuracy + muzzle velocity trade-offs.
	["标准枪管", "加长枪管", "短突击枪管"],
	# 1 Muzzle: recoil / flash control.
	["无枪口装置", "补偿器", "消焰器", "消音器"],
	# 2 Optic: aim FOV + aimed spread (and screens a scope silhouette).
	["机械瞄具", "红点镜", "3倍镜", "4倍镜"],
	# 3 Stock: recoil recovery + movement spread.
	["标准枪托", "战术枪托", "轻型枪托"],
]
## Stat modifiers. Keys: spread_hip, spread_aim, spread_move, recoil,
## recover, bullet_speed, aim_fov. Values multiply the base stat.
const ATT_MODS: Array[Array] = [
	# Barrel
	[
		{},
		{"spread_hip": 0.78, "spread_aim": 0.72, "bullet_speed": 1.15},
		{"spread_hip": 1.22, "spread_aim": 1.3, "bullet_speed": 0.92, "recoil": 1.12},
	],
	# Muzzle
	[
		{},
		{"recoil": 0.72, "spread_hip": 1.05},
		{"recoil": 0.88, "flash": 0.35},
		{"recoil": 0.85, "flash": 0.12, "bullet_speed": 0.94},
	],
	# Optic: red dot 1x, then progressively tighter real zoom scopes.
	[
		{},
		{"spread_aim": 0.86, "aim_fov": 1.0},
		{"spread_aim": 0.55, "aim_fov": 0.35},
		{"spread_aim": 0.40, "aim_fov": 0.25},
	],
	# Stock
	[
		{},
		{"recover": 1.35, "spread_move": 0.8, "recoil": 0.92},
		{"recover": 1.15, "spread_move": 0.9, "recoil": 1.05},
	],
]
## The M24 GLB ships with a real 3D scope already modelled on the receiver.
## Bolting a procedural red-dot / 3x / 4x on top of it just stacks two optics
## in the same place and clips through. For this weapon the optic slot always
## means "use the factory scope" — the screen-space reticle supplies the
## crosshair while ADS hides nothing, so the model's own scope stays visible.
const BUILTIN_SCOPE_SLOTS: Array[int] = [5]  # SLOT_SNIPER (see WEAPON_MODELS)

func has_builtin_scope(slot: int) -> bool:
	return slot == 5

## Selected option index per attachment slot, independent for each weapon.
var _attachments: Array[Array] = [
	[0, 0, 0, 0],  # AR-15
	[0, 0, 0, 0],  # M1911
	[0, 0, 0, 0],  # AK
	[0, 0, 0, 0],  # M870
	[0, 0, 0, 0],  # Desert Eagle
	[0, 0, 0, 0],  # M24
]
## Fired when any attachment changes: [slot, at_slot, option_index].
signal attachment_changed(slot: int, at_slot: int, option_index: int)

# --- Attachment view-model visuals ---------------------------------------- #
## Actual 3D parts mounted on the held weapon. Each option owns a child group
## under AttachmentVisuals; switching an option only toggles visibility, so ADS
## transforms and reload animation references stay untouched.
var _att_rigs: Dictionary = {}
var _att_groups: Dictionary = {}
var _muzzle_groups: Dictionary = {}
var _muzzle_base_pos: Dictionary = {}
var _att_mats: Dictionary = {}

const ATT_BASE_PARTS: Dictionary = {
	"AR15": {
		"barrel": ["Barrel", "FlashHider"],
		"optic": ["RearBase", "RearPostL", "RearPostR", "FrontBase", "FrontPost",
				"SightEarL", "SightEarR"],
		"stock": ["Stock", "Buttpad"],
	},
	"Pistol": {
		"barrel": ["Barrel"],
		"optic": ["RearSightL", "RearSightR", "FrontSight"],
		"stock": ["Grip"],
	},
	"Rifle": {
		"barrel": [], "optic": [], "stock": [],
	},
	# Downloaded GLB view-models have no replaceable factory sub-parts.
	"Shotgun": {"barrel": [], "optic": [], "stock": []},
	"Deagle": {"barrel": [], "optic": [], "stock": []},
	"Sniper": {"barrel": [], "optic": [], "stock": []},
}
## How far the muzzle/flash origin moves for long / short barrels.
const ATT_MUZZLE_DELTA: Dictionary = {
	"AR15": [0.0, -0.10, 0.08],
	"Pistol": [0.0, -0.04, 0.015],
	"Rifle": [0.0, -0.05, 0.03],
	"Shotgun": [0.0, -0.18, -0.02],
	"Deagle": [0.0, -0.09, -0.01],
	"Sniper": [0.0, -0.15, 0.0],
}
## Optical axis of every mounted sight. Must equal -aim_position.y so the
## reticle lands exactly on the camera centre; these values come from the
## factory iron-sight heights in Player.tscn.
const OPTIC_AXIS_Y: Dictionary = {
	"AR15": 0.125,
	"Pistol": 0.12,
	"Rifle": 0.30,
	"Shotgun": 0.10,
	"Deagle": 0.06,
	"Sniper": 0.19,
}
## Where each sight's base actually contacts the gun (measured from the mesh).
const OPTIC_RAIL_Y: Dictionary = {
	"AR15": 0.078,
	"Pistol": 0.085,
	"Rifle": 0.238,
	"Shotgun": 0.075,
	"Deagle": 0.045,
	"Sniper": 0.16,
}
## Fore/aft position of the optic on each model.
const OPTIC_RAIL_Z: Dictionary = {
	"AR15": -0.085,
	"Pistol": -0.055,
	"Rifle": -0.02,
	"Shotgun": -0.22,
	"Deagle": -0.18,
	"Sniper": -0.55,
}



# --------------------------------------------------------------------------- #
# Attachment view-model construction
# --------------------------------------------------------------------------- #
func _build_attachment_models() -> void:
	_att_mats = {
		"metal": _att_material(Color(0.10, 0.115, 0.13), 0.88, 0.3),
		"polymer": _att_material(Color(0.045, 0.05, 0.055), 0.05, 0.75),
		"detail": _att_material(Color(0.24, 0.27, 0.30), 0.9, 0.28),
		"dark": _att_material(Color(0.012, 0.018, 0.024), 0.2, 0.9),
		"glass": _att_material(Color(0.05, 0.12, 0.16), 0.35, 0.08,
				Color(0.12, 0.30, 0.38), 0.7),
		"red": _att_material(Color(1.0, 0.10, 0.06), 0.0, 0.3,
				Color(1.0, 0.03, 0.02), 3.0),
	}
	for i: int in range(WEAPON_MODELS.size()):
		var model_name: String = WEAPON_MODELS[i]
		var group: Node3D = _view_kick.get_node_or_null(model_name) as Node3D
		if group == null:
			continue
		var rig: Node3D = Node3D.new()
		rig.name = "AttachmentVisuals"
		group.add_child(rig)
		_att_rigs[model_name] = rig

		var muzzle: Node3D = group.get_node_or_null("Muzzle") as Node3D
		if muzzle != null:
			_muzzle_base_pos[model_name] = muzzle.position
			_build_muzzle_models(model_name, muzzle)
		_build_barrel_models(model_name, rig, i)
		_build_optic_models(model_name, rig)
		_build_stock_models(model_name, rig, i)


func _att_material(color: Color, metallic: float, roughness: float,
		emission: Color = Color.BLACK, emission_energy: float = 0.0) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission
		mat.emission_energy = emission_energy
	return mat


func _att_group(model: String, slot: int, option: int) -> Node3D:
	var key: String = "%s:%d:%d" % [model, slot, option]
	if _att_groups.has(key):
		return _att_groups[key] as Node3D
	var rig: Node3D = _att_rigs.get(model) as Node3D
	if rig == null:
		return null
	var group: Node3D = Node3D.new()
	group.name = "Slot%d_Option%d" % [slot, option]
	group.visible = false
	rig.add_child(group)
	_att_groups[key] = group
	return group


func _muzzle_group(model: String, option: int) -> Node3D:
	var key: String = "%s:muzzle:%d" % [model, option]
	if _muzzle_groups.has(key):
		return _muzzle_groups[key] as Node3D
	var muzzle: Node3D = _view_kick.get_node_or_null("%s/Muzzle" % model) as Node3D
	if muzzle == null:
		return null
	var group: Node3D = Node3D.new()
	group.name = "Attachment%d" % option
	group.visible = false
	muzzle.add_child(group)
	_muzzle_groups[key] = group
	return group


func _make_box(parent: Node3D, name: String, size: Vector3, pos: Vector3,
		mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _make_cyl(parent: Node3D, name: String, radius: float, height: float,
		pos: Vector3, mat: Material, rot: Vector3 = Vector3(-PI / 2.0, 0.0, 0.0),
		capped: bool = true) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 14
	mesh.cap_top = capped
	mesh.cap_bottom = capped
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _build_barrel_models(model: String, _rig: Node3D, _slot: int) -> void:
	var specs: Array = []
	## Downloaded GLB guns already carry a finished factory barrel: option 0
	## must add no geometry at all (a second sleeve read as a floating pipe),
	## and the two custom barrels clamp onto the measured muzzle axis.
	var stock_barrel: bool = model == "Shotgun" or model == "Deagle" or model == "Sniper"
	match model:
		"AR15":
			specs = [
				[0.018, 0.28, Vector3(0.0, 0.01, -0.62)],
				[0.018, 0.38, Vector3(0.0, 0.01, -0.67)],
				[0.019, 0.18, Vector3(0.0, 0.01, -0.59)],
			]
		"Pistol":
			specs = [
				[0.014, 0.05, Vector3(0.0, 0.035, -0.205)],
				[0.014, 0.09, Vector3(0.0, 0.035, -0.225)],
				[0.015, 0.03, Vector3(0.0, 0.035, -0.19)],
			]
		"Shotgun":
			specs = [
				[0.030, 0.18, Vector3(0.0, 0.06, -0.54)],
				[0.034, 0.06, Vector3(0.0, 0.06, -0.435)],
			]
		"Deagle":
			specs = [
				[0.020, 0.10, Vector3(0.0, 0.08, -0.505)],
				[0.023, 0.04, Vector3(0.0, 0.08, -0.45)],
			]
		"Sniper":
			specs = [
				[0.024, 0.17, Vector3(-0.0054, 0.0967, -0.665)],
				[0.027, 0.05, Vector3(-0.0054, 0.0967, -0.575)],
			]
		_:
			# AK barrel axis is y=0.20, radius ~0.014 (measured from the mesh).
			# These sleeves sit directly on the real barrel; the extended one
			# continues forward from the factory muzzle at z=-0.41.
			specs = [
				[0.017, 0.05, Vector3(0.0, 0.20, -0.395)],
				[0.016, 0.15, Vector3(0.0, 0.20, -0.47)],
				[0.019, 0.035, Vector3(0.0, 0.20, -0.385)],
			]
	for i: int in range(specs.size()):
		var option: int = i + 1 if stock_barrel else i
		var group: Node3D = _att_group(model, 0, option)
		if group == null:
			continue
		var spec: Array = specs[i]
		_make_cyl(group, "Barrel", float(spec[0]), float(spec[1]), spec[2],
				_att_mats["metal"])
		if not stock_barrel and option == 1:
			_make_cyl(group, "BarrelRing", float(spec[0]) + 0.004, 0.012,
					spec[2] + Vector3(0.0, 0.0, -float(spec[1]) * 0.35),
					_att_mats["detail"])


func _build_muzzle_models(model: String, _muzzle: Node3D) -> void:
	var radius: float = 0.016
	match model:
		"AR15": radius = 0.028
		"Pistol": radius = 0.018
		"Shotgun": radius = 0.030
		"Deagle": radius = 0.022
		"Sniper": radius = 0.020
	var mat_dark: Material = _att_mats["dark"]
	var mat_detail: Material = _att_mats["detail"]

	# Option 0 is "no muzzle device" — deliberately build NOTHING here.
	# A default-visible hider cylinder made every gun look like it was wearing
	# an attachment even with the stock configuration.
	# (AR15's factory flash hider is a separate base part in ATT_BASE_PARTS.)

	var comp: Node3D = _muzzle_group(model, 1)
	if comp != null:
		_make_box(comp, "Compensator", Vector3(radius * 2.2, radius * 2.2, 0.075),
				Vector3.ZERO, mat_detail)
		for i: int in range(3):
			_make_box(comp, "Port%d" % i,
					Vector3(radius * 1.5, 0.006, 0.012),
					Vector3(0.0, radius + 0.002, -0.024 + float(i) * 0.024), mat_dark)

	var hider: Node3D = _muzzle_group(model, 2)
	if hider != null:
		_make_cyl(hider, "Body", radius * 0.92, 0.04, Vector3.ZERO, mat_detail)
		for i: int in range(3):
			var ang: float = TAU * float(i) / 3.0
			var off: Vector3 = Vector3(cos(ang), sin(ang), 0.0) * radius * 0.72
			_make_box(hider, "Prong%d" % i, Vector3(0.008, 0.008, 0.052),
					off + Vector3(0.0, 0.0, -0.045), mat_detail)

	# Option 3: suppressor. Closed cylinder with a stepped front baffle.
	var sup: Node3D = _muzzle_group(model, 3)
	if sup != null:
		var axis_rot: Vector3 = Vector3(-PI / 2.0, 0.0, 0.0)
		_make_cyl(sup, "Tube", radius * 1.32, 0.17,
				Vector3(0.0, 0.0, -0.055), mat_dark, axis_rot, true)
		_make_cyl(sup, "FrontBaffle", radius * 1.46, 0.018,
				Vector3(0.0, 0.0, -0.145), mat_detail, axis_rot, true)
		_make_cyl(sup, "RearCollar", radius * 1.42, 0.014,
				Vector3(0.0, 0.0, 0.018), mat_detail, axis_rot, true)


# --------------------------------------------------------------------------- #
# Factory muzzle (M24)
# --------------------------------------------------------------------------- #
## The M24 GLB ends in a chunky dark muzzle block that, seen from first person,
## reads as a loose attachment hanging off the barrel. The whole rifle is one
## merged mesh, so it cannot be hidden as a node: every triangle in front of
## this plane is dropped at load time and replaced by a clean factory muzzle.
const SNIPER_CUT_Z: float = 0.405
const SNIPER_TIP_Z: float = 0.525
const SNIPER_MODEL_SCALE: float = 0.9
const SNIPER_MODEL_OFFSET: Vector3 = Vector3(0.0, -0.05, -0.12)


func _build_factory_muzzle() -> void:
	var group: Node3D = _view_kick.get_node_or_null("Sniper") as Node3D
	if group == null:
		return
	var model: Node3D = group.get_node_or_null("Model") as Node3D
	if model == null:
		return
	_trim_model_front(model, SNIPER_CUT_Z)

	# Rebuild the last few centimetres of barrel: same flat colours and the same
	# 0.038 m profile as the GLB tube (anything fatter reads as a bolted-on box),
	# with a thin crown ring and a bored muzzle face.
	var mat_body: Material = _att_material(Color(0.638, 0.7048, 0.7544), 0.0, 0.95)
	var mat_ring: Material = _att_material(Color(0.5457, 0.6059, 0.6472), 0.05, 0.9)
	var mat_bore: Material = _att_material(Color(0.025, 0.03, 0.035), 0.2, 0.85)
	var axis: Vector2 = Vector2(-0.0054, 0.0967)
	var z_back: float = _sniper_z(SNIPER_CUT_Z - 0.004)
	var z_tip: float = _sniper_z(SNIPER_TIP_Z)
	_make_box(group, "FactoryBarrel", Vector3(0.0354, 0.0354, absf(z_tip - z_back)),
			Vector3(axis.x, axis.y, (z_back + z_tip) * 0.5), mat_body)
	_make_box(group, "FactoryCollar", Vector3(0.0386, 0.0386, 0.010),
			Vector3(axis.x, axis.y, z_back + 0.005), mat_ring)
	_make_box(group, "FactoryCrown", Vector3(0.0378, 0.0378, 0.014),
			Vector3(axis.x, axis.y, z_tip + 0.007), mat_ring)
	_make_box(group, "FactoryBore", Vector3(0.0115, 0.0115, 0.004),
			Vector3(axis.x, axis.y, z_tip + 0.0005), mat_bore)


## Model space -> the Sniper view-model group's local space.
func _sniper_z(model_z: float) -> float:
	return -SNIPER_MODEL_SCALE * model_z + SNIPER_MODEL_OFFSET.z


func _trim_model_front(root: Node3D, cut_z: float) -> void:
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(root, meshes)
	for mi: MeshInstance3D in meshes:
		var mesh: ArrayMesh = mi.mesh as ArrayMesh
		if mesh == null:
			continue
		var to_root: Transform3D = Transform3D.IDENTITY
		var cur: Node = mi
		while cur != null and cur != root:
			if cur is Node3D:
				to_root = (cur as Node3D).transform * to_root
			cur = cur.get_parent()
		var rebuilt: ArrayMesh = ArrayMesh.new()
		var trimmed: bool = false
		for s: int in range(mesh.get_surface_count()):
			var arrays: Array = mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if index.is_empty():
				index.resize(verts.size())
				for i: int in range(verts.size()):
					index[i] = i
			var keep: PackedInt32Array = PackedInt32Array()
			for t: int in range(index.size() / 3):
				var ia: int = index[t * 3]
				var ib: int = index[t * 3 + 1]
				var ic: int = index[t * 3 + 2]
				var centre: Vector3 = (to_root * verts[ia] + to_root * verts[ib]
						+ to_root * verts[ic]) / 3.0
				if centre.z <= cut_z:
					keep.append(ia)
					keep.append(ib)
					keep.append(ic)
			if keep.size() != index.size():
				trimmed = true
			arrays[Mesh.ARRAY_INDEX] = keep
			rebuilt.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			rebuilt.surface_set_material(rebuilt.get_surface_count() - 1,
					mesh.surface_get_material(s))
		if trimmed:
			mi.mesh = rebuilt


func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for c: Node in node.get_children():
		_collect_meshes(c, out)


func _build_optic_models(model: String, _rig: Node3D) -> void:
	var axis_y: float = float(OPTIC_AXIS_Y.get(model, 0.125))
	var rail_y: float = float(OPTIC_RAIL_Y.get(model, 0.078))
	var z: float = float(OPTIC_RAIL_Z.get(model, -0.085))
	var mount_h: float = maxf(0.02, axis_y - rail_y)
	var mat_dark: Material = _att_mats["dark"]
	var mat_detail: Material = _att_mats["detail"]
	var is_ak: bool = (model == "Rifle")

	# --- Red dot: open housing bolted to the rail, no lens disc in front of
	# the eye. The reticle itself is drawn in screen space while aiming. ---
	var dot: Node3D = _att_group(model, 2, 1)
	if dot != null:
		var mw: float = 0.046 if is_ak else 0.050
		var pd: float = 0.024 if is_ak else 0.028
		_make_box(dot, "Mount", Vector3(mw, mount_h, 0.090),
				Vector3(0.0, rail_y + mount_h * 0.5, z + 0.020), mat_detail)
		_make_box(dot, "LeftPlate", Vector3(0.009, 0.052, pd),
				Vector3(-0.028, axis_y + 0.004, z), mat_detail)
		_make_box(dot, "RightPlate", Vector3(0.009, 0.052, pd),
				Vector3(0.028, axis_y + 0.004, z), mat_detail)
		_make_box(dot, "TopPlate", Vector3(0.065, 0.009, pd),
				Vector3(0.0, axis_y + 0.032, z), mat_detail)
		_make_box(dot, "FrontBridge", Vector3(0.065, 0.012, 0.008),
				Vector3(0.0, axis_y + 0.026, z - pd * 0.5), mat_detail)
		_make_sphere(dot, "Emitter", 0.0035,
				Vector3(0.0, axis_y, z - 0.012), _att_mats["red"])

	# --- 3x scope: closed, solid tube with real rings and turret. The whole
	# 3D optic is hidden while ADS (the screen-space reticle takes over), so
	# capped ends can never block the sight picture — they only make the
	# hip-fire model look complete instead of like an open, clipped pipe. ---
	var scope: Node3D = _att_group(model, 2, 2)
	if scope != null:
		var axis_rot: Vector3 = Vector3(-PI / 2.0, 0.0, 0.0)
		# Main tube: capped at both ends so no background shows through.
		_make_cyl(scope, "Tube", 0.021, 0.190,
				Vector3(0.0, axis_y, z - 0.020), mat_detail, axis_rot, true)
		# Bell (objective) at the front with a recessed glass lens face.
		_make_cyl(scope, "Objective", 0.028, 0.040,
				Vector3(0.0, axis_y, z - 0.134), mat_detail, axis_rot, true)
		_make_cyl(scope, "ObjectiveGlass", 0.024, 0.002,
				Vector3(0.0, axis_y, z - 0.155), _att_mats["glass"], axis_rot, true)
		_make_cyl(scope, "ObjectiveLip", 0.030, 0.006,
				Vector3(0.0, axis_y, z - 0.157), mat_dark, axis_rot, true)
		# Eyepiece at the rear, also capped so it does not look sawed off.
		_make_cyl(scope, "Eyepiece", 0.024, 0.028,
				Vector3(0.0, axis_y, z + 0.086), mat_detail, axis_rot, true)
		_make_cyl(scope, "EyepieceGlass", 0.020, 0.002,
				Vector3(0.0, axis_y, z + 0.101), _att_mats["glass"], axis_rot, true)
		# Two thin rings with short feet replace the old fat black base block;
		# the feet stop at the tube surface and the rings wrap around it.
		for i: int in range(2):
			var rz: float = z - 0.055 + float(i) * 0.085
			_make_cyl(scope, "Ring%d" % i, 0.026, 0.011,
					Vector3(0.0, axis_y, rz), mat_dark, axis_rot, true)
			var foot_h: float = axis_y - 0.024 - rail_y
			_make_box(scope, "RingFoot%d" % i,
					Vector3(0.040 if is_ak else 0.046, foot_h, 0.016),
					Vector3(0.0, rail_y + foot_h * 0.5, rz), mat_detail)
		# Slim Picatinny clamp on the rail instead of a solid slab.
		_make_box(scope, "RailClamp", Vector3(0.044 if is_ak else 0.050, 0.012, 0.150),
				Vector3(0.0, rail_y + 0.006, z + 0.010), mat_dark)
		_make_cyl(scope, "Turret", 0.012, 0.022,
				Vector3(0.0, axis_y + 0.028, z - 0.020), mat_detail, Vector3.ZERO, true)
		_make_box(scope, "TurretCap", Vector3(0.030, 0.006, 0.030),
				Vector3(0.0, axis_y + 0.042, z - 0.020), mat_dark)

	# --- 4x scope: visibly longer and wider than the 3x, blue-coated glass.
	# Like the 3x it is hidden during ADS; the screen overlay supplies the
	# reticle so no capped geometry can ever block the sight picture. ---
	var s4: Node3D = _att_group(model, 2, 3)
	if s4 != null:
		var rot4: Vector3 = Vector3(-PI / 2.0, 0.0, 0.0)
		_make_cyl(s4, "Tube", 0.025, 0.250,
				Vector3(0.0, axis_y, z - 0.035), mat_detail, rot4, true)
		_make_cyl(s4, "Objective", 0.034, 0.052,
				Vector3(0.0, axis_y, z - 0.180), mat_detail, rot4, true)
		_make_cyl(s4, "ObjectiveGlass", 0.029, 0.002,
				Vector3(0.0, axis_y, z - 0.208), _att_mats["glass"], rot4, true)
		_make_cyl(s4, "ObjectiveLip", 0.036, 0.007,
				Vector3(0.0, axis_y, z - 0.210), mat_dark, rot4, true)
		_make_cyl(s4, "Eyepiece", 0.029, 0.034,
				Vector3(0.0, axis_y, z + 0.108), mat_detail, rot4, true)
		for i: int in range(2):
			var rz4: float = z - 0.085 + float(i) * 0.120
			_make_cyl(s4, "Ring%d" % i, 0.031, 0.012,
					Vector3(0.0, axis_y, rz4), mat_dark, rot4, true)
			var foot4: float = maxf(0.015, axis_y - 0.028 - rail_y)
			_make_box(s4, "RingFoot%d" % i,
					Vector3(0.048 if is_ak else 0.052, foot4, 0.018),
					Vector3(0.0, rail_y + foot4 * 0.5, rz4), mat_detail)
		_make_cyl(s4, "Turret", 0.014, 0.026,
				Vector3(0.0, axis_y + 0.032, z - 0.035), mat_detail, Vector3.ZERO, true)


func _make_sphere(parent: Node3D, name: String, radius: float,
		pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 10
	mesh.rings = 6
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _build_stock_models(model: String, _rig: Node3D, _slot: int) -> void:
	var mat_poly: Material = _att_mats["polymer"]
	var mat_detail: Material = _att_mats["detail"]

	var tactical: Node3D = _att_group(model, 3, 1)
	if tactical != null:
		if model == "Pistol":
			_make_box(tactical, "Grip", Vector3(0.074, 0.195, 0.092),
					Vector3(0.0, -0.165, 0.055), mat_poly,
					Vector3(-0.22, 0.0, 0.0))
			for i: int in range(4):
				_make_box(tactical, "Ridge%d" % i, Vector3(0.076, 0.006, 0.086),
						Vector3(0.0, -0.11 - float(i) * 0.028, 0.055), mat_detail)
		elif model == "Rifle":
			_make_box(tactical, "StockBody", Vector3(0.050, 0.075, 0.15),
					Vector3(0.0, 0.20, 0.30), mat_poly)
			_make_box(tactical, "Buttpad", Vector3(0.060, 0.095, 0.020),
					Vector3(0.0, 0.20, 0.38), mat_detail)
		elif model == "Shotgun" or model == "Deagle":
			_make_box(tactical, "StockBody", Vector3(0.055, 0.070, 0.12),
					Vector3(0.0, -0.02, 0.06), mat_poly)
			_make_box(tactical, "Buttpad", Vector3(0.065, 0.085, 0.018),
					Vector3(0.0, -0.02, 0.12), mat_detail)
		elif model == "Sniper":
			_make_box(tactical, "StockBody", Vector3(0.060, 0.085, 0.16),
					Vector3(0.0, -0.05, -0.28), mat_poly)
			_make_box(tactical, "Buttpad", Vector3(0.070, 0.100, 0.020),
					Vector3(0.0, -0.05, -0.36), mat_detail)
		else:
			_make_box(tactical, "TopRail", Vector3(0.075, 0.012, 0.17),
					Vector3(0.0, 0.045, 0.33), mat_detail)
			_make_box(tactical, "BottomRail", Vector3(0.075, 0.012, 0.17),
					Vector3(0.0, -0.065, 0.33), mat_detail)
			_make_box(tactical, "Buttpad", Vector3(0.082, 0.14, 0.025),
					Vector3(-0.01, -0.01, 0.42), mat_poly)

	var light: Node3D = _att_group(model, 3, 2)
	if light != null:
		if model == "Pistol":
			_make_box(light, "LightGrip", Vector3(0.060, 0.15, 0.078),
					Vector3(0.0, -0.145, 0.055), mat_poly,
					Vector3(-0.20, 0.0, 0.0))
		elif model == "Rifle":
			_make_box(light, "LightStock", Vector3(0.046, 0.060, 0.11),
					Vector3(0.0, 0.20, 0.30), mat_poly)
		elif model == "Shotgun" or model == "Deagle":
			_make_box(light, "LightStock", Vector3(0.050, 0.060, 0.10),
					Vector3(0.0, -0.02, 0.06), mat_poly)
		elif model == "Sniper":
			_make_box(light, "LightStock", Vector3(0.052, 0.070, 0.13),
					Vector3(0.0, -0.05, -0.28), mat_poly)
		else:
			_make_box(light, "LightStock", Vector3(0.055, 0.09, 0.12),
					Vector3(0.0, -0.01, 0.30), mat_poly)
			_make_box(light, "Buttpad", Vector3(0.068, 0.11, 0.02),
					Vector3(-0.01, -0.01, 0.37), mat_detail)


func _refresh_attachment_models(slot: int) -> void:
	if _att_rigs.is_empty() or slot < 0 or slot >= WEAPON_MODELS.size():
		return
	var model_name: String = WEAPON_MODELS[slot]
	var barrel_opt: int = _attachments[slot][0]
	var optic_opt: int = _attachments[slot][2]
	var stock_opt: int = _attachments[slot][3]

	_set_base_parts(model_name, "barrel", false)
	_set_base_parts(model_name, "optic", optic_opt == 0)
	_set_base_parts(model_name, "stock", stock_opt == 0)

	var max_options: int = 0
	for opts: Array in ATT_OPTIONS:
		max_options = maxi(max_options, opts.size())
	for at_slot: int in range(ATT_SLOT_NAMES.size()):
		var selected: int = _attachments[slot][at_slot]
		for option: int in range(max_options):
			var group: Node3D = _att_groups.get("%s:%d:%d" % [model_name, at_slot, option]) as Node3D
			if group != null:
				group.visible = option == selected
	for option: int in range(max_options):
		var mg: Node3D = _muzzle_groups.get("%s:muzzle:%d" % [model_name, option]) as Node3D
		if mg != null:
			mg.visible = option == _attachments[slot][1]

	var muzzle: Node3D = _view_kick.get_node_or_null("%s/Muzzle" % model_name) as Node3D
	if muzzle != null and _muzzle_base_pos.has(model_name):
		var deltas: Array = ATT_MUZZLE_DELTA.get(model_name, [0.0, 0.0, 0.0])
		muzzle.position = (_muzzle_base_pos[model_name] as Vector3) + \
				Vector3(0.0, 0.0, float(deltas[barrel_opt]))
	_update_optic_overlay()
	_update_ads_optic_visibility()


# --- Screen-space optic reticles ------------------------------------------ #
## ADS reticles are drawn in UI space so they are ALWAYS dead centre and can
## never be clipped by the camera near plane. The 3D sight housing stays on the
## gun for hip fire; while aiming it is hidden so no solid geometry blocks the
## sight picture.
func _build_optic_overlay() -> void:
	_optic_layer = CanvasLayer.new()
	_optic_layer.name = "OpticOverlay"
	# Below the HUD (layer 1): the sniper scope paints the whole screen black,
	# and the ammo / hint readouts must stay readable on top of it.
	_optic_layer.layer = 0
	add_child(_optic_layer)
	_optic_overlay = Control.new()
	_optic_overlay.name = "Reticle"
	_optic_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_optic_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_optic_overlay.draw.connect(_draw_optic_overlay)
	# Window / resolution changes resize the control; without this the scope
	# picture would stay drawn at the old radius.
	_optic_overlay.resized.connect(_optic_overlay.queue_redraw)
	_optic_layer.add_child(_optic_overlay)
	_optic_layer.visible = false


func _update_optic_overlay() -> void:
	if _optic_layer == null or _optic_overlay == null:
		return
	var opt: int = _attachments[current_slot][2]
	# Factory-scope rifles (M24) get a full scope picture instead of a red-dot /
	# 3x reticle: the view-model is hidden and the whole lens is drawn here.
	var builtin_scope: bool = opt == 0 and has_builtin_scope(current_slot)
	var show: bool
	if builtin_scope:
		show = _scope_hidden and not is_reloading and not is_inspecting
	else:
		show = _aiming and opt > 0 and not is_reloading and not is_inspecting
	_optic_layer.visible = show
	if show:
		_optic_overlay.queue_redraw()


func _draw_optic_overlay() -> void:
	if _optic_overlay == null:
		return
	var opt: int = _attachments[current_slot][2]
	var c: Vector2 = _optic_overlay.size * 0.5
	# Factory scope (M24): a real scope picture — solid black surround, glass
	# vignette and a duplex mil-dot reticle. The rifle itself is hidden while
	# this is on screen, so nothing can ever clip into the sight picture.
	if opt == 0 and has_builtin_scope(current_slot):
		_draw_scope_picture(c)
		return
	if opt == 1:
		# Red-dot housing silhouette: a thin tube rim that reads as a real
		# sight while leaving the sight picture completely clear.
		var r: float = minf(_optic_overlay.size.x, _optic_overlay.size.y) * 0.26
		_optic_overlay.draw_arc(c, r + 6.0, 0.0, TAU, 72,
				Color(0.015, 0.019, 0.024, 0.92), 14.0, true)
		_optic_overlay.draw_arc(c, r - 3.0, 0.0, TAU, 72,
				Color(0.20, 0.24, 0.26, 0.70), 2.0, true)
		_optic_overlay.draw_circle(c, r - 11.0, Color(0.34, 0.52, 0.62, 0.045))
		_optic_overlay.draw_circle(c, 6.0, Color(1.0, 0.08, 0.04, 0.22))
		_optic_overlay.draw_circle(c, 2.2, Color(1.0, 0.16, 0.08, 0.95))
	elif opt == 2:
		# Black scope ring around a clear sight picture, plus a fine mil-dot
		# crosshair. This is the visual signature of the 3x optic.
		var r: float = minf(_optic_overlay.size.x, _optic_overlay.size.y) * 0.39
		_optic_overlay.draw_arc(c, r, 0.0, TAU, 96,
				Color(0.005, 0.007, 0.010, 0.97), 120.0, true)
		_optic_overlay.draw_arc(c, r - 58.0, 0.0, TAU, 96,
				Color(0.16, 0.19, 0.20, 0.80), 2.0, true)
		var inner: float = 11.0
		var outer: float = r - 66.0
		var col: Color = Color(0.02, 0.025, 0.03, 0.92)
		_optic_overlay.draw_line(c + Vector2(inner, 0.0), c + Vector2(outer, 0.0), col, 2.0)
		_optic_overlay.draw_line(c - Vector2(inner, 0.0), c - Vector2(outer, 0.0), col, 2.0)
		_optic_overlay.draw_line(c + Vector2(0.0, inner), c + Vector2(0.0, outer), col, 2.0)
		_optic_overlay.draw_line(c - Vector2(0.0, inner), c - Vector2(0.0, outer), col, 2.0)
		for i: int in range(1, 5):
			var d: float = inner + (outer - inner) * float(i) / 5.0
			for sign: int in [-1, 1]:
				_optic_overlay.draw_circle(c + Vector2(0.0, float(sign) * d), 2.0, col)
				_optic_overlay.draw_circle(c + Vector2(float(sign) * d, 0.0), 2.0, col)
		_optic_overlay.draw_circle(c, 1.5, col)
	elif opt == 3:
		# 4x: heavier tube shadow, tighter eye box and a fine milled reticle.
		var r4: float = minf(_optic_overlay.size.x, _optic_overlay.size.y) * 0.44
		_optic_overlay.draw_arc(c, r4, 0.0, TAU, 96,
				Color(0.004, 0.006, 0.009, 0.98), 150.0, true)
		_optic_overlay.draw_arc(c, r4 - 76.0, 0.0, TAU, 96,
				Color(0.14, 0.20, 0.25, 0.85), 2.0, true)
		var col4: Color = Color(0.02, 0.03, 0.035, 0.95)
		var inner4: float = 14.0
		var outer4: float = r4 - 84.0
		_optic_overlay.draw_line(c + Vector2(inner4, 0.0), c + Vector2(outer4, 0.0), col4, 1.5)
		_optic_overlay.draw_line(c - Vector2(inner4, 0.0), c - Vector2(outer4, 0.0), col4, 1.5)
		_optic_overlay.draw_line(c + Vector2(0.0, inner4), c + Vector2(0.0, outer4), col4, 1.5)
		_optic_overlay.draw_line(c - Vector2(0.0, inner4), c - Vector2(0.0, outer4), col4, 1.5)
		for i: int in range(1, 6):
			var d4: float = inner4 + (outer4 - inner4) * float(i) / 6.0
			for sign: int in [-1, 1]:
				_optic_overlay.draw_circle(c + Vector2(0.0, float(sign) * d4), 1.8, col4)
				_optic_overlay.draw_circle(c + Vector2(float(sign) * d4, 0.0), 1.8, col4)
		_optic_overlay.draw_circle(c, 1.2, col4)


## Full-screen scope picture for rifles with a factory optic (M24). Drawn in UI
## space so the lens, the black surround and the reticle can never be clipped
## by the camera near plane.
func _draw_scope_picture(c: Vector2) -> void:
	var vp: Vector2 = _optic_overlay.size
	var r: float = minf(vp.x, vp.y) * 0.435
	var black: Color = Color(0.003, 0.005, 0.007, 1.0)
	# 1) Everything outside the lens is solid black. Four rects cover the bulk,
	#    a fat annulus fills the corner wedges they cannot reach.
	var corner: float = Vector2(vp.x - c.x, vp.y - c.y).length()
	var spread: float = corner - r + 4.0
	_optic_overlay.draw_arc(c, r + spread * 0.5, 0.0, TAU, 128, black, spread, true)
	_optic_overlay.draw_rect(Rect2(0.0, 0.0, vp.x, c.y - r), black)
	_optic_overlay.draw_rect(Rect2(0.0, c.y + r, vp.x, vp.y - c.y - r), black)
	_optic_overlay.draw_rect(Rect2(0.0, c.y - r, c.x - r, r * 2.0), black)
	_optic_overlay.draw_rect(Rect2(c.x + r, c.y - r, vp.x - c.x - r, r * 2.0), black)
	# 2) Tube interior: a stepped shadow that fades inward, plus a faint lens
	#    tint and one soft highlight on the glass edge.
	_optic_overlay.draw_arc(c, r - 1.0, 0.0, TAU, 160, black, 2.0, true)
	for i: int in range(4):
		var inset: float = 5.0 + float(i) * 12.0
		var shade: float = 0.32 * (1.0 - float(i) / 4.0)
		_optic_overlay.draw_arc(c, r - inset, 0.0, TAU, 160,
				Color(0.0, 0.0, 0.0, shade), 24.0, true)
	_optic_overlay.draw_circle(c, r - 46.0, Color(0.34, 0.55, 0.62, 0.045))
	_optic_overlay.draw_arc(c, r - 3.0, 0.0, TAU, 160,
			Color(0.62, 0.70, 0.74, 0.07), 2.0, true)
	# 3) Duplex mil-dot reticle: fine cross in the middle, heavy posts outside.
	var ink: Color = Color(0.008, 0.010, 0.013, 0.95)
	var halo: Color = Color(0.0, 0.0, 0.0, 0.22)
	var fine: float = r * 0.62
	var post_end: float = r - 8.0
	for dir: Vector2 in [Vector2(1.0, 0.0), Vector2(-1.0, 0.0),
			Vector2(0.0, 1.0), Vector2(0.0, -1.0)]:
		# Soft halo keeps the hairline readable over both bright floor and dark
		# ceiling, the way a real etched reticle is never washed out.
		_optic_overlay.draw_line(c, c + dir * fine, halo, 4.0, true)
		_optic_overlay.draw_line(c, c + dir * fine, ink, 1.5, true)
		_optic_overlay.draw_line(c + dir * fine, c + dir * post_end, ink, 4.2, true)
	for i: int in range(1, 6):
		var d: float = fine * float(i) / 6.0
		var dot: float = 1.8 if i % 2 == 0 else 1.5
		_optic_overlay.draw_circle(c + Vector2(0.0, d), dot, ink)
		_optic_overlay.draw_circle(c + Vector2(0.0, -d), dot, ink)
		if i < 5:
			_optic_overlay.draw_circle(c + Vector2(d, 0.0), 1.4, ink)
			_optic_overlay.draw_circle(c + Vector2(-d, 0.0), 1.4, ink)
	# 4) Centre aiming dot: dark ring so it stays visible on a red plate.
	_optic_overlay.draw_circle(c, 3.0, Color(0.0, 0.0, 0.0, 0.55))
	_optic_overlay.draw_circle(c, 1.5, Color(0.75, 0.06, 0.03, 0.95))


func _update_ads_optic_visibility() -> void:
	if _att_groups.is_empty():
		return
	var model_name: String = WEAPON_MODELS[current_slot]
	var selected: int = _attachments[current_slot][2]
	for opt: int in [1, 2, 3]:
		var group: Node3D = _att_groups.get("%s:2:%d" % [model_name, opt]) as Node3D
		if group != null:
			group.visible = (selected == opt) and not (_aiming and selected > 0)
	# Factory-scope rifles: looking through the glass means the whole rifle is
	# out of the way. Hiding it here (not in _aim_input) keeps the state correct
	# across weapon swaps, reloads and reload-cancel.
	var body: Node3D = _view_kick.get_node_or_null(model_name) as Node3D
	if body != null:
		var scoped: bool = _scope_hidden and has_builtin_scope(current_slot) \
				and not is_reloading and not is_inspecting
		body.visible = not scoped


func _set_base_parts(model: String, category: String, visible: bool) -> void:
	var parts_dict: Dictionary = ATT_BASE_PARTS.get(model, {})
	var parts: Array = parts_dict.get(category, [])
	for node_name: String in parts:
		var node: Node = _view_kick.get_node_or_null("%s/%s" % [model, node_name])
		if node != null:
			node.visible = visible


## Slots the player actually owns and carried into this raid. Only these can be
## selected — the other view-models still exist but are unreachable.
var carried_slots: Array[int] = [0, 1, 2, 3, 4, 5]


## Restricts the usable guns to the carried list and equips the first one.
## Called by RunState.apply_to() on deploy and on returning to the range.
func set_carried_slots(slots: Array[int]) -> void:
	var clean: Array[int] = []
	for s: int in slots:
		if s >= 0 and s < _slot_config.size() and not clean.has(s):
			clean.append(s)
	# Packing nothing is intentional: deploy with the knife instead. This used
	# to expand to "all six guns", which silently gave away the whole arsenal.
	if clean.is_empty():
		carried_slots = []
		_enter_unarmed()
		return
	var leaving_knife: bool = _unarmed
	carried_slots = clean
	if leaving_knife:
		_exit_unarmed()
	if leaving_knife or not carried_slots.has(current_slot):
		# Re-applying the slot restores the gun's visibility after knife mode.
		_apply_slot(carried_slots[0])
	else:
		# Same gun held, but the packed set changed — refresh the HUD's 1/2 read.
		_emit_weapon_changed()


## Holster the current gun and draw the tactical knife. Available at any time
## — running dry no longer forces the player to strip every gun out of the
## loadout first. The carried list is untouched, so any packed gun can be drawn
## again with its slot key, the wheel or a click on the loadout panel.
func draw_knife() -> void:
	if _unarmed or is_reloading or is_inspecting:
		# Reload is a coroutine that settles ammo at the end; holstering
		# mid-swap would let it spend rounds behind the knife's back.
		return
	if current_slot >= 0 and current_slot < _ammo_slots.size():
		_ammo_slots[current_slot] = ammo
	if current_slot >= 0 and current_slot < _auto_slots.size():
		_auto_slots[current_slot] = is_auto
	_enter_unarmed()


## Leave knife mode. Kept separate so every exit path hides the blade and emits
## the same typed signal (HUD listens to it to restore the gun panel).
func _exit_unarmed() -> void:
	if not _unarmed:
		return
	_unarmed = false
	if _knife != null:
		_knife.visible = false
	unarmed_changed.emit(false)


## Enter knife-only mode: hide every gun model, draw the blade and drop any
## sight picture. Safe to call repeatedly.
func _enter_unarmed() -> void:
	if _unarmed:
		unarmed_changed.emit(true)
		return
	_unarmed = true
	_cancel_aim()
	is_reloading = false
	is_inspecting = false
	for model: String in WEAPON_MODELS:
		var group: Node3D = _view_kick.get_node_or_null(model) as Node3D
		if group != null:
			group.visible = false
	if _knife != null:
		_knife.visible = true
	_reset_knife_pose()
	_melee_timer = 0.0
	_melee_swing = -1.0
	_melee_combo = 0
	_melee_anim = 0
	_melee_combo_hold = 0.0
	_bloom = 0.0
	_spray_index = 0
	_kick_rot = Vector3.ZERO
	_kick_pos = Vector3.ZERO
	if _view_kick != null:
		_view_kick.position = Vector3.ZERO
		_view_kick.rotation = Vector3.ZERO
	position = _base_pos
	rotation = _base_rot
	unarmed_changed.emit(true)


## Snap out of ADS (and out of the M24 scope) without an animation, so the
## knife never inherits the rifle's zoomed FOV or shouldered pose.
func _cancel_aim() -> void:
	var was_aiming: bool = _aiming or _scope_hidden
	_aiming = false
	_scope_hidden = false
	_update_optic_overlay()
	_update_ads_optic_visibility()
	if _camera != null:
		_camera.fov = _base_fov
	position = _base_pos
	rotation = _base_rot
	if was_aiming:
		aim_state_changed.emit(false)


func is_carried(slot: int) -> bool:
	return carried_slots.has(slot)


## How many guns the player actually packed (1..MAX_WEAPONS).
func carried_count() -> int:
	return carried_slots.size()


## Absolute model slot of the N-th packed gun (loadout order), or -1.
func carried_slot_at(index: int) -> int:
	if index < 0 or index >= carried_slots.size():
		return -1
	return carried_slots[index]


## Position of the held gun inside the packed list (0-based), or -1.
func current_carried_index() -> int:
	return carried_slots.find(current_slot)


## Selects the N-th packed gun. Keys 1..N and the weapon wheel go through here,
## so "2" always means "the second gun I packed", whatever model that is.
func switch_to_carried(index: int) -> void:
	var slot: int = carried_slot_at(index)
	if slot >= 0:
		switch_weapon(slot)


func _emit_weapon_changed() -> void:
	# Slot tables are gun-only; the knife has its own signal.
	if _unarmed:
		return
	weapon_changed.emit(current_slot, WEAPON_NAMES[current_slot], ammo, reserve, is_auto)


## Switch active weapon. Persists the outgoing weapon's ammo first, then
## restores the incoming one and rebinds all model-node references.
func switch_weapon(slot: int) -> void:
	if slot < 0 or slot >= _slot_config.size():
		return
	if not carried_slots.has(slot):
		return
	if is_reloading or is_inspecting:
		return
	# Coming back from the knife may target the same slot we holstered. The old
	# `slot == current_slot` early return swallowed that case and left the
	# player stuck with the blade. Exit knife first, then re-apply the slot to
	# make its view-model visible again.
	var was_unarmed: bool = _unarmed
	if was_unarmed:
		_exit_unarmed()
	if slot == current_slot:
		if was_unarmed:
			_apply_slot(slot)
		return
	# Persist the outgoing weapon's in-mag count and mode. Reserve lives in the
	# shared pool, so it is intentionally NOT saved per-slot here.
	_ammo_slots[current_slot] = ammo
	_auto_slots[current_slot] = is_auto
	_apply_slot(slot)


func _apply_slot(slot: int) -> void:
	# Leaving knife mode clears _unarmed before calling this; a stray call while
	# still unarmed must not reveal a gun.
	if _unarmed:
		return
	current_slot = slot
	var cfg: Dictionary = _slot_config[slot]
	var model_name: String = cfg.get("model", "AR15")
	# Show only the active view-model.
	for model: String in WEAPON_MODELS:
		var group: Node3D = _view_kick.get_node_or_null(model) as Node3D
		if group != null:
			group.visible = model == model_name

	var base: String = "ReloadRig/ViewKick/%s/" % model_name
	_magazine = get_node(base + "Magazine") as Node3D
	_muzzle = get_node(base + "Muzzle") as Node3D
	_flash = _muzzle.get_node("Flash") as MeshInstance3D
	_flash_b = _muzzle.get_node("FlashB") as MeshInstance3D
	_muzzle_light = _muzzle.get_node("MuzzleLight") as OmniLight3D
	_mag_rest_pos = _magazine.position
	_mag_rest_rot = _magazine.rotation
	_muzzle_light.omni_range = muzzle_light_range
	_flash.visible = false
	_flash_b.visible = false
	_muzzle_light.light_energy = 0.0

	# Per-weapon tuning: load base stats into a scratch dict, then apply the
	# selected attachments on top. `aim_position` (ADS alignment) is never
	# modified by attachments — the sight picture must stay on-centre.
	_base_stats = {
		"fire_rate": float(cfg.get("fire_rate", fire_rate)),
		"spread_hip": float(cfg.get("spread_hip", spread_hip)),
		"spread_aim": float(cfg.get("spread_aim", spread_aim)),
		"aim_fov": float(cfg.get("aim_fov", aim_fov)),
		"kick_scale": float(cfg.get("kick_scale", 1.0)),
		"recoil_pitch": float(cfg.get("recoil_pitch", 1.6)),
		"recoil_yaw": float(cfg.get("recoil_yaw", 0.6)),
		"recoil_ramp": float(cfg.get("recoil_ramp", 0.22)),
		"recover_speed": float(cfg.get("recover_speed", 7.0)),
		"recover_delay": float(cfg.get("recover_delay", 0.09)),
		"bullet_speed": float(cfg.get("bullet_speed", 220.0)),
		"bullet_gravity": float(cfg.get("bullet_gravity", 9.8)),
		"pellets": int(cfg.get("pellets", 1)),
		"damage": int(cfg.get("damage", 1)),
		"mag_size": int(cfg.get("mag_size", magazine_size)),
		"bloom": float(cfg.get("bloom", 0.0)),
		"bloom_max": float(cfg.get("bloom_max", 0.0)),
		"bloom_recover": float(cfg.get("bloom_recover", 0.2)),
		"pellet_cone": float(cfg.get("pellet_cone", 0.0)),
	}
	aim_position = cfg.get("aim_position", aim_position)
	_current_mag_size = int(cfg.get("mag_size", magazine_size))
	_hip_pos = _base_pos + cfg.get("hip_offset", Vector3.ZERO)
	# Swapping weapons while holding the aim button must not leave the previous
	# rifle stuck inside the scope lens.
	_scope_hidden = _aiming and has_builtin_scope(slot)
	_apply_attachments(false)
	_refresh_attachment_models(slot)
	_update_optic_overlay()
	_update_ads_optic_visibility()
	_spray_index = 0
	_spray_decay_timer = 0.0
	if _player != null:
		_player.set_recoil_profile(_recoil_recover_speed, _recoil_recover_delay)

	# Restore this weapon's persistent in-mag state; reserve is the shared pool
	# for this calibre (falls back to the per-slot default until wiring).
	ammo = _ammo_slots[slot]
	reserve = _inventory.get_ammo(SLOT_AMMO_TYPE[slot]) if _inventory != null \
			else _reserve_slots[slot]
	is_auto = _auto_slots[slot]
	# Reset any transient pose from the previously held weapon.
	_kick_rot = Vector3.ZERO
	_kick_pos = Vector3.ZERO
	_bloom = 0.0
	_flash_timer = 0.0
	_fire_timer = 0.25

	# If the player is holding ADS through a switch, snap to the new sight line;
	# otherwise snap to this weapon's own hip pose (big models sit lower/right).
	if _aiming:
		position = aim_position
		rotation = aim_rotation
		_camera.fov = aim_fov
	else:
		position = _hip_pos
		rotation = _base_rot

	ammo_changed.emit(ammo, reserve)
	fire_mode_changed.emit(is_auto)
	aim_state_changed.emit(_aiming)
	_emit_weapon_changed()


## Main wires in a shared decal manager so bullet holes can be spawned at
## whatever surface the projectile actually strikes.
func set_bullet_hole_manager(manager: BulletHoleManager) -> void:
	_hole_manager = manager


## Wire the shared ammo pool in. From now on `reserve` is a live view of the
## pool for the current weapon's calibre, and reloads spend from the pool.
func set_ammo_inventory(inventory: AmmoInventory) -> void:
	_inventory = inventory
	_inventory.changed.connect(_on_ammo_inventory_changed)
	reserve = _inventory.get_ammo(SLOT_AMMO_TYPE[current_slot])
	ammo_changed.emit(ammo, reserve)


func _on_ammo_inventory_changed(_ammo_type: int, _amount: int) -> void:
	# Keep the active weapon's displayed reserve in sync with the shared pool.
	reserve = _inventory.get_ammo(SLOT_AMMO_TYPE[current_slot])
	ammo_changed.emit(ammo, reserve)


## Ammo calibre for the active slot (used by the ammo box interaction).
func current_ammo_type() -> int:
	if _unarmed:
		return AmmoInventory.TYPE_RIFLE
	return SLOT_AMMO_TYPE[current_slot]


## Magazine capacity of the active weapon (UI gauges need the real number,
## which differs per slot — 16 for the M1911, 5 for the M24, ...).
func current_mag_size() -> int:
	return _current_mag_size

# --- Attachment API ------------------------------------------------------ #
## Inject this run's roguelite multipliers. Does not touch _base_stats or the
## attachment rows, so returning to the range restores the exact loadout.
func set_run_modifiers(mods: Dictionary) -> void:
	run_modifiers = mods.duplicate()
	_apply_attachments(false)


## Recompute live stats from the weapon's base config times every selected
## attachment modifier. `emit` controls whether to broadcast the change.
func _apply_attachments(emit: bool) -> void:
	if _base_stats.is_empty():
		return
	var mult: Dictionary = {
		"spread_hip": 1.0, "spread_aim": 1.0, "spread_move": 1.0,
		"recoil": 1.0, "recover": 1.0, "bullet_speed": 1.0,
		"aim_fov": 1.0, "flash": 1.0, "mag_size": 1.0, "damage": 1.0,
	}
	# Multiply every selected option's modifiers for this weapon.
	for at_slot: int in range(ATT_SLOT_NAMES.size()):
		var opt_index: int = _attachments[current_slot][at_slot]
		if opt_index <= 0 or opt_index >= ATT_MODS[at_slot].size():
			continue
		var mods: Dictionary = ATT_MODS[at_slot][opt_index]
		for key: String in mods:
			if mult.has(key):
				mult[key] = float(mult[key]) * float(mods[key])
	# Roguelite perks are a second, independent layer on top of attachments.
	for key: String in run_modifiers:
		if mult.has(key):
			mult[key] = float(mult[key]) * float(run_modifiers[key])

	fire_rate = float(_base_stats["fire_rate"])
	spread_hip = float(_base_stats["spread_hip"]) * mult["spread_hip"]
	spread_aim = float(_base_stats["spread_aim"]) * mult["spread_aim"]
	spread_moving = _base_spread_moving * mult["spread_move"]
	aim_fov = float(_base_stats["aim_fov"]) * mult["aim_fov"]
	_kick_scale = float(_base_stats["kick_scale"])
	_recoil_pitch_deg = float(_base_stats["recoil_pitch"]) * mult["recoil"]
	_recoil_yaw_deg = float(_base_stats["recoil_yaw"]) * mult["recoil"]
	_recoil_pitch_ramp = float(_base_stats["recoil_ramp"]) * mult["recoil"]
	_recoil_recover_speed = float(_base_stats["recover_speed"]) * mult["recover"]
	_recoil_recover_delay = float(_base_stats["recover_delay"])
	_bullet_speed = float(_base_stats["bullet_speed"]) * mult["bullet_speed"]
	_bullet_gravity = float(_base_stats["bullet_gravity"])
	_pellet_count = int(_base_stats["pellets"])
	damage = maxi(1, int(round(float(_base_stats["damage"]) * mult["damage"])))
	_current_mag_size = maxi(1, int(round(float(_base_stats["mag_size"]) * mult["mag_size"])))
	_bloom_per_shot = float(_base_stats["bloom"])
	_bloom_max = float(_base_stats["bloom_max"])
	_bloom_recover = float(_base_stats["bloom_recover"])
	_pellet_cone = float(_base_stats["pellet_cone"])
	_flash_scale = float(mult["flash"])
	if _player != null:
		_player.set_recoil_profile(_recoil_recover_speed, _recoil_recover_delay)
	# If aiming, snap FOV to the new optic immediately.
	if _aiming and is_instance_valid(_camera):
		_camera.fov = aim_fov
	if emit:
		attachment_changed.emit(current_slot, -1, -1)


## Which option index is equipped on an attachment slot of a given weapon.
func get_attachment(slot: int, at_slot: int) -> int:
	if slot < 0 or slot >= _attachments.size() or at_slot < 0 or at_slot >= ATT_SLOT_NAMES.size():
		return 0
	return _attachments[slot][at_slot]


## True when the held weapon has the suppressor mounted (slot 1, option 3).
func has_suppressor() -> bool:
	return _attachments[current_slot][1] == 3


## Equip an attachment option; recomputes live stats if it's the held weapon.
func set_attachment(slot: int, at_slot: int, option_index: int) -> void:
	if slot < 0 or slot >= _attachments.size() or at_slot < 0 or at_slot >= ATT_SLOT_NAMES.size():
		return
	if option_index < 0 or option_index >= ATT_OPTIONS[at_slot].size():
		return
	# Factory-scope rifles have exactly one optic choice; clamp any request.
	if at_slot == 2 and has_builtin_scope(slot):
		option_index = 0
	_attachments[slot][at_slot] = option_index
	if slot == current_slot:
		_apply_attachments(false)
		_refresh_attachment_models(slot)
	attachment_changed.emit(slot, at_slot, option_index)


## Human-readable description of the currently equipped part, for the UI.
func attachment_option_name(at_slot: int, option_index: int) -> String:
	if at_slot < 0 or at_slot >= ATT_OPTIONS.size():
		return ""
	if option_index < 0 or option_index >= ATT_OPTIONS[at_slot].size():
		return ""
	return ATT_OPTIONS[at_slot][option_index]

## Number of selectable options for a given weapon + slot. The M24 optic slot
## exposes a single "factory scope" choice instead of four stackable optics.
func option_count_for(slot: int, at_slot: int) -> int:
	if at_slot < 0 or at_slot >= ATT_OPTIONS.size():
		return 0
	if at_slot == 2 and has_builtin_scope(slot):
		return 1
	return ATT_OPTIONS[at_slot].size()

## Display name for an option on a specific weapon (factory scope override).
func option_name_for(slot: int, at_slot: int, option_index: int) -> String:
	if at_slot == 2 and has_builtin_scope(slot) and option_index == 0:
		return "自带瞄准镜"
	return attachment_option_name(at_slot, option_index)


func _process(delta: float) -> void:
	_fire_timer -= delta
	_dry_fire_timer -= delta
	_tick_flash(delta)
	# A new shot within this window continues the spray pattern; letting the
	# trigger rest longer resets the climb so the next burst starts predictable.
	if _spray_decay_timer > 0.0:
		_spray_decay_timer -= delta
	elif _spray_index != 0:
		_spray_index = 0

	# Dispersion bloom bleeds off the moment the trigger is released, at a
	# per-weapon rate. This is the main "feel" difference between spraying a
	# forgiving AR and fighting an AK.
	_bloom = move_toward(_bloom, 0.0, _bloom_recover * delta)

	# View kick decays smoothly back to the weapon's resting pose.
	var decay: float = exp(-kick_recover * delta)
	_kick_rot *= decay
	_kick_pos *= decay
	if is_instance_valid(_view_kick):
		_view_kick.rotation = _kick_rot
		_view_kick.position = _kick_pos

	_tick_trigger_gate(delta)
	_fire_input()
	_aim_input()
	_tick_melee(delta)


## True while a UI owns the pointer: any modal (stash, shop, loadout, bag,
## loot container, perk draft) pushes the global modal count, and scenes can
## add their own lock through [member input_blocked].
func is_trigger_blocked() -> bool:
	return input_blocked or EventBus.modal_ui_count > 0


## Arms/disarms the trigger for the next frame. Blocked frames re-arm the
## cooldown, so the release frame of a UI click is still covered.
func _tick_trigger_gate(delta: float) -> void:
	if is_trigger_blocked():
		_trigger_cooldown = TRIGGER_COOLDOWN
	else:
		_trigger_cooldown = maxf(0.0, _trigger_cooldown - delta)


## The pause menu, wheel and mission panel freeze this node entirely, so the
## frame they resume can't arm the gate from _tick_trigger_gate(). The bus tells
## us the moment a screen gives the pointer back — even while paused — so the
## click that dismissed it never reaches the trigger.
func _on_modal_released() -> void:
	_trigger_cooldown = TRIGGER_COOLDOWN


func _fire_input() -> void:
	if is_reloading or is_inspecting or _trigger_cooldown > 0.0:
		return
	if _unarmed:
		# Holding the trigger chains cuts; the timer paces them so it reads as
		# deliberate slashes instead of a knife-shaped machine gun.
		if _melee_timer <= 0.0 and Input.is_action_pressed("fire"):
			_swing_knife()
		return
	var wants_fire: bool = false
	if is_auto:
		wants_fire = Input.is_action_pressed("fire")
	else:
		wants_fire = Input.is_action_just_pressed("fire")
	if wants_fire and _fire_timer <= 0.0:
		if ammo > 0:
			_fire()
		elif _dry_fire_timer <= 0.0:
			# Empty-magazine click, paced so holding the trigger on full-auto
			# does not machine-gun the sound bus.
			_dry_fire_timer = 0.35
			dry_fired.emit()


## One knife cut. The hit resolves immediately (melee must feel instant), the
## wrist animation plays over it, and the timer paces the chain.
func _swing_knife() -> void:
	var finisher: bool = _melee_combo == MELEE_SWINGS.size() - 1
	_melee_anim = clampi(_melee_combo, 0, MELEE_SWINGS.size() - 1)
	_melee_timer = MELEE_FINISHER_LOCK if finisher else MELEE_COOLDOWN
	_melee_combo_hold = MELEE_COMBO_HOLD
	_melee_swing = 0.0
	melee_swung.emit()
	_melee_hit(MELEE_FINISHER_DAMAGE if finisher else MELEE_DAMAGE)
	# The closing cut shoves the camera a little harder.
	var kick: float = 1.3 if finisher else 0.7
	if _player != null:
		_player.add_recoil(deg_to_rad(kick), deg_to_rad(randf_range(-0.5, 0.5)))
	# Advance the chain only after the pose index has been captured.
	_melee_combo = (_melee_combo + 1) % MELEE_SWINGS.size()


## Blade hit test: three short rays (centre, slightly low, slightly right) so a
## target at chest height still gets cut without pixel-perfect aim. Any body
## exposing take_hit() is damageable — range targets and raid enemies alike.
## Flesh only eats one cut per swing; walls get a spark, a score mark and a thud.
func _melee_hit(damage: int) -> void:
	if not is_instance_valid(_camera):
		return
	var basis: Basis = _camera.global_transform.basis
	var fwd: Vector3 = -basis.z
	var dirs: Array[Vector3] = [
		fwd,
		(fwd - basis.y * 0.14).normalized(),
		(fwd + basis.x * 0.12).normalized(),
	]
	var from: Vector3 = _camera.global_position
	var surface_hit: Dictionary = {}
	var surface_dist: float = INF
	for dir: Vector3 in dirs:
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
				from, from + dir * MELEE_RANGE)
		query.collision_mask = Bullet.HIT_MASK
		var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			continue
		var collider: Object = hit.get("collider")
		if collider != null and collider.has_method("take_hit"):
			# A blade into the head doubles too — the melee path shares the
			# same head line as the bullet path.
			var point: Vector3 = hit.get("position", from)
			var headshot: bool = _is_headshot(collider, point)
			collider.call("take_hit", Combat.damage_for(damage, headshot), headshot)
			if headshot:
				headshot_landed.emit()
			hit_confirmed.emit()
			return
		# Remember the closest solid surface (nearest of the three rays).
		var dist: float = from.distance_to(hit.get("position", from))
		if dist < surface_dist:
			surface_dist = dist
			surface_hit = hit
	if not surface_hit.is_empty():
		_spawn_melee_surface_fx(surface_hit)


## Knife biting concrete, wood or steel: a short burst of sparks, a small score
## in the surface and a dull thunk — the same three cues bullets get, so the
## blade never feels like it swung through empty air.
func _spawn_melee_surface_fx(hit: Dictionary) -> void:
	var point: Vector3 = hit.get("position", Vector3.ZERO)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	var fx: ImpactFx = ImpactFx.new()
	get_tree().root.add_child(fx)
	fx.play(point, normal, false)
	if _hole_manager != null:
		# Half-size decal: a knife leaves a score, not a bullet hole.
		_hole_manager.spawn_hole(point, normal, 0.5)
	knife_impacted.emit()


## Advances the swing pose and the timers. Called from _process so the knife
## animates even while the trigger is idle.
func _tick_melee(delta: float) -> void:
	if _melee_timer > 0.0:
		_melee_timer = maxf(0.0, _melee_timer - delta)
	if _melee_combo_hold > 0.0:
		_melee_combo_hold = maxf(0.0, _melee_combo_hold - delta)
		if _melee_combo_hold <= 0.0:
			_melee_combo = 0
	if _knife == null:
		return
	if _melee_swing >= 0.0:
		_melee_swing += delta / MELEE_SWING_TIME
		if _melee_swing < 1.0:
			_apply_melee_pose(_melee_swing)
			return
		_melee_swing = -1.0
	# Between cuts the blade drifts back to rest instead of snapping, so a held
	# combo glides from one follow-through into the next wind-up.
	if _knife.rotation.is_equal_approx(_knife_rest_rot) \
			and _knife.position.is_equal_approx(_knife_rest_pos):
		return
	var w: float = clampf(delta * 13.0, 0.0, 1.0)
	_knife.rotation = _knife.rotation.lerp(_knife_rest_rot, w)
	_knife.position = _knife.position.lerp(_knife_rest_pos, w)
	if _knife.rotation.distance_to(_knife_rest_rot) < 0.004 \
			and _knife.position.distance_to(_knife_rest_pos) < 0.0015:
		_reset_knife_pose()


## Places the blade at `t` (0..1) along the current chain link. eased so most of
## the arc lands early in the cut, like a wrist snap.
func _apply_melee_pose(t: float) -> void:
	var cfg: Dictionary = MELEE_SWINGS[clampi(_melee_anim, 0, MELEE_SWINGS.size() - 1)]
	var e: float = t * t * (3.0 - 2.0 * t)
	var rot_from: Vector3 = _to_radians(cfg["rot_from"])
	var rot_to: Vector3 = _to_radians(cfg["rot_to"])
	var pos_from: Vector3 = cfg["pos_from"]
	var pos_to: Vector3 = cfg["pos_to"]
	_knife.rotation = _knife_rest_rot + rot_from.lerp(rot_to, e)
	_knife.position = _knife_rest_pos + pos_from.lerp(pos_to, e)


func _to_radians(v: Vector3) -> Vector3:
	return Vector3(deg_to_rad(v.x), deg_to_rad(v.y), deg_to_rad(v.z))


func _aim_input() -> void:
	# No sights on a knife; also keeps a stale ADS pose from being re-entered.
	if _unarmed:
		return
	# Aiming through an open panel would leave the gun shouldered after closing.
	var want_aim: bool = not is_trigger_blocked() and Input.is_action_pressed("aim") \
			and not is_reloading and not is_inspecting
	if want_aim == _aiming:
		return
	_aiming = want_aim

	# Sights-down-centre ADS: bring the whole gun up so the iron sight line
	# (rear notch + front post) is exactly at the middle of the view.
	var target_pos: Vector3 = aim_position if _aiming else _hip_pos
	var target_rot: Vector3 = aim_rotation if _aiming else _base_rot
	var target_fov: float = aim_fov if _aiming else _base_fov
	_update_optic_overlay()
	_update_ads_optic_visibility()
	var tween: Tween = create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "position", target_pos, 0.12)
	tween.tween_property(self, "rotation", target_rot, 0.12)
	tween.tween_property(_camera, "fov", target_fov, 0.12)

	# Factory-scope rifles: shoulder the rifle first, then fall through into the
	# glass. Unscoping restores the model immediately so the rifle swings down.
	if _aiming and has_builtin_scope(current_slot):
		var scope_tween: Tween = create_tween()
		scope_tween.tween_interval(0.06)
		scope_tween.tween_callback(_enter_scope)
	else:
		_set_scope_hidden(false)
	aim_state_changed.emit(_aiming)


## Guarded so a quick tap of the aim button can never leave the scope on screen
## after the button is already released.
func _enter_scope() -> void:
	if _aiming and has_builtin_scope(current_slot):
		_set_scope_hidden(true)


## Enter / leave the scope picture. Fading the overlay in hides the hard swap
## from view-model to lens, which otherwise reads as a one-frame glitch.
func _set_scope_hidden(hidden: bool) -> void:
	if _scope_hidden == hidden:
		return
	_scope_hidden = hidden
	_update_ads_optic_visibility()
	_update_optic_overlay()
	if hidden and _optic_overlay != null and _optic_layer != null and _optic_layer.visible:
		_optic_overlay.modulate.a = 0.0
		create_tween().tween_property(_optic_overlay, "modulate:a", 1.0, 0.08)


func _fire() -> void:
	if ammo <= 0:
		return
	ammo -= 1
	_fire_timer = fire_rate
	_shot_hit_emitted = false
	ammo_changed.emit(ammo, reserve)
	shot_fired.emit()

	# ORDER MATTERS. The round leaves the barrel BEFORE the recoil rotates the
	# camera: the shot goes exactly where the sights were when the trigger
	# broke. Launching after the kick is what made every shot fly high even
	# though the crosshair was on the plate.
	_launch_bullet()
	_spawn_flash()
	_eject_shell()
	_apply_kick()
	_apply_real_recoil()
	# Each shot in a burst opens the dispersion cone. The very first round
	# always leaves with zero bloom, so tapping is rewarded.
	_bloom = minf(_bloom + _bloom_per_shot * (0.55 if _aiming else 1.0), _bloom_max)


## Add a randomized impulse to the view-kick layer. Aiming tightens the shake
## so the sights stay usable while still feeling like a real shot.
func _apply_kick() -> void:
	var scale: float = (0.45 if _aiming else 1.0) * _kick_scale
	_kick_rot.x += deg_to_rad(randf_range(kick_pitch_deg * 0.6, kick_pitch_deg)) * scale
	_kick_rot.y += deg_to_rad(randf_range(-kick_yaw_deg, kick_yaw_deg)) * scale
	_kick_rot.z += deg_to_rad(randf_range(-kick_roll_deg, kick_roll_deg)) * scale
	_kick_pos.z += kick_back * randf_range(0.8, 1.2) * scale
	_kick_pos.x += randf_range(-kick_side, kick_side) * scale
	_kick_pos.y += randf_range(-kick_side, kick_side) * scale


## Real recoil actually rotates the camera (via Player's head), so the point
## of aim climbs and drifts — unlike the cosmetic view-kick on the mesh. The
## vertical kick ramps up across a spray (classic recoil pattern) and the
## horizontal component sways left/right. Aiming (ADS) tames it somewhat.
func _apply_real_recoil() -> void:
	if _player == null:
		return
	var ads_factor: float = 0.6 if _aiming else 1.0
	var pitch: float = (_recoil_pitch_deg + _spray_index * _recoil_pitch_ramp) \
			* ads_factor * randf_range(0.85, 1.15)
	var yaw: float = _recoil_yaw_deg * ads_factor * randf_range(-1.0, 1.0)
	_player.add_recoil(deg_to_rad(pitch), deg_to_rad(yaw))
	_spray_index += 1
	_spray_decay_timer = fire_rate + 0.22


## Total dispersion right now, in radians: stance spread plus burst bloom.
## The HUD reads this to open and close the crosshair.
func current_spread() -> float:
	var s: float = spread_aim if _aiming else spread_hip
	if _player != null and _player.velocity.length() > 0.5:
		s += spread_moving
	return s + _bloom


## The exact world point under the crosshair right now. Bullets are steered at
## this point, so the sight picture and the impact can never disagree.
func _crosshair_point(reach: float) -> Vector3:
	var from: Vector3 = _camera.global_position
	var dir: Vector3 = -_camera.global_transform.basis.z
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			from, from + dir * reach)
	query.collision_mask = Bullet.HIT_MASK
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return from + dir * reach
	return hit.get("position", from + dir * reach)


## Real muzzle of the held model. Falls back to a point just ahead of the
## camera when the muzzle is buried in scenery, so a round can never start
## beyond a solid surface.
func _muzzle_origin(fwd: Vector3) -> Vector3:
	var cam_pos: Vector3 = _camera.global_position
	if _muzzle == null or not is_instance_valid(_muzzle):
		return cam_pos + fwd * 0.5
	var p: Vector3 = _muzzle.global_position
	var offset: Vector3 = p - cam_pos
	if offset.length() < 0.15 or offset.length() > 3.0 or offset.dot(fwd) < 0.1:
		return cam_pos + fwd * 0.5
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(cam_pos, p)
	query.collision_mask = Bullet.HIT_MASK
	if not get_world_3d().direct_space_state.intersect_ray(query).is_empty():
		return cam_pos + fwd * 0.5
	return p


## Direction that actually lands on `to`: the barrel is zeroed for the distance
## the sights are on, so gravity no longer makes aimed shots fall short.
func _ballistic_dir(from: Vector3, to: Vector3) -> Vector3:
	var delta: Vector3 = to - from
	if delta.length_squared() < 0.0001:
		return -_camera.global_transform.basis.z
	var t: float = delta.length() / maxf(_bullet_speed, 1.0)
	return (delta + Vector3.UP * (0.5 * _bullet_gravity * t * t)).normalized()


## Fire a physical projectile instead of an instant raycast. Every round is
## built from the real muzzle towards the point under the crosshair (with a
## gravity zeroing term), then a per-weapon cone is opened around that line.
func _launch_bullet() -> void:
	if not is_instance_valid(_camera):
		return
	var basis: Basis = _camera.global_transform.basis
	var fwd: Vector3 = -basis.z
	var right: Vector3 = basis.x
	var up: Vector3 = basis.y
	var aim_dist_max: float = maxf(max_range, 120.0)
	var aim: Vector3 = _crosshair_point(aim_dist_max)
	var aim_dist: float = _camera.global_position.distance_to(aim)
	# Point-blank against a wall: the muzzle may already be past the surface,
	# so start from the camera and fire straight ahead.
	var origin: Vector3 = _muzzle_origin(fwd)
	if aim_dist < 1.0:
		origin = _camera.global_position + fwd * 0.35
		aim = _camera.global_position + fwd * aim_dist_max

	var spread: float = current_spread()
	# Shotguns use a fixed cone around the centre line; every other weapon
	# uses its stance/bloom dispersion directly.
	var cone: float = _pellet_cone + spread * 0.25 if _pellet_count > 1 else spread
	for i: int in range(_pellet_count):
		var point: Vector3 = aim
		if cone > 0.0:
			var ang: float
			var radius: float
			if _pellet_count > 1:
				# Evenly spaced rosette + jitter: a real buckshot pattern
				# instead of eight random holes bunched mid-screen.
				ang = TAU * float(i) / float(_pellet_count) \
						+ randf_range(-_pellet_jitter, _pellet_jitter)
				radius = tan(cone) * aim_dist * randf_range(0.55, 1.0)
			else:
				# Uniform disc (sqrt) so the cone has no hot centre.
				ang = randf() * TAU
				radius = tan(cone) * aim_dist * sqrt(randf())
			point = aim + right * (cos(ang) * radius) + up * (sin(ang) * radius)
		var dir: Vector3 = _ballistic_dir(origin, point)
		var bullet: Bullet = Bullet.new()
		get_tree().root.add_child(bullet)
		bullet.impact.connect(_on_bullet_impact)
		bullet.launch(origin, dir, _bullet_speed, _bullet_gravity, max_range, damage)


## Called when a projectile strikes any surface in the range.
func _on_bullet_impact(hit: Dictionary) -> void:
	var point: Vector3 = hit.get("position", Vector3.ZERO)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	var collider: Object = hit.get("collider")
	var is_target: bool = collider is Target
	# Duck-typed damage protocol: any body exposing take_hit() is a valid
	# damageable (ranges targets and raid enemies alike). Keeps Weapon decoupled
	# from concrete enemy classes.
	var damageable: bool = collider != null and collider.has_method("take_hit")

	# Flash + sparks first: the decal alone reads as a static sticker and is
	# what made impacts feel weightless. Steel targets throw hotter sparks.
	var fx: ImpactFx = ImpactFx.new()
	get_tree().root.add_child(fx)
	fx.play(point, normal, is_target)

	# Bullet hole on every impacted surface (walls, floor, targets alike).
	if _hole_manager != null:
		_hole_manager.spawn_hole(point, normal)
	# Hit feedback (crosshair style + hit sound) is ONLY for damageable bodies.
	if damageable:
		var headshot: bool = _is_headshot(collider, point)
		var dealt: int = Combat.damage_for(int(hit.get("damage", 1)), headshot)
		collider.call("take_hit", dealt, headshot)
		if headshot:
			headshot_landed.emit()
		if not _shot_hit_emitted:
			_shot_hit_emitted = true
			hit_confirmed.emit()
	else:
		bullet_impacted.emit()


## Head test shared by bullets and the blade. Actors may advertise their own
## head line via head_height(); anything that doesn't gets the default, which
## is correct for both the sentinel and the range targets.
func _is_headshot(collider: Object, point: Vector3) -> bool:
	if not (collider is Node3D):
		return false
	var body: Node3D = collider as Node3D
	var head_height: float = Combat.ENEMY_HEAD_HEIGHT
	if body.has_method("head_height"):
		head_height = float(body.call("head_height"))
	return Combat.is_head_hit(body, point, head_height)


# --------------------------------------------------------------------------- #
# Muzzle flash — two crossed additive planes plus a short-lived point light
# that actually illuminates the nearby geometry for one frame or two.
# --------------------------------------------------------------------------- #
func _spawn_flash() -> void:
	var s: float = randf_range(0.85, 1.3) * _flash_scale
	_flash.visible = true
	_flash_b.visible = true
	_flash.scale = Vector3(s, s, 1.0)
	_flash_b.scale = Vector3(s * randf_range(0.8, 1.2), s, 1.0)
	_flash.rotation.z = randf_range(-PI, PI)
	_flash_b.rotation.z = randf_range(-PI, PI)
	_flash_peak = muzzle_light_energy * randf_range(0.8, 1.2) * _flash_scale
	_muzzle_light.light_energy = _flash_peak
	_flash_timer = 0.07


func _tick_flash(delta: float) -> void:
	if _flash_timer <= 0.0:
		return
	_flash_timer -= delta
	if _flash_timer <= 0.0:
		_flash.visible = false
		_flash_b.visible = false
		_muzzle_light.light_energy = 0.0
	else:
		# Flicker: the light decays fast with a little randomness each frame.
		_muzzle_light.light_energy = _flash_peak * (_flash_timer / 0.07) * randf_range(0.75, 1.1)


func _eject_shell() -> void:
	var shell: Shell = _shell_scene.instantiate() as Shell
	if shell == null:
		return
	shell.landed.connect(func() -> void: shell_landed.emit())
	get_tree().root.add_child(shell)
	shell.global_transform = _muzzle.global_transform
	var eject_dir: Vector3 = _muzzle.global_transform.basis.x.normalized()
	shell.linear_velocity = eject_dir * randf_range(3.5, 5.5) \
			+ Vector3.UP * randf_range(1.5, 3.0) \
			+ _camera.global_transform.basis.z * randf_range(-1.0, 1.0)
	shell.angular_velocity = Vector3(randf_range(-15.0, 15.0), randf_range(-15.0, 15.0), randf_range(-15.0, 15.0))


# --------------------------------------------------------------------------- #
# Real magazine swap. Steps:
#   1. tilt the weapon so the mag well faces the camera
#   2. slide the old magazine out and drop a physical copy into the world
#   3. brief pause (reaching for a fresh mag)
#   4. insert a fresh magazine from below, seating it with a small overshoot
#   5. return the weapon to its firing pose, then settle the ammo count
# All intermediate poses live on ReloadRig / Magazine so ADS and recoil
# transforms on their own nodes are never disturbed.
# --------------------------------------------------------------------------- #
func reload() -> void:
	if _unarmed:
		return
	if is_reloading or is_inspecting or ammo >= _current_mag_size or reserve <= 0:
		return
	is_reloading = true
	reload_started.emit()

	# How many rounds the fresh magazine will actually carry (partial reload).
	var needed: int = _current_mag_size - ammo
	var loaded: int = mini(needed, reserve)

	# 1) Tilt the weapon toward the camera.
	var tilt: Tween = create_tween()
	tilt.set_parallel(true)
	tilt.tween_property(_reload_rig, "rotation:y", deg_to_rad(28.0), reload_tilt_time)
	tilt.tween_property(_reload_rig, "rotation:z", deg_to_rad(22.0), reload_tilt_time)
	tilt.tween_property(_reload_rig, "position", Vector3(0.05, -0.06, 0.0), reload_tilt_time)
	await tilt.finished

	# 2) Old magazine slides down and out; a physical copy is dropped.
	var drop: Tween = create_tween()
	drop.set_parallel(true)
	drop.tween_property(_magazine, "position:y", _mag_rest_pos.y - 0.34, reload_drop_time)
	drop.tween_property(_magazine, "rotation:z", _mag_rest_rot.z - 0.5, reload_drop_time)
	drop.tween_property(_magazine, "rotation:x", deg_to_rad(-35.0), reload_drop_time)
	await drop.finished
	_spawn_dropped_mag()
	_magazine.visible = false
	reload_mag_out.emit()

	# 3) Reach for a fresh magazine.
	await get_tree().create_timer(reload_pause_time).timeout

	# 4) New magazine comes up from below and clicks into the mag well.
	_magazine.position = _mag_rest_pos + Vector3(0.0, -0.42, 0.0)
	_magazine.rotation = _mag_rest_rot + Vector3(0.0, 0.0, -0.4)
	_magazine.visible = true
	var insert: Tween = create_tween()
	insert.set_parallel(true)
	insert.tween_property(_magazine, "position", _mag_rest_pos, reload_insert_time) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	insert.tween_property(_magazine, "rotation", _mag_rest_rot, reload_insert_time) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await insert.finished
	reload_mag_in.emit()

	# 5) Weapon returns to the firing pose.
	var restore: Tween = create_tween()
	restore.set_parallel(true)
	restore.tween_property(_reload_rig, "rotation:y", 0.0, reload_tilt_time)
	restore.tween_property(_reload_rig, "rotation:z", 0.0, reload_tilt_time)
	restore.tween_property(_reload_rig, "position", Vector3.ZERO, reload_tilt_time)
	await restore.finished

	# Settle ammo only once the fresh mag is fully seated. Spend the rounds
	# from the shared pool (which emits changed -> refreshes `reserve`).
	ammo += loaded
	if _inventory != null:
		_inventory.consume_ammo(current_ammo_type(), loaded)
	else:
		reserve -= loaded
	is_reloading = false
	ammo_changed.emit(ammo, reserve)
	reload_finished.emit()


func _spawn_dropped_mag() -> void:
	var mag: RigidBody3D = _dropped_mag_scene.instantiate() as RigidBody3D
	if mag == null:
		return
	get_tree().root.add_child(mag)
	# One clatter per dropped magazine, not one per bounce. Godot only emits
	# body_entered for rigid bodies with contact monitoring switched on.
	mag.contact_monitor = true
	mag.max_contacts_reported = 4
	var landed: Array[bool] = [false]
	mag.body_entered.connect(func(_body: Node) -> void:
		if landed[0]:
			return
		landed[0] = true
		mag_landed.emit())
	mag.global_transform = _magazine.global_transform
	var basis: Basis = _camera.global_transform.basis
	mag.linear_velocity = -basis.z * randf_range(1.0, 2.0) \
			- basis.y * randf_range(1.5, 2.5) \
			+ basis.x * randf_range(-0.8, 0.8)
	mag.angular_velocity = Vector3(randf_range(-10.0, 10.0), randf_range(-10.0, 10.0), randf_range(-10.0, 10.0))
	# Clean up dropped magazines after a while to avoid unbounded nodes.
	get_tree().create_timer(8.0).timeout.connect(func() -> void:
		if is_instance_valid(mag):
			mag.queue_free())


## Bound to N.
func inspect() -> void:
	if _unarmed or is_reloading or is_inspecting:
		return
	is_inspecting = true
	inspect_started.emit()
	var tween: Tween = create_tween()
	tween.tween_property(self, "rotation:y", deg_to_rad(55.0), 0.35)
	tween.tween_property(self, "rotation:x", deg_to_rad(-30.0), 0.35)
	tween.tween_interval(0.8)
	tween.tween_property(self, "rotation:x", 0.0, 0.35)
	tween.tween_property(self, "rotation:y", 0.0, 0.35)
	tween.finished.connect(func() -> void:
		is_inspecting = false
		inspect_finished.emit())


## Bound to B.
func toggle_fire_mode() -> void:
	if _unarmed:
		return
	is_auto = not is_auto
	fire_mode_changed.emit(is_auto)
