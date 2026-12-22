## Centralised sound bus. Owns all audio playback so gameplay scripts stay
## completely unaware of sound — they only emit signals that Main wires here.
## Clips are CC0 Freesound previews or locally generated tones; see CREDITS.md.
class_name AudioManager
extends Node

# Clip keys -> resource paths. Loaded at runtime so a missing file degrades
## gracefully to silence instead of failing scene load.
const CLIP_PATHS: Dictionary = {
	&"fire":       "res://assets/audio/fire.ogg",
	&"fire_pistol": "res://assets/audio/fire_pistol.ogg",
	&"fire_rifle": "res://assets/audio/fire_rifle.ogg",
	&"fire_shotgun": "res://assets/audio/fire_shotgun.ogg",
	&"fire_deagle": "res://assets/audio/fire_deagle.ogg",
	&"fire_sniper": "res://assets/audio/fire_sniper.ogg",
	&"fire_suppressed": "res://assets/audio/fire_suppressed.ogg",
	&"shot_body":  "res://assets/audio/shot_body.wav",
	&"footstep_a": "res://assets/audio/footstep_a.ogg",
	&"footstep_b": "res://assets/audio/footstep_b.ogg",
	&"reload_out": "res://assets/audio/reload_out.mp3",
	&"reload_in":  "res://assets/audio/reload_in.ogg",
	&"reload_mag": "res://assets/audio/reload_mag.ogg",
	&"hit":        "res://assets/audio/hit.ogg",
	&"hit_metal":  "res://assets/audio/hit_metal.ogg",
	&"aim":        "res://assets/audio/aim.ogg",
	&"click":      "res://assets/audio/click.ogg",
	&"impact":     "res://assets/audio/impact.ogg",
	&"shell_drop": "res://assets/audio/shell_drop.ogg",
	&"target_down": "res://assets/audio/target_down.ogg",
	&"weapon_swap": "res://assets/audio/weapon_swap.ogg",
	&"pickup":     "res://assets/audio/pickup.ogg",
	&"ui_success": "res://assets/audio/ui_success.wav",
	&"ui_fail":    "res://assets/audio/ui_fail.wav",
	&"enemy_fire":   "res://assets/audio/enemy_fire.ogg",
	&"enemy_hit":    "res://assets/audio/enemy_hit.ogg",
	&"enemy_death":  "res://assets/audio/enemy_death.ogg",
	&"enemy_alert":  "res://assets/audio/enemy_alert.ogg",
	&"enemy_reload": "res://assets/audio/enemy_reload.ogg",
}

var _streams: Dictionary = {}
var _footstep_toggle: bool = false
var _hit_toggle: bool = false
## Last wall/floor impact in milliseconds. A full-auto burst into a wall would
## otherwise stack dozens of identical ticks into one mush.
var _last_impact_ms: int = -1000


func _ready() -> void:
	for key: StringName in CLIP_PATHS:
		var path: String = CLIP_PATHS[key]
		if ResourceLoader.exists(path):
			_streams[key] = load(path) as AudioStream


## Spawn a one-shot player that frees itself when the clip finishes.
## Allows overlapping sounds (rapid fire) without a manual voice pool.
func _play(key: StringName, volume_db: float, pitch_lo: float = 1.0,
		pitch_hi: float = 1.0) -> void:
	var stream: AudioStream = _streams.get(key) as AudioStream
	if stream == null:
		return
	var player: AudioStreamPlayer = AudioStreamPlayer.new()
	player.stream = stream
	player.volume_db = volume_db
	player.pitch_scale = randf_range(pitch_lo, pitch_hi)
	add_child(player)
	player.play()
	player.finished.connect(func() -> void:
		if is_instance_valid(player):
			player.queue_free())


## Positional one-shot: the clip lives at a world point and attenuates with
## distance, so a firefight down the corridor reads as "over there" instead of
## sharing the player's head-space. Self-frees on finish; overlapping voices
## are fine because every cue spawns its own player.
func play_at_3d(key: StringName, world_position: Vector3, volume_db: float,
		pitch_lo: float = 1.0, pitch_hi: float = 1.0,
		max_distance: float = 42.0) -> void:
	var stream: AudioStream = _streams.get(key) as AudioStream
	if stream == null:
		return
	var player: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
	player.stream = stream
	player.volume_db = volume_db
	player.pitch_scale = randf_range(pitch_lo, pitch_hi)
	player.max_distance = max_distance
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	add_child(player)
	player.global_position = world_position
	player.play()
	player.finished.connect(func() -> void:
		if is_instance_valid(player):
			player.queue_free())


# --------------------------------------------------------------------------- #
# Public one-shot cues — connected to gameplay signals by Main.
# --------------------------------------------------------------------------- #

## One gunshot clip per weapon. Slot order comes from Weapon.SLOT_*:
## 0 = AR-15 (M4 carbine report), 1 = M1911 (.45 pistol crack),
## 2 = AK (7.62x39mm, deeper and longer than the AR).
## Unknown slots fall back to the AR report so a missing mapping is never silent.
func play_fire(slot: int = 0, suppressed: bool = false) -> void:
	# A suppressor swaps the recorded crack for a dedicated muffled sample and
	# greatly reduces the generated sub layer — the shot stays readable without
	# sounding like the unsuppressed weapon.
	if suppressed:
		_play(&"fire_suppressed", -7.0, 0.95, 1.04)
		_play(&"shot_body", -17.0, 0.90, 0.98)
		return
	# Recorded crack plus a generated low-frequency body. The sub layer is what
	# gives each shot weight; without it even a loud gunshot reads as "thin".
	match slot:
		1:
			_play(&"fire_pistol", -2.0, 0.98, 1.04)
			_play(&"shot_body", -13.0, 0.92, 1.0)
		2:
			_play(&"fire_rifle", -1.5, 0.96, 1.03)
			_play(&"shot_body", -8.5, 0.95, 1.04)
		3:
			_play(&"fire_shotgun", -1.0, 0.97, 1.03)
			_play(&"shot_body", -7.5, 0.86, 0.94)
		4:
			_play(&"fire_deagle", -1.5, 0.97, 1.04)
			_play(&"shot_body", -9.0, 0.92, 1.0)
		5:
			_play(&"fire_sniper", -1.0, 0.98, 1.02)
			_play(&"shot_body", -6.5, 0.80, 0.88)
		_:
			_play(&"fire", -2.5, 0.97, 1.03)
			_play(&"shot_body", -9.5, 0.96, 1.03)


## Hammer click when the trigger is pulled on an empty magazine.
func play_dry_fire() -> void:
	_play(&"click", -18.0, 0.88, 0.95)


## Knife swing: a short cloth whoosh. Pitching the reload-out sample far up
## reads as a blade cutting air without adding another audio asset.
func play_knife_swing() -> void:
	_play(&"reload_out", -19.0, 1.58, 1.78)


## Blade stopped on concrete / steel / wood. Pitched well below the bullet
## impact so a chained swing into a wall taps rather than cracks.
func play_knife_impact() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_impact_ms < 45:
		return
	_last_impact_ms = now
	_play(&"impact", -16.0, 0.56, 0.72)


## Alternates two footstep samples; slight pitch variation avoids a "machine gun" cadence.
func play_footstep() -> void:
	_footstep_toggle = not _footstep_toggle
	var key: StringName = &"footstep_a" if _footstep_toggle else &"footstep_b"
	_play(key, -15.0, 0.92, 1.08)


## Old magazine pulled free (reload step 2).
func play_reload_out() -> void:
	_play(&"reload_out", -8.0, 0.95, 1.05)


## Fresh magazine seated (reload step 4).
func play_reload_in() -> void:
	_play(&"reload_in", -7.0, 0.92, 1.08)


## Alternates a soft body hit and a metallic hit so repeated hits stay distinct.
func play_hit() -> void:
	_hit_toggle = not _hit_toggle
	var key: StringName = &"hit" if _hit_toggle else &"hit_metal"
	var vol: float = -4.0 if _hit_toggle else -7.0
	_play(key, vol, 0.92, 1.08)


## Aim in / out share the mechanical click with a subtle pitch shift.
func play_aim(is_aiming: bool) -> void:
	_play(&"aim", -13.0, 0.95 if is_aiming else 1.05, 0.98 if is_aiming else 1.1)


func play_click() -> void:
	_play(&"click", -11.0, 0.94, 1.06)


## Longer mechanical handle sound for the weapon-inspect animation.
func play_inspect() -> void:
	_play(&"reload_mag", -12.0, 0.96, 1.04)


# --- Detail cues ----------------------------------------------------------- #

## Short metallic tick when a round hits concrete/floor instead of a target.
## Throttled so sustained fire into a wall stays readable.
func play_impact() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_impact_ms < 45:
		return
	_last_impact_ms = now
	_play(&"impact", -10.0, 0.88, 1.14)


## Small brass tink when a spent casing lands on the range floor.
func play_shell_land() -> void:
	_play(&"shell_drop", -20.0, 0.92, 1.1)


## Heavier plastic/metal clatter as a dropped magazine hits the floor.
func play_mag_drop() -> void:
	_play(&"shell_drop", -15.0, 0.62, 0.72)


## Steel plate clang when enough rounds knock a target over.
func play_target_down() -> void:
	_play(&"target_down", -9.0, 0.96, 1.05)


## Slide/handling noise for swapping weapons, distinct from the ADS click.
func play_weapon_swap() -> void:
	_play(&"weapon_swap", -10.0, 0.96, 1.05)


## Confirmation sound when the ammo box tops up a calibre.
func play_pickup() -> void:
	_play(&"pickup", -13.0, 0.98, 1.05)


# --- Enemy cues (3D) ------------------------------------------------------- #
## Hostile sounds are positional so the player can localise a fight before
## seeing it. All five go through play_at_3d(); only the mix parameters differ.

## Distant rifle report. Pitched slightly down from the player's own AK so the
## two never blur into one "who fired" ambiguity.
func play_enemy_fire(pos: Vector3) -> void:
	play_at_3d(&"enemy_fire", pos, -3.0, 0.90, 0.97)


## Brief grunt when a round connects. Headshots get a higher, sharper read.
func play_enemy_hit(pos: Vector3, headshot: bool = false) -> void:
	play_at_3d(&"enemy_hit", pos, -6.0 if headshot else -9.0,
			1.05 if headshot else 0.94, 1.12 if headshot else 1.02)


## Vocal cue the moment a sentinel acquires the player — a warning that the
## fight has started, before the first shot lands.
func play_enemy_alert(pos: Vector3) -> void:
	play_at_3d(&"enemy_alert", pos, -8.0, 0.95, 1.05)


## Body-hit plus fall at the moment the hostile drops.
func play_enemy_death(pos: Vector3) -> void:
	play_at_3d(&"enemy_death", pos, -5.0, 0.92, 1.02)


## Mechanical magazine swap. Kept well below a gun report so it reads as a
## nearby detail rather than being mistaken for another shooter.
func play_enemy_reload(pos: Vector3) -> void:
	play_at_3d(&"enemy_reload", pos, -9.0, 0.97, 1.04)


## Mission result stings — generated tones, pitched well below gunfire.
func play_mission_success() -> void:
	_play(&"ui_success", -14.0)


func play_mission_fail() -> void:
	_play(&"ui_fail", -14.0)
