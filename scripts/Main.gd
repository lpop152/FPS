## Scene assembler. Builds a fully enclosed indoor firing range procedurally
## and wires subsystems together via typed signals. Every visual resource is
## generated at runtime (noise-based PBR maps, geometry) so the project stays
## dependency-free and always opens. Decorative geometry is non-colliding.
extends Node3D

@onready var _player: Player = $Player
@onready var _weapon: Weapon = $Player/Head/Cam/Weapon
@onready var _hud: HUD = $HUD
@onready var _menu: PauseMenu = $Menu

var _audio: AudioManager
var _bullet_holes: BulletHoleManager
var _ammo: AmmoInventory
## World interaction points and the closest one currently in range.
var _interactables: Array[Interactable] = []
var _near_interactable: Interactable
## True while an attachment UI / modal owns input (blocks F & weapon wheel).
var _ui_modal_open: bool = false
var _workbench_ui: AttachmentUI
var _wheel: WeaponWheel
## Timed-shooting mission system: terminal station + selectable challenges.
var _mission: TrainingMission
var _mission_ui: MissionUI
## Out-of-raid progression terminal: spends banked credits on permanent levels
## and perk-pool unlocks.
var _upgrade_ui: UpgradeTerminalUI
## Stash / shop / pre-raid loadout screens. Built lazily on first interaction.
var _stash_ui: StashUI
var _shop_ui: ShopUI
var _loadout_ui: LoadoutUI
## Deploy-gate map picker. Built lazily so a player who never deploys pays no UI cost.
var _map_ui: MapSelectUI

# Room envelope: width across X, from back wall (-Z) to entry wall (+Z).
const ROOM_HALF_W: float = 22.0
const ROOM_BACK_Z: float = -45.0
const ROOM_FRONT_Z: float = 12.0
const ROOM_H: float = 6.5

# Shared procedural texture sets, generated once in _ready.
var _tex_concrete: Dictionary = {}
var _tex_metal: Dictionary = {}
var _tex_rubber: Dictionary = {}


func _ready() -> void:
	InputSetup.setup()
	_build_textures()
	_build_environment()
	_build_range()
	_build_targets()
	_build_secret_target()
	_build_interactables()
	_ammo = AmmoInventory.new()
	_weapon.set_ammo_inventory(_ammo)
	_hud.bind_weapon(_weapon)
	_hud.bind_player(_player)
	_bullet_holes = BulletHoleManager.new()
	_bullet_holes.name = "BulletHoles"
	add_child(_bullet_holes)
	_weapon.set_bullet_hole_manager(_bullet_holes)
	_build_audio()
	_build_weapon_wheel()
	_build_mission_system()
	# Restore whatever the player has equipped in the meta layer, then surface
	# the result of the raid they just came back from.
	_apply_meta_loadout()
	if RunState.has_result():
		var result: Dictionary = RunState.result_snapshot()
		var summary: Dictionary = result.get("summary", {})
		var extracted: bool = bool(result.get("extracted", false))
		var secured: int = int(summary.get("secured", 0))
		var saved: int = int(summary.get("saved", 0))
		var lost: int = int(summary.get("lost", 0))
		if extracted:
			_hud.flash_message("撤离成功 · 入库 %d · 安全箱 %d" % [saved, secured])
		else:
			_hud.flash_message("行动失败 · 遗失 %d · 安全箱带回 %d" % [lost, secured])
		RunState.clear()


## Applies the prepared kit to the range view-model: only the carried guns are
## selectable and each one shows its own attachment row.
func _apply_meta_loadout() -> void:
	var slots: Array[int] = MetaSave.carried_weapon_slots()
	# No guns is a real loadout: pass the empty list through so the view-model
	# draws the knife instead of silently falling back to the AR-15.
	for entry: Variant in MetaSave.loadout.get("weapons", []):
		var item: Dictionary = entry as Dictionary
		var data: Dictionary = item.get("data", {})
		var slot: int = int(data.get("slot", 0))
		var row: Array = data.get("attachments", [])
		for at_slot: int in range(row.size()):
			_weapon.set_attachment(slot, at_slot, int(row[at_slot]))
	_weapon.set_carried_slots(slots)


## Mirrors gunsmith edits back into the stash's weapon records so a part swapped
## at the bench is still mounted the next time that gun is deployed.
func _sync_weapon_attachments() -> void:
	for slot: int in MetaSave.carried_weapon_slots():
		var row: Array = []
		for at_slot: int in range(Weapon.ATT_SLOT_NAMES.size()):
			row.append(_weapon.get_attachment(slot, at_slot))
		MetaSave.sync_weapon_attachments(slot, row)


## Creates the audio bus and wires every gameplay cue to it. Systems stay
## decoupled: Weapon/Player only emit signals; Main decides what they sound like.
func _build_audio() -> void:
	_audio = AudioManager.new()
	_audio.name = "AudioManager"
	add_child(_audio)

	# Read the active slot at fire time so each gun keeps its own report.
	_weapon.shot_fired.connect(func() -> void: _audio.play_fire(
			_weapon.current_slot, _weapon.has_suppressor()))
	_weapon.dry_fired.connect(_audio.play_dry_fire)
	_weapon.melee_swung.connect(_audio.play_knife_swing)
	_weapon.knife_impacted.connect(_audio.play_knife_impact)
	_weapon.bullet_impacted.connect(_audio.play_impact)
	_weapon.shell_landed.connect(_audio.play_shell_land)
	_weapon.mag_landed.connect(_audio.play_mag_drop)
	_weapon.hit_confirmed.connect(_audio.play_hit)
	_weapon.aim_state_changed.connect(_audio.play_aim)
	_weapon.reload_mag_out.connect(_audio.play_reload_out)
	_weapon.reload_mag_in.connect(_audio.play_reload_in)
	_weapon.fire_mode_changed.connect(func(_is_auto: bool) -> void: _audio.play_click())
	_weapon.weapon_changed.connect(func(_slot: int, _name: String, _cur: int, _res: int, _auto: bool) -> void: _audio.play_weapon_swap())
	_weapon.inspect_started.connect(_audio.play_inspect)
	_player.footstep.connect(_audio.play_footstep)


## Creates the hold-TAB weapon wheel and gives it the references it needs.
func _build_weapon_wheel() -> void:
	_wheel = WeaponWheel.new()
	_wheel.name = "WeaponWheel"
	add_child(_wheel)
	_wheel.bind(_weapon, _menu)


func _process(delta: float) -> void:
	# Mission countdown only advances while gameplay is live (the select/result
	# panels pause the tree, so this is safe) and a run is actually active.
	if _mission != null and _mission.is_running():
		_mission.update(delta)
	_update_proximity()


func _unhandled_input(_event: InputEvent) -> void:
	# Gameplay keys must never leak into an open panel (R reloading, 1..6
	# swapping guns behind the stash, F interacting through the shop).
	if _ui_modal_open or _menu.is_open():
		return
	if Input.is_action_just_pressed("interact"):
		_do_interact()
	if Input.is_action_just_pressed("reload"):
		_weapon.reload()
	if Input.is_action_just_pressed("inspect"):
		_weapon.inspect()
	if Input.is_action_just_pressed("toggle_fire_mode"):
		_weapon.toggle_fire_mode()
	if Input.is_action_just_pressed("draw_knife"):
		_weapon.draw_knife()
		_hud.flash_message("已收枪 · 战术匕首")
	# Number keys address the packed guns by position (1 = first packed gun).
	for i: int in range(Weapon.WEAPON_NAMES.size()):
		if Input.is_action_just_pressed("slot_%d" % (i + 1)):
			_weapon.switch_to_carried(i)
			break


# --------------------------------------------------------------------------- #
# Procedural PBR texture sets: albedo + roughness + normal, built from noise.
# No image files are needed — everything is generated in memory at startup.
# --------------------------------------------------------------------------- #
func _build_textures() -> void:
	_tex_concrete = _make_pbr_set(1001, Color(0.42, 0.45, 0.49), 0.11, 0.72, 0.95, 2.2, 128)
	_tex_metal = _make_pbr_set(2002, Color(0.52, 0.55, 0.59), 0.24, 0.25, 0.55, 1.6, 96)
	_tex_rubber = _make_pbr_set(3003, Color(0.16, 0.18, 0.19), 0.35, 0.82, 0.98, 3.0, 96)


## Returns {"albedo": Texture2D, "rough": Texture2D, "normal": Texture2D}.
func _make_pbr_set(seed_val: int, base: Color, freq: float, rough_lo: float,
		rough_hi: float, normal_strength: float, size: int) -> Dictionary:
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = seed_val
	noise.frequency = freq
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.5

	var heights: PackedFloat32Array = PackedFloat32Array()
	heights.resize(size * size)
	for y: int in range(size):
		for x: int in range(size):
			heights[y * size + x] = noise.get_noise_2d(float(x), float(y))

	var albedo_img: Image = Image.create(size, size, false, Image.FORMAT_RGB8)
	var rough_img: Image = Image.create(size, size, false, Image.FORMAT_RGB8)
	var normal_img: Image = Image.create(size, size, false, Image.FORMAT_RGB8)

	for y: int in range(size):
		for x: int in range(size):
			var h: float = heights[y * size + x]
			var shade: float = clampf(0.86 + h * 0.26, 0.0, 1.15)
			albedo_img.set_pixel(x, y, Color(
					clampf(base.r * shade, 0.0, 1.0),
					clampf(base.g * shade, 0.0, 1.0),
					clampf(base.b * shade, 0.0, 1.0), 1.0))
			var r: float = clampf(rough_lo + (h * 0.5 + 0.5) * (rough_hi - rough_lo), 0.0, 1.0)
			rough_img.set_pixel(x, y, Color(r, r, r, 1.0))

			var xl: int = maxi(0, x - 1)
			var xr: int = mini(size - 1, x + 1)
			var yu: int = maxi(0, y - 1)
			var yd: int = mini(size - 1, y + 1)
			var dx: float = (heights[y * size + xr] - heights[y * size + xl]) * normal_strength
			var dy: float = (heights[yd * size + x] - heights[yu * size + x]) * normal_strength
			var n: Vector3 = Vector3(-dx, -dy, 1.0).normalized()
			normal_img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1.0))

	return {
		"albedo": ImageTexture.create_from_image(albedo_img),
		"rough": ImageTexture.create_from_image(rough_img),
		"normal": ImageTexture.create_from_image(normal_img),
	}


## Builds a triplanar PBR material from a generated texture set.
func _make_pbr_material(tint: Color, metallic: float, tex: Dictionary, tile: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.albedo_texture = tex.get("albedo") as Texture2D
	mat.metallic = metallic
	mat.roughness = 0.8
	mat.roughness_texture = tex.get("rough") as Texture2D
	mat.normal_enabled = true
	mat.normal_texture = tex.get("normal") as Texture2D
	mat.normal_scale = 0.6
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(tile, tile, tile)
	return mat


# --------------------------------------------------------------------------- #
# Filmic post-processing: ACES/AGX tonemap, bloom, AO, volumetric fog.
# --------------------------------------------------------------------------- #
func _build_environment() -> void:
	var world_env: WorldEnvironment = WorldEnvironment.new()
	var env: Environment = Environment.new()

	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.024, 0.032)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.32, 0.37, 0.40)
	env.ambient_light_energy = 0.42

	# Film-like tone curve keeps bright lamps from clipping to flat white.
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.15
	env.tonemap_white = 1.1

	# Bloom makes emissive lamp panels and muzzle flash glow naturally.
	env.glow_enabled = true
	env.glow_intensity = 0.75
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 2.0
	env.glow_bloom = 0.12
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE

	# Screen-space ambient occlusion adds contact shadows where surfaces meet.
	env.ssao_enabled = true
	env.ssao_radius = 2.4
	env.ssao_intensity = 1.35
	env.set("ssao_light_affect", 0.75)

	# Distance fog with aerial perspective gives the long lanes depth.
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.115, 0.135, 0.145)
	env.fog_density = 0.009
	env.fog_aerial_perspective = 0.28

	# Volumetric fog lets the spotlights show faint light shafts in the air.
	env.set("volumetric_fog_enabled", true)
	env.set("volumetric_fog_density", 0.008)
	env.set("volumetric_fog_albedo", Color(0.55, 0.62, 0.72))
	env.set("volumetric_fog_anisotropy", 0.35)

	world_env.environment = env
	add_child(world_env)


# --------------------------------------------------------------------------- #
# Range build. The whole hall (shell, dressing, glass partitions, lighting) is
# delegated to RangeArt so this file stays about gameplay wiring.
# --------------------------------------------------------------------------- #
func _build_range() -> void:
	var art: RangeArt = RangeArt.new()
	art.name = "RangeArt"
	add_child(art)
	art.setup({
		"concrete": _tex_concrete,
		"metal": _tex_metal,
		"rubber": _tex_rubber,
	})


# --------------------------------------------------------------------------- #
# Interactable stations: ammo box + gun workbench, placed against the entry
# wall behind the spawn point (+Z), so the player turns around to use them.
# --------------------------------------------------------------------------- #
func _build_interactables() -> void:
	# A prep row along the entry wall (z≈10.4), behind the spawn so the player
	# turns around to kit up. Six stations, evenly spaced, none blocks the lane.
	var row: Array[Dictionary] = [
		{"name": "AmmoBox", "kind": Interactable.Kind.AMMO_BOX, "x": -10.4},
		{"name": "Workbench", "kind": Interactable.Kind.WORKBENCH, "x": -6.2},
		{"name": "UpgradeTerminal", "kind": Interactable.Kind.UPGRADE, "x": -2.0},
		{"name": "StashLocker", "kind": Interactable.Kind.STASH, "x": 2.0},
		{"name": "ShopKiosk", "kind": Interactable.Kind.SHOP, "x": 6.2},
		{"name": "LoadoutRack", "kind": Interactable.Kind.LOADOUT, "x": 10.4},
	]
	for entry: Dictionary in row:
		var station: Interactable = Interactable.new()
		station.name = String(entry["name"])
		station.kind = int(entry["kind"])
		station.position = Vector3(float(entry["x"]), 0.0, 10.4)
		# Backboards face into the room (-Z side toward the player).
		station.rotation.y = PI
		add_child(station)
		_interactables.append(station)

	# Terminal sits front-left of the spawn (spawn faces -Z), clear of the
	# central firing lane so it never blocks shots downrange.
	var terminal: Interactable = Interactable.new()
	terminal.name = "TrainingTerminal"
	terminal.kind = Interactable.Kind.TERMINAL
	terminal.position = Vector3(-5.0, 0.0, 0.5)
	terminal.rotation.y = deg_to_rad(35.0)
	add_child(terminal)
	_interactables.append(terminal)

	# Deployment gate: teleports into the standalone, randomly generated P0 raid.
	# Placed front-right of spawn, clear of the centre firing lane.
	var deploy: Interactable = Interactable.new()
	deploy.name = "DeployGate"
	deploy.kind = Interactable.Kind.DEPLOY
	deploy.position = Vector3(5.0, 0.0, 0.5)
	deploy.rotation.y = deg_to_rad(-35.0)
	add_child(deploy)
	_interactables.append(deploy)


## Finds the closest station within radius. Also requires the player to be
## roughly facing it (dot > 0) so you don't interact with something behind you.
func _update_proximity() -> void:
	_near_interactable = null
	if _ui_modal_open or _menu.is_open():
		_hud.set_interact_prompt("")
		return
	var best: float = INF
	var player_pos: Vector3 = _player.global_position
	var forward: Vector3 = -_player.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	for station: Interactable in _interactables:
		var to: Vector3 = station.global_position - player_pos
		to.y = 0.0
		var dist: float = to.length()
		if dist > station.interact_radius or dist >= best:
			continue
		if to.normalized().dot(forward) < 0.0:
			continue
		best = dist
		_near_interactable = station
	if _near_interactable != null:
		_hud.set_interact_prompt(_station_prompt(_near_interactable))
	else:
		_hud.set_interact_prompt("")


## Refreshes the prompt text with the ammo type the current weapon would get.
func _station_prompt(station: Interactable) -> String:
	if station.kind == Interactable.Kind.AMMO_BOX:
		var type_name: String = AmmoInventory.TYPE_NAMES[_ammo_type_for_interaction()]
		if _weapon.is_unarmed():
			return "[F] 补充%s（空手 · 数字键切回枪械）" % type_name
		return "[F] 补充%s" % type_name
	return station.prompt


func _do_interact() -> void:
	if _near_interactable == null:
		return
	match _near_interactable.kind:
		Interactable.Kind.AMMO_BOX:
			_refill_ammo()
		Interactable.Kind.WORKBENCH:
			_open_workbench()
		Interactable.Kind.TERMINAL:
			_open_mission_panel()
		Interactable.Kind.DEPLOY:
			_open_map_select()
		Interactable.Kind.UPGRADE:
			_open_upgrade_terminal()
		Interactable.Kind.STASH:
			_open_stash()
		Interactable.Kind.SHOP:
			_open_shop()
		Interactable.Kind.LOADOUT:
			_open_loadout()


## Opens the gunsmith UI (built lazily, bound to weapon + pause menu).
func _open_workbench() -> void:
	# Gunsmith slots are indexed by gun; nothing to tune while holding a knife.
	if _weapon.is_unarmed():
		_hud.flash_message("空手状态 · 先到装备架携带枪械")
		return
	if _workbench_ui == null:
		_workbench_ui = AttachmentUI.new()
		_workbench_ui.name = "AttachmentUI"
		add_child(_workbench_ui)
		_workbench_ui.bind(_weapon, _menu)
		_workbench_ui.closed.connect(func() -> void:
			# Parts swapped at the bench follow the gun back into the stash.
			_sync_weapon_attachments()
			_on_modal_closed())
	_begin_modal()
	_workbench_ui.open()


## Opens the stash (browse / sell everything hauled out of raids).
func _open_stash() -> void:
	if _stash_ui == null:
		_stash_ui = StashUI.new()
		_stash_ui.name = "StashUI"
		add_child(_stash_ui)
		_stash_ui.closed.connect(_on_modal_closed)
	_begin_modal()
	_stash_ui.open()


## Opens the requisition shop (buy guns, parts, ammo, meds and gear).
func _open_shop() -> void:
	if _shop_ui == null:
		_shop_ui = ShopUI.new()
		_shop_ui.name = "ShopUI"
		add_child(_shop_ui)
		_shop_ui.closed.connect(_on_modal_closed)
	_begin_modal()
	_shop_ui.open()


## Opens the pre-raid loadout screen (equip gear, pack the bag, pick safe-box
## contents). Called from the rack and automatically before deploying.
func _open_loadout() -> void:
	if _loadout_ui == null:
		_loadout_ui = LoadoutUI.new()
		_loadout_ui.name = "LoadoutUI"
		add_child(_loadout_ui)
		_loadout_ui.closed.connect(_on_loadout_closed)
	_begin_modal()
	_loadout_ui.open()


## Repacking changes which guns are carried and which parts they wear, so the
## range view-model is rebuilt from the meta save before the modal releases.
func _on_loadout_closed() -> void:
	_apply_meta_loadout()
	_on_modal_closed()


func _begin_modal() -> void:
	_ui_modal_open = true
	# Lock the pause menu too: its ESC handler runs in _input (before the modal's
	# _unhandled_input), so without this ESC would stack the menu on top.
	if _menu != null:
		_menu.input_locked = true
	if _wheel != null:
		_wheel.input_locked = true


func _on_modal_closed() -> void:
	_ui_modal_open = false
	if _menu != null and not _menu.is_open():
		_menu.input_locked = false
	if _wheel != null:
		_wheel.input_locked = false


## Opens the meta-progression terminal (permanent upgrades + perk unlocks).
func _open_upgrade_terminal() -> void:
	if _upgrade_ui == null:
		_upgrade_ui = UpgradeTerminalUI.new()
		_upgrade_ui.name = "UpgradeTerminalUI"
		add_child(_upgrade_ui)
		_upgrade_ui.closed.connect(_on_modal_closed)
	_begin_modal()
	_upgrade_ui.open()


## Creates the timed-shooting mission manager + terminal UI and wires scoring.
func _build_mission_system() -> void:
	_mission = TrainingMission.new()
	_mission_ui = MissionUI.new()
	_mission_ui.name = "MissionUI"
	add_child(_mission_ui)
	_mission_ui.bind(_mission, _menu)

	# Score only confirmed TARGET hits; misses never count.
	_weapon.hit_confirmed.connect(func() -> void: _mission.register_hit())
	_weapon.shot_fired.connect(func() -> void: _mission.register_shot())

	# A run ending (success or timeout) shows the result panel.
	_mission.finished.connect(func(success: bool, hits: int, target: int, score: int, grade: String) -> void:
		if _audio != null:
			if success:
				_audio.play_mission_success()
			else:
				_audio.play_mission_fail()
		_mission_ui.show_result(success, hits, target, score, grade))

	# Mission UI closing must release the shared modal/input lock.
	_mission_ui.closed.connect(_on_modal_closed)
	_mission_ui.mission_accepted.connect(_on_mission_accepted)


func _open_mission_panel() -> void:
	if _mission_ui == null:
		return
	_begin_modal()
	_mission_ui.open()


## Opens the deployment map picker. Selection itself is committed by the panel;
## this gate only owns the modal/input lock shared with the other stations.
func _open_map_select() -> void:
	if _map_ui == null:
		_map_ui = MapSelectUI.new()
		_map_ui.name = "MapSelectUI"
		add_child(_map_ui)
		_map_ui.closed.connect(_on_modal_closed)
		_map_ui.deploy_requested.connect(_on_map_deploy)
	_begin_modal()
	_map_ui.open()


func _on_map_deploy() -> void:
	# Closing first restores input/modal state before the scene change, so the
	# raid does not inherit a stale modal count from the range.
	if _map_ui != null and _map_ui.is_open():
		_map_ui.close()
	_deploy_to_raid()


## Snapshots the prepared kit (guns, gear, packed bag, safe box) and enters the
## standalone raid. Ammo boxes are opened here, so the raid only ever reads.
func _deploy_to_raid() -> void:
	# Deploying with no guns is allowed — the operator carries the knife. The
	# loadout screen is still reachable from the rack if they want to gear up.
	if MetaSave.carried_weapon_slots().is_empty():
		_hud.flash_message("未携带枪械 · 以战术匕首部署")
	if _loadout_ui != null and _loadout_ui.is_open():
		_loadout_ui.close()
	var payload: Dictionary = MetaSave.build_raid_payload()
	RunState.prepare_raid(payload)
	RunState.begin_raid(randi())
	if _hud != null:
		_hud.flash_message("部署中 · %s" % RunState.map_name())
	get_tree().change_scene_to_file(RunState.RAID_SCENE)


func _on_mission_accepted(index: int) -> void:
	# Panel already closed (gameplay resumed) before this fires.
	if _mission == null:
		return
	_mission.start(index)
	if _audio != null:
		_audio.play_click()
	if _hud != null:
		_hud.flash_message("任务开始 · %s" % _mission.level_name(index))


## Which calibre an ammo station feeds. While the knife is drawn the first
## packed gun still defines the refill target — holstering must not disable
## the station or silently switch the calibre to rifle.
func _ammo_type_for_interaction() -> int:
	if _weapon.is_unarmed() and _weapon.carried_count() > 0:
		return Weapon.SLOT_AMMO_TYPE[_weapon.carried_slot_at(0)]
	return _weapon.current_ammo_type()


## Tops up the current weapon's calibre and reports how many rounds were added.
func _refill_ammo() -> void:
	var ammo_type: int = _ammo_type_for_interaction()
	var before: int = _ammo.get_ammo(ammo_type)
	var per_type: Array[int] = [120, 60, 40]  # rifle / pistol / shells per use
	var added: int = _ammo.add_ammo(ammo_type, per_type[ammo_type])
	var type_name: String = AmmoInventory.TYPE_NAMES[ammo_type]
	if added > 0:
		_hud.flash_message("%s +%d" % [type_name, added])
		if _audio != null:
			_audio.play_pickup()
	else:
		_hud.flash_message("%s 已满" % type_name)
		if _audio != null:
			_audio.play_click()
	# `before` kept for potential analytics; harmless otherwise.
	var _unused: int = before


# --------------------------------------------------------------------------- #
# Targets — behaviour unchanged, now with bullseye rings and metal framing.
# --------------------------------------------------------------------------- #
func _build_targets() -> void:
	# One target per 6 m bay, staggered in depth so the hall never reads flat.
	_make_target("Target_Static1", Vector3(-6, 1.6, -22), false, 3)
	_make_target("Target_Static2", Vector3(6, 2.0, -28), false, 3)
	_make_target("Target_Static3", Vector3(0, 1.4, -36), false, 3)
	_make_target("Target_Moving1", Vector3(-12, 1.7, -25), true, 3)
	_make_target("Target_Moving2", Vector3(12, 1.5, -32), true, 2)


## Easter egg: a photo plate on the right wall, midway down the hall — far
## enough off the firing lanes to feel tucked away, close enough (≈26 m) to be
## spotted when the player turns right. Each hit pays 1000 credits into the
## meta layer. Kept as its own node so the reward wiring stays out of the
## target/mission systems.
func _build_secret_target() -> void:
	var plate: SecretTarget = SecretTarget.new()
	plate.name = "SecretTarget"
	# Right wall inner face is x≈21.7. Sit just inside it at z=-12; yaw -52°
	# points the photo's +Z normal back at the spawn (0, 1.6, 4). This spot was
	# ray-tested clear of the glass lane dividers (which sit near z≈-1).
	plate.position = Vector3(20.5, 1.7, -12.0)
	plate.rotation_degrees = Vector3(0, -52, 0)
	plate.reward = 1000
	var tex: Texture2D = load("res://assets/secret_target.jpg") as Texture2D
	plate.photo_texture = tex
	plate.secret_hit.connect(_on_secret_hit)
	# The plate builds its own frame/photo/flash/collision in _ready(); adding
	# it last means that setup runs with the texture already injected.
	add_child(plate)


## Pays out the plate's bounty and surfaces it in the HUD + audio bus.
func _on_secret_hit(amount: int) -> void:
	MetaSave.grant_credits(amount)
	_hud.flash_message("隐藏彩蛋 · +%d 货币" % amount)
	if _audio != null:
		_audio.play_pickup()


func _make_target(name: String, pos: Vector3, moving: bool, hits: int) -> void:
	var target: Target = Target.new()
	target.name = name
	target.position = pos
	# Steel clank only when the last hit tips the whole target over.
	target.target_hit.connect(func(remaining: int) -> void:
		if remaining <= 0 and _audio != null:
			_audio.play_target_down())
	target.set("is_moving", moving)
	target.set("hits_to_down", hits)

	# Hinge at ground level (world y=0). The target origin sits at `pos.y`, so
	# the hinge is `pos.y` below it locally. Every visual part is parented here,
	# making the whole assembly tip over together around the floor contact point
	# (instead of just the pole spinning about its own centre and floating).
	var pivot: Node3D = Node3D.new()
	pivot.name = "Pivot"
	pivot.position = Vector3(0, -pos.y, 0)
	target.add_child(pivot)

	var cy: float = pos.y  # face-centre height above the ground

	# Main cream-coloured face — Target.gd flashes this node on hit.
	var face: MeshInstance3D = MeshInstance3D.new()
	face.name = "Face"
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.6
	cyl.bottom_radius = 0.6
	cyl.height = 0.08
	face.mesh = cyl
	face.rotation_degrees = Vector3(90, 0, 0)
	face.position = Vector3(0, cy, 0.05)
	face.material_override = _make_material(Color(0.92, 0.88, 0.78), 0.0, 0.85)
	pivot.add_child(face)

	# Concentric scoring rings.
	var ring_mat: StandardMaterial3D = _make_material(Color(0.85, 0.18, 0.14), 0.0, 0.8)
	for i: int in range(3):
		var rr: float = 0.48 - float(i) * 0.15
		var ring: MeshInstance3D = MeshInstance3D.new()
		var rm: CylinderMesh = CylinderMesh.new()
		rm.top_radius = rr
		rm.bottom_radius = rr
		rm.height = 0.085
		ring.mesh = rm
		ring.rotation_degrees = Vector3(90, 0, 0)
		ring.position = Vector3(0, cy, 0.055 + float(i) * 0.002)
		ring.material_override = (ring_mat if i % 2 == 0 else _make_material(Color(0.12, 0.13, 0.15), 0.0, 0.8))
		pivot.add_child(ring)

	var dot: MeshInstance3D = MeshInstance3D.new()
	var dot_mesh: CylinderMesh = CylinderMesh.new()
	dot_mesh.top_radius = 0.1
	dot_mesh.bottom_radius = 0.1
	dot_mesh.height = 0.09
	dot.mesh = dot_mesh
	dot.rotation_degrees = Vector3(90, 0, 0)
	dot.position = Vector3(0, cy, 0.1)
	dot.material_override = _make_material(Color(0.2, 0.2, 0.22), 0.0, 0.7)
	pivot.add_child(dot)

	# Metal rim around the target face.
	var rim: MeshInstance3D = MeshInstance3D.new()
	var rim_mesh: CylinderMesh = CylinderMesh.new()
	rim_mesh.top_radius = 0.65
	rim_mesh.bottom_radius = 0.65
	rim_mesh.height = 0.05
	rim.mesh = rim_mesh
	rim.rotation_degrees = Vector3(90, 0, 0)
	rim.position = Vector3(0, cy, 0.04)
	rim.material_override = _make_pbr_material(Color(0.75, 0.78, 0.8), 0.8, _tex_metal, 1.0)
	pivot.add_child(rim)

	# Stand: spans exactly from the ground (pivot y=0) up to the face centre,
	# so its base always touches the floor regardless of target height.
	var stand: MeshInstance3D = MeshInstance3D.new()
	stand.name = "Stand"
	var pole: BoxMesh = BoxMesh.new()
	pole.size = Vector3(0.1, cy, 0.1)
	stand.mesh = pole
	stand.position = Vector3(0, cy * 0.5, 0)
	stand.material_override = _make_material(Color(0.3, 0.3, 0.32), 0.6, 0.6)
	pivot.add_child(stand)

	# Collision stays a DIRECT child of the StaticBody3D (a CollisionShape under
	# an intermediate plain Node3D is ignored by the physics server). It does not
	# need to tip with the visuals — take_hit() ignores hits while _down.
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.height = 0.16
	shape.radius = 0.6
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.rotation_degrees = Vector3(90, 0, 0)
	col.position = Vector3(0, 0, 0.05)
	target.add_child(col)

	# Add to the scene only after the full subtree exists, so @onready
	# references (Face/Pivot) resolve when Target._ready() runs.
	add_child(target)


# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #
func _make_material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	return mat


func _make_emissive(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = _make_material(color, 0.0, 0.5)
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	return mat
