## Raid level: a self-contained, randomly generated scene reached by deploying
## from the range. Owns the whole loop — grid-inventory looting, combat,
## extraction, death — and reports results before returning to the range.
## Independent: can be run directly (F6) with no range context.
extends Node3D

@onready var _player: Player = $Player
@onready var _weapon: Weapon = $Player/Head/Cam/Weapon
@onready var _hud: HUD = $HUD
@onready var _menu: PauseMenu = $Menu

const EXTRACT_DWELL: float = 3.0
## Raid clock (T1): hard deployment timer. `_reason_label()` has had a
## `&"timeout"` branch all along — this is what finally makes it reachable.
const RAID_TIME_LIMIT: float = 300.0
## Perk-draft hold (T4): seconds of calm after the last hostile disengages
## before the offer opens. Taking damage resets it.
const DRAFT_CALM_DELAY: float = 2.5
## Hard cap on kill drops still lying around (T2); beyond it no new drop spawns.
const KILL_DROP_CAP: int = 24

## Single source of truth for which inputs are legal during a raid.
var _flow: RaidFlow = RaidFlow.new()

## Either the procedural warehouse grid or the downloaded metro station. Both
## expose the same marker API (build/spawn/loot/enemy/extract/nav/cover).
var _rooms
var _loots: Array[Lootable] = []
var _extract: ExtractionZone
## The garrison posted by the room generator. Kept as a list so the level can
## tell "one of three" from "all clear" — the single-sentinel version could not.
var _enemies: Array[Enemy] = []
var _player_health: HealthComponent
var _inventory: InventoryComponent
## Secure container grid: loot parked here survives death, so it is a second,
## much smaller packing puzzle with completely different stakes.
var _secure: InventoryComponent
var _ammo: AmmoInventory
## Med-wheel/treatment state lives here so the components stay dumb views.
var _med_wheel: MedWheel
var _med_bar: MedUseBar
var _med_using: bool = false
var _med_item: LootItem = null
var _med_grid: InventoryComponent = null
var _med_total: float = 0.0
var _med_elapsed: float = 0.0
var _med_planned: int = 0
var _med_healed: int = 0
var _holes: BulletHoleManager
var _audio: AudioManager
var _ui: InventoryUI
var _pickup: ModifierPickupUI
var _dropped: Array[DroppedItem] = []
## Lootable whose container is currently shown in the backpack UI, if any.
var _open_container: Lootable = null

## Bag geometry before run-scoped perk bonuses (rig/backpack already applied).
var _base_bag_size: Vector2i = Vector2i(6, 1)
## Live copy of the equipped armour/helmet, with durability burned by hits.
var _gear: Dictionary = {}
var _armor_pct: int = 0
var _armor_dur: int = 0
var _armor_max: int = 0
var _helmet_pct: int = 0
var _helmet_dur: int = 0
var _helmet_max: int = 0
var _armor_broken: bool = false

var _near_loot: Lootable = null
var _near_drop: DroppedItem = null
var _dwell: float = 0.0
var _finished: bool = false
var _kills: int = 0
var _result_layer: CanvasLayer
## Raid clock state (T1): remaining seconds + one-shot threshold flags.
var _time_left: float = 0.0
var _clock_60_warned: bool = false
var _clock_30_warned: bool = false
## Deferred perk draft (T4): a kill queued an offer that is waiting for the
## firefight to end and the operator to stay calm for DRAFT_CALM_DELAY.
var _draft_pending: bool = false
var _calm_timer: float = 0.0


func _ready() -> void:
	InputSetup.setup()
	# Main already prepared the run when deploying; direct F6 runs still need
	# to initialise themselves. Never reset a prepared modifier stack here.
	var seed_value: int = RunState.raid_seed if RunState.raid_initialized \
			and RunState.raid_seed != 0 else randi()
	if not RunState.raid_initialized:
		RunState.begin_raid(seed_value)

	if RunState.selected_map == RunState.MAP_METRO:
		_rooms = MetroMap.new()
	else:
		_rooms = RoomGenerator.new()
	_rooms.name = "Rooms"
	add_child(_rooms)
	_rooms.build(seed_value)
	_player.global_position = _rooms.spawn_pos

	_wire_gameplay()
	_apply_run_modifiers()
	_wire_events()
	_place_content()
	# The deployment clock starts before play begins, so the very first frame
	# already shows a running timer (T1).
	_time_left = RAID_TIME_LIMIT
	_flow.enter(RaidFlow.State.ACTIVE)
	var start_ammo: Array = RunState.carried_ammo()
	var ammo_total: int = int(start_ammo[0]) + int(start_ammo[1]) + int(start_ammo[2])
	var area: String = RunState.map_name()
	if _weapon.is_unarmed():
		_hud.flash_message("部署完成 · %s · 空手携行战术匕首" % area)
	else:
		_hud.flash_message("部署完成 · %s · 备弹 %d 发 · 搜刮后前往撤离区" % [area, ammo_total])


func _place_content() -> void:
	# One wall-hugging container per non-spawn room (some deep rooms get two),
	# with kind and facing chosen by the room generator from the room archetype.
	for spawn: Dictionary in _rooms.loot_spawns:
		var cache: Lootable = Lootable.new()
		cache.name = "LootCache"
		cache.position = spawn.get("pos", Vector3.ZERO)
		cache.rotation.y = float(spawn.get("yaw", 0.0))
		cache.kind = int(spawn.get("kind", Lootable.Kind.CRATE))
		cache.tier = int(spawn.get("tier", 0))
		add_child(cache)
		cache.collected.connect(_on_loot_collected)
		_loots.append(cache)
	if _loots.is_empty():
		var cache: Lootable = Lootable.new()
		cache.name = "LootCache"
		cache.position = _rooms.loot_pos
		add_child(cache)
		cache.collected.connect(_on_loot_collected)
		_loots.append(cache)

	_extract = ExtractionZone.new()
	_extract.name = "Extraction"
	_extract.position = _rooms.extract_pos
	add_child(_extract)

	# Garrison: one hostile per deep room, capped by RoomGenerator. Each gets a
	# stable id so kill-based systems (objectives, stats) can tell them apart.
	var spawns: Array[Vector3] = _rooms.enemy_spawns.duplicate()
	if spawns.is_empty():
		spawns.append(_rooms.enemy_pos)
	for i: int in spawns.size():
		var foe: Enemy = Enemy.new()
		foe.name = "Sentinel%d" % (i + 1)
		foe.enemy_id = StringName("sentinel_%02d" % (i + 1))
		foe.position = spawns[i]
		add_child(foe)
		foe.setup(_player, RunState.modifier_stack.stat("enemy_sight"),
				_rooms.nav_region, _rooms.cover_spots)
		# Hostile audio rides on typed signals; the sentinel never touches the
		# sound bus itself, and every cue plays at the emitter's world position.
		foe.fired.connect(func(pos: Vector3) -> void: _audio.play_enemy_fire(pos))
		foe.wounded.connect(func(pos: Vector3, hs: bool) -> void:
				_audio.play_enemy_hit(pos, hs))
		foe.alerted.connect(func(pos: Vector3) -> void: _audio.play_enemy_alert(pos))
		foe.died_at.connect(func(pos: Vector3) -> void: _audio.play_enemy_death(pos))
		foe.reloading.connect(func(pos: Vector3) -> void: _audio.play_enemy_reload(pos))
		_enemies.append(foe)


func _wire_gameplay() -> void:
	# The shared calibre pool starts with the rounds actually carried in (the
	# ammo boxes were opened at deploy time). Each gun keeps its loaded mag.
	_ammo = AmmoInventory.new()
	var carried_ammo: Array = RunState.carried_ammo()
	_ammo.set_all(int(carried_ammo[0]), int(carried_ammo[1]), int(carried_ammo[2]))
	_weapon.set_ammo_inventory(_ammo)
	_holes = BulletHoleManager.new()
	_holes.name = "BulletHoles"
	add_child(_holes)
	_weapon.set_bullet_hole_manager(_holes)
	_hud.bind_weapon(_weapon)
	_hud.bind_player(_player)

	# Grid backpack: pocket row + rig rows + backpack rows, already resolved by
	# MetaSave from the prepared kit. Items occupy rectangular footprints.
	_inventory = InventoryComponent.new()
	_base_bag_size = RunState.bag_size()
	_inventory.set_size(_base_bag_size.x, _base_bag_size.y)
	# Raid pickups stay as physical boxes in the grid. The player chooses when
	# to open one by dragging it onto a matching weapon slot in the loadout
	# panel; MetaSave still unpacks boxes packed from the stash at deploy.
	_fill_grid(_inventory, RunState.carried_bag())
	_inventory.changed.connect(_on_inventory_changed)
	_hud.bind_inventory(_inventory)

	# Secure container: empty if none is equipped.
	_secure = InventoryComponent.new()
	var sec: Vector2i = RunState.secure_size()
	var has_secure: bool = sec.x > 0 and sec.y > 0
	_secure.set_size(maxi(1, sec.x), maxi(1, sec.y))
	if has_secure:
		_fill_grid(_secure, RunState.carried_secure())

	_apply_gear(RunState.carried_gear())

	# Long-press-5 medical wheel and its treatment progress bar. Both are views:
	# the wheel reports a chosen item, RaidLevel owns all treatment rules.
	_med_wheel = MedWheel.new()
	_med_wheel.name = "MedWheel"
	add_child(_med_wheel)
	_med_wheel.bind_grids([_inventory, _secure])
	_med_wheel.med_confirmed.connect(_on_med_confirmed)
	_med_wheel.slot_tapped.connect(_on_slot_tapped)
	_med_wheel.no_meds.connect(func() -> void: _hud.flash_message("没有可用药物"))
	_med_bar = MedUseBar.new()
	_med_bar.name = "MedUseBar"
	add_child(_med_bar)

	_audio = AudioManager.new()
	_audio.name = "AudioManager"
	add_child(_audio)
	_weapon.shot_fired.connect(func() -> void: _audio.play_fire(_weapon.current_slot, _weapon.has_suppressor()))
	_weapon.dry_fired.connect(_audio.play_dry_fire)
	_weapon.melee_swung.connect(_audio.play_knife_swing)
	_weapon.knife_impacted.connect(_audio.play_knife_impact)
	_weapon.bullet_impacted.connect(_audio.play_impact)
	_weapon.shell_landed.connect(_audio.play_shell_land)
	_weapon.mag_landed.connect(_audio.play_mag_drop)
	_weapon.hit_confirmed.connect(_audio.play_hit)
	_weapon.reload_mag_out.connect(_audio.play_reload_out)
	_weapon.reload_mag_in.connect(_audio.play_reload_in)
	_player.footstep.connect(_audio.play_footstep)
	# Vaults are audible and the landing carries like a hard footfall, so the
	# AI can react to a player mounting a platform instead of ignoring it.
	_player.climb_started.connect(_audio.play_footstep)
	_player.climb_finished.connect(func() -> void:
		_audio.play_footstep()
		_emit_noise(_player.global_position, Combat.NOISE_STEP_RUN, &"climb"))

	# --- Hearing ---------------------------------------------------------- #
	# Every player action that makes a noise broadcasts how far it carries. The
	# enemies subscribe to EventBus directly, so this is the only place that
	# knows what the player is doing — the AI stays source-agnostic.
	_weapon.shot_fired.connect(func() -> void:
		_emit_noise(_player.global_position,
				Combat.NOISE_GUNSHOT_SUPPRESSED if _weapon.has_suppressor()
				else Combat.NOISE_GUNSHOT, &"gunshot"))
	_weapon.reload_mag_out.connect(func() -> void:
		_emit_noise(_player.global_position, Combat.NOISE_RELOAD, &"reload"))
	_weapon.melee_swung.connect(func() -> void:
		_emit_noise(_player.global_position, Combat.NOISE_MELEE, &"melee"))
	_player.footstep.connect(_on_footstep_noise)

	_player_health = HealthComponent.new()
	_player_health.name = "Health"
	_player_health.max_health = Combat.PLAYER_MAX_HEALTH
	_player.add_child(_player_health)
	_hud.bind_health(_player_health)
	_player_health.died.connect(func(_o: Node3D) -> void: _finish(false, &"killed"))

	# Backpack screen.
	_ui = InventoryUI.new()
	_ui.name = "InventoryUI"
	add_child(_ui)
	_ui.discard_to_world.connect(_on_discard_to_world)
	_ui.weapon_slot_selected.connect(_on_weapon_slot_selected)
	_ui.ammo_dropped_to_weapon.connect(_on_ammo_dropped_to_weapon)
	_ui.closed.connect(_on_inventory_closed)
	_ui.set_secure_grid(_secure if has_secure else null)

	# Draft screen for room-clear perks. Always above the bag, fully modal.
	_pickup = ModifierPickupUI.new()
	_pickup.name = "ModifierPickup"
	add_child(_pickup)
	_pickup.chosen.connect(_on_modifier_chosen)

	RunState.apply_to(_weapon)


## Places payload placements into a grid, re-fitting anything that no longer
## matches the stored cell (a rig changed since the kit was packed).
func _fill_grid(inv: InventoryComponent, list: Array) -> void:
	for entry: Variant in list:
		var e: Dictionary = entry as Dictionary
		var item_dict: Variant = e.get("item", null)
		if not item_dict is Dictionary:
			continue
		var item: LootItem = LootItem.from_dict(item_dict)
		var pos: Vector2i = Vector2i(int(e.get("x", 0)), int(e.get("y", 0)))
		var rotated: bool = bool(e.get("rotated", false))
		if inv.can_place(item, pos, rotated):
			inv.place(item, pos, rotated)
		else:
			inv.add(item)


## Reads the equipped armour/helmet into live mitigation values.
func _apply_gear(gear: Dictionary) -> void:
	_gear = gear.duplicate(true)
	_armor_pct = 0
	_armor_dur = 0
	_armor_max = 0
	_helmet_pct = 0
	_helmet_dur = 0
	_helmet_max = 0
	var armor: Dictionary = gear.get("armor", {})
	if not armor.is_empty():
		var d: Dictionary = armor.get("data", {})
		_armor_pct = int(d.get("armor", 0))
		_armor_dur = int(d.get("durability", 0))
		_armor_max = maxi(1, int(d.get("max_durability", 1)))
	var helmet: Dictionary = gear.get("helmet", {})
	if not helmet.is_empty():
		var h: Dictionary = helmet.get("data", {})
		_helmet_pct = int(h.get("armor", 0))
		_helmet_dur = int(h.get("durability", 0))
		_helmet_max = maxi(1, int(h.get("max_durability", 1)))
	if _armor_dur > 0 or _helmet_dur > 0:
		_hud.set_armor(_armor_pct, _armor_dur, _armor_max, _helmet_pct, _helmet_dur, _helmet_max)
	else:
		_hud.set_armor(0, 0, 1, 0, 0, 1)


func _wire_events() -> void:
	EventBus.player_damaged.connect(_on_player_damaged)
	EventBus.enemy_killed.connect(_on_enemy_killed)
	EventBus.extraction_changed.connect(_on_extraction_changed)


func _unhandled_input(event: InputEvent) -> void:
	if _finished or _flow.is_terminal() or not _flow.is_playable():
		return
	# Treatment locks gameplay keys; the wheel itself keeps listening via its
	# always-processing node so it can still be confirmed/cancelled.
	if _med_using:
		return
	# A perk draft owns the whole screen until a choice is made.
	if _flow.state == RaidFlow.State.DRAFT \
			or (_pickup != null and _pickup.is_open()):
		return
	# Tab toggles the backpack regardless of the pause menu's own handling.
	if event is InputEventKey and event.pressed and not event.echo:
		if Input.is_action_just_pressed("inventory"):
			if _ui.is_open():
				_ui.close()
			else:
				_open_backpack(null)
			get_viewport().set_input_as_handled()
			return
	# While the backpack UI owns input, let it consume R (rotate) and block
	# gameplay keys; the pause menu may still open on ESC via its own handler.
	if _ui.is_open():
		if _ui.handle_key(event):
			get_viewport().set_input_as_handled()
		return
	if _menu.is_open():
		return
	if event is InputEventKey and event.pressed:
		if Input.is_action_just_pressed("interact"):
			_try_interact()
		elif Input.is_action_just_pressed("reload"):
			_weapon.reload()
		elif Input.is_action_just_pressed("inspect"):
			_weapon.inspect()
		elif Input.is_action_just_pressed("toggle_fire_mode"):
			_weapon.toggle_fire_mode()
		elif Input.is_action_just_pressed("draw_knife"):
			_weapon.draw_knife()
			_hud.flash_message("已收枪 · 战术匕首（数字键切回）")
		# Number keys address the packed guns by position, matching the wheel and
		# the backpack's weapon slots (1 = first packed gun).
		for i: int in range(Weapon.WEAPON_NAMES.size()):
			# Slot 5 is owned by the med wheel: a short tap still switches, a
			# long hold opens the wheel (MedWheel emits slot_tapped for the tap).
			if i == 4:
				continue
			if Input.is_action_just_pressed("slot_%d" % (i + 1)):
				_weapon.switch_to_carried(i)
				break


func _process(delta: float) -> void:
	var busy: bool = _finished or not _flow.is_playable() or _menu.is_open() \
			or _ui.is_open() or (_pickup != null and _pickup.is_open())
	# The wheel runs with PROCESS_MODE_ALWAYS (it pauses the tree), so it needs
	# to be told when another screen owns input instead of polling world state.
	if _med_wheel != null:
		_med_wheel.input_locked = busy or _med_using
	# Raid clock (T1): ticks whenever the raid is live — EXTRACTING burns too, so
	# the final dwell still costs time — but freezes behind any modal screen
	# (backpack / draft / pause): opening a bag must never burn the timer.
	if not busy and not _finished and _flow.is_playable():
		_tick_raid_clock(delta)
	if busy:
		return
	_tick_med_use(delta)
	if _med_using:
		return
	_update_proximity()
	_update_extraction(delta)
	_update_dropped(delta)
	# Deferred perk draft (T4): only opens once no hostile is in COMBAT and the
	# operator has been calm for DRAFT_CALM_DELAY seconds. Calm only counts
	# while nobody is fighting — a long firefight must not pre-charge the 2.5s
	# so the offer never pops the instant a hostile steps out of COMBAT.
	if _draft_pending:
		if _any_enemy_engaged():
			_calm_timer = 0.0
		else:
			_calm_timer += delta
			if _calm_timer >= DRAFT_CALM_DELAY:
				_draft_pending = false
				_offer_modifiers()


## Seconds left on the deployment clock (T1). Read-only view for HUD/tests.
func time_left() -> float:
	return _time_left


## Advances the raid clock (T1). Crossing 60s / 30s gives a one-shot warning
## line + cue; hitting zero ends the raid with the existing &"timeout" reason.
func _tick_raid_clock(delta: float) -> void:
	_time_left = maxf(0.0, _time_left - delta)
	if _hud != null:
		_hud.set_raid_clock(_time_left, RAID_TIME_LIMIT)
	if _time_left <= 0.0:
		_finish(false, &"timeout")
		return
	if _time_left <= 60.0 and not _clock_60_warned:
		_clock_60_warned = true
		if _hud != null:
			_hud.flash_message("剩余 60 秒 · 前往撤离点")
		if _audio != null:
			_audio.play_click()
	if _time_left <= 30.0 and not _clock_30_warned:
		_clock_30_warned = true
		if _hud != null:
			_hud.flash_message("剩余 30 秒 · 立即撤离")
		if _audio != null:
			_audio.play_mission_fail()


func _update_proximity() -> void:
	_near_loot = null
	_near_drop = null
	var best: float = INF
	var ppos: Vector3 = _player.global_position
	# Dropped items take priority over caches (you dropped it, you want it back).
	for d: DroppedItem in _dropped:
		if not is_instance_valid(d):
			continue
		var dd: float = ppos.distance_to(d.global_position)
		if dd < d.pick_radius and dd < best:
			best = dd
			_near_drop = d
			_near_loot = null
	if _near_drop == null:
		for cache: Lootable in _loots:
			if not cache.can_search():
				continue
			var d: float = ppos.distance_to(cache.global_position)
			if d < cache.interact_radius and d < best:
				best = d
				_near_loot = cache

	if _extract.is_player_inside() and _has_loot():
		_hud.set_interact_prompt("")
	elif _near_drop != null:
		_hud.set_interact_prompt(_near_drop.get_prompt())
	elif _near_loot != null:
		_hud.set_interact_prompt(_near_loot.prompt)
	else:
		_hud.set_interact_prompt("")


## Anything worth extracting: bag contents or the safe box. A secured item
## still counts, which makes the safe box a legitimate "one slot and out" plan.
func _has_loot() -> bool:
	if _inventory != null and not _inventory.is_empty():
		return true
	if _secure != null and not _secure.is_empty():
		return true
	return false


## Dragging an ammo box onto a packed weapon slot opens it into that calibre's
## reserve pool. Only rounds that actually fit are spent; the rest stay on the
## item, so a 60-round box can feed several partial top-ups. Mismatched
## calibres are rejected before anything is removed from the grid.
func _on_ammo_dropped_to_weapon(item: LootItem, source: InventoryComponent,
		slot_index: int) -> void:
	if item == null or source == null or _ammo == null:
		return
	if item.kind != LootItem.Kind.AMMO:
		return
	var slots: Array[int] = _carried_slot_list()
	if slot_index < 0 or slot_index >= slots.size():
		return
	var target_type: int = Weapon.SLOT_AMMO_TYPE[slots[slot_index]]
	var box_type: int = int(item.data.get("type", -1))
	if box_type < 0 or box_type >= AmmoInventory.TYPE_NAMES.size() \
			or box_type != target_type:
		_hud.flash_message("口径不符 · %s 无法装入 %s" % [
				Weapon.WEAPON_CODES[slots[slot_index]], item.display_name])
		return
	var rounds: int = maxi(0, int(item.data.get("rounds", 0)))
	if rounds <= 0:
		_hud.flash_message("弹药盒已空")
		return
	var calibre: String = AmmoInventory.TYPE_NAMES[box_type]
	var added: int = _ammo.add_ammo(box_type, rounds)
	if added <= 0:
		_hud.flash_message("%s备弹已满 · 弹药盒留在背包" % calibre)
		return
	var leftover: int = rounds - added
	if leftover > 0:
		item.data["rounds"] = leftover
		_hud.flash_message("%s +%d 备弹 · 弹盒余 %d 发" % [calibre, added, leftover])
	else:
		source.remove(item)
		_hud.flash_message("%s +%d 备弹 · 弹盒已用完" % [calibre, added])


## A short tap of 5 keeps the old weapon-slot behaviour; only the long hold
## opens the medical wheel.
func _on_slot_tapped(index: int) -> void:
	_weapon.switch_to_carried(index)


func _on_med_confirmed(item: LootItem, grid: InventoryComponent) -> void:
	_start_med_use(item, grid)


## Starts a timed treatment. Only the gap is planned, so a nearly-full operator
## never wastes a surgery kit's pool. The item stays in the grid until the
## treatment actually consumes its heal.
func _start_med_use(item: LootItem, grid: InventoryComponent) -> void:
	if _med_using or item == null or grid == null:
		return
	if _player_health == null or _player_health.is_dead():
		return
	var remaining: int = ItemCatalog.med_remaining(item)
	if remaining <= 0:
		_hud.flash_message("该药物已耗尽")
		return
	var gap: int = _player_health.max_health - _player_health.current
	if gap <= 0:
		_hud.flash_message("生命值已满")
		return
	_med_item = item
	_med_grid = grid
	_med_planned = mini(remaining, gap)
	_med_total = maxf(0.2, ItemCatalog.med_use_time(item))
	_med_elapsed = 0.0
	_med_healed = 0
	_med_using = true
	_weapon.input_blocked = true
	_med_bar.begin(item.display_name, _med_total, _med_planned)
	_hud.flash_message("正在使用 %s · %.1fs" % [item.display_name, _med_total])


## Advances the treatment every frame. Healing is granted in whole points as
## the bar fills, so the HUD never shows a fractional HP.
func _tick_med_use(delta: float) -> void:
	if not _med_using:
		return
	_med_elapsed += delta
	var progress: float = clampf(_med_elapsed / _med_total, 0.0, 1.0)
	var target: int = int(round(float(_med_planned) * progress))
	if target > _med_healed:
		_player_health.heal(target - _med_healed)
		_med_healed = target
	_med_bar.set_progress(progress)
	if progress >= 1.0:
		_finish_med_use(true)


## Commits only what was actually healed. An interrupted treatment leaves the
## unused pool on the item, so a half-used medkit is still worth carrying.
func _finish_med_use(completed: bool) -> Dictionary:
	if not _med_using:
		return {}
	var item: LootItem = _med_item
	var grid: InventoryComponent = _med_grid
	var spent: int = _med_healed
	_med_using = false
	_med_item = null
	_med_grid = null
	_weapon.input_blocked = false
	_med_bar.end()
	var exhausted: bool = ItemCatalog.med_spend(item, spent)
	if exhausted and grid != null:
		grid.remove(item)
		_ui.set_secure_grid(_secure)
	if _audio != null:
		_audio.play_pickup()
	var left: int = ItemCatalog.med_remaining(item)
	if completed:
		_hud.flash_message("治疗完成 · +%d 生命%s" % [
				spent, " · 药物已耗尽" if exhausted else " · 余量已保留"])
	return {"spent": spent, "left": left, "exhausted": exhausted}


func _cancel_med_use(reason: String) -> void:
	if not _med_using:
		return
	var info: Dictionary = _finish_med_use(false)
	if reason != "":
		_hud.flash_message("%s · 药物余量 %d" % [reason, int(info.get("left", 0))])


func _try_interact() -> void:
	if _near_drop != null:
		_pick_up(_near_drop)
		return
	if _near_loot != null:
		# Opening a cache reveals its grid in the backpack UI; the player then
		# drags whatever fits into their own bag. collect() emits `collected`,
		# which opens the screen with this cache's container on the right.
		_near_loot.collect()


func _pick_up(drop: DroppedItem) -> void:
	if drop == null or not is_instance_valid(drop):
		return
	if not _inventory.can_add(drop.item):
		_hud.flash_message("背包空间不足")
		return
	_inventory.add(drop.item)
	_hud.flash_message("拾取 %s" % drop.item.display_name)
	if _audio != null:
		_audio.play_pickup()
	_dropped.erase(drop)
	drop.queue_free()
	_near_drop = null
	_hud.set_interact_prompt("")


func _on_discard_to_world(item: LootItem, _source: InventoryComponent) -> void:
	# Drop just in front of the player, on the floor.
	var drop: DroppedItem = DroppedItem.new()
	drop.name = "DroppedItem"
	var fwd: Vector3 = -_player.global_transform.basis.z
	drop.position = _player.global_position + Vector3(fwd.x, 0.0, fwd.z).normalized() * 1.2
	drop.position.y = 0.15
	add_child(drop)
	drop.setup(item)
	_dropped.append(drop)
	_hud.flash_message("已丢弃 %s" % item.display_name)


func _update_dropped(_delta: float) -> void:
	# DroppedItem animates itself; nothing else to tick. Kept for future culling.
	pass


func _open_backpack(_unused: Lootable = null) -> void:
	_cancel_med_use("打开背包，治疗中断")
	_menu.input_locked = true
	_ui.open(_inventory, null, _carried_weapons(), _secure)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _on_loot_collected(container: InventoryComponent) -> void:
	# Open the backpack with the freshly opened container's grid on the right.
	_cancel_med_use("搜刮容器，治疗中断")
	_menu.input_locked = true
	_ui.open(_inventory, container, _carried_weapons(), _secure)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if _audio != null:
		_audio.play_pickup()
	_hud.flash_message("搜刮完成 · 拖拽物品到背包")


func _on_inventory_closed() -> void:
	_menu.input_locked = false
	if _menu.is_open():
		return
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _carried_weapons() -> Array[Dictionary]:
	# Only the guns packed in the loadout come into the raid. Mannequin order is
	# carried order, with the active one flagged so the UI can highlight it.
	# `ammo_type` is what an ammo box must match to be droppable onto that slot.
	var out: Array[Dictionary] = []
	for entry: Variant in RunState.carried_weapons():
		var d: Dictionary = entry as Dictionary
		var slot: int = int(d.get("slot", 0))
		out.append({
			"code": Weapon.WEAPON_CODES[slot],
			"name": Weapon.WEAPON_NAMES[slot],
			"calibre": _calibre_tag(slot),
			"ammo_type": Weapon.SLOT_AMMO_TYPE[slot],
			"active": not _weapon.is_unarmed() and slot == _weapon.current_slot,
		})
	# The knife is a real, selectable slot: holstering is no longer reserved for
	# knife-only loadouts. It is never an ammo drop target (type -1).
	out.append({
		"code": "KNIFE",
		"name": "战术匕首",
		"calibre": "空手",
		"ammo_type": -1,
		"active": _weapon.is_unarmed(),
	})
	return out


## Indices into the mannequin's weapon list that the player may switch to.
## Empty while unarmed — there is nothing to switch to.
func _carried_slot_list() -> Array[int]:
	var slots: Array[int] = []
	for entry: Variant in RunState.carried_weapons():
		slots.append(int((entry as Dictionary).get("slot", 0)))
	return slots


func _calibre_tag(slot: int) -> String:
	if slot < 0 or slot >= 6:
		return "MELEE"
	return ["5.56", "9mm", "7.62", "12G", ".50AE", ".308"][slot]


func _on_weapon_slot_selected(index: int) -> void:
	# Clicking a passive slot swaps to that gun, then refreshes the UI. The last
	# row is the knife/holster slot, so clicking it draws the blade even while
	# guns are still packed.
	var slots: Array[int] = _carried_slot_list()
	if index < 0 or index > slots.size():
		return
	if index == slots.size():
		_weapon.draw_knife()
	else:
		var target: int = slots[index]
		if target == _weapon.current_slot and not _weapon.is_unarmed():
			return
		_weapon.switch_weapon(target)
	_ui.open(_inventory, _ui.current_container(), _carried_weapons(), _secure)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _update_extraction(delta: float) -> void:
	var has_loot: bool = _has_loot()
	var dwell_time: float = EXTRACT_DWELL / maxf(0.2, RunState.modifier_stack.stat("extraction_speed"))
	if _extract.is_player_inside() and has_loot:
		if _flow.state != RaidFlow.State.EXTRACTING:
			_flow.enter(RaidFlow.State.EXTRACTING)
		_dwell += delta
		_extract.set_active(true)
		var remain: float = maxf(0.0, dwell_time - _dwell)
		_hud.set_interact_prompt("[撤离中] %.1fs" % remain)
		_hud.set_extraction(true, remain, 1.0 - remain / dwell_time)
		if _dwell >= dwell_time:
			_finish(true, &"extracted")
	else:
		if _flow.state == RaidFlow.State.EXTRACTING:
			_flow.enter(RaidFlow.State.ACTIVE)
		if _dwell > 0.0:
			_hud.set_interact_prompt("")
		_dwell = 0.0
		_extract.set_active(false)
		_hud.set_extraction(false, 0.0, 0.0)
		if _extract.is_player_inside() and not has_loot:
			_hud.set_interact_prompt("[撤离锁定] 需先搜刮战利品")


func _on_extraction_changed(active: bool, _zone: StringName, _dwell: float) -> void:
	if not active:
		_dwell = 0.0
		if _extract != null:
			_extract.set_active(false)


func _on_inventory_changed(_used: int, _capacity: int, _value: int) -> void:
	pass


func _on_player_damaged(amount: int, headshot: bool = false) -> void:
	# Being hit restarts the calm window a pending perk draft is waiting on (T4).
	_calm_timer = 0.0
	if _player_health == null or _player_health.is_dead():
		return
	_cancel_med_use("受到攻击，治疗中断")
	# A head hit is a much bigger chunk than the operator expects, so say why.
	# Throttled by the sentinel's 1.15 s cadence, so it never spams.
	if headshot:
		_hud.flash_message("头部中弹 · 伤害翻倍")
	var scaled: int = maxi(0, int(round(float(amount)
			* RunState.modifier_stack.stat("damage_taken"))))
	# Armour and helmet soak a share of every hit and burn durability equal to
	# the damage they absorb. Heavy plate turns a 16-damage round into 9; once
	# the plate is spent the operator is naked again.
	var absorbed: int = 0
	var protection: float = clampf(float(_armor_pct + _helmet_pct) / 100.0, 0.0, 0.70)
	if protection > 0.0 and (_armor_dur > 0 or _helmet_dur > 0):
		absorbed = int(round(float(scaled) * protection))
		absorbed = mini(absorbed, scaled - 1) if scaled > 1 else 0
		var remaining: int = absorbed
		if _armor_dur > 0:
			var taken: int = mini(_armor_dur, remaining)
			_armor_dur -= taken
			remaining -= taken
		if remaining > 0 and _helmet_dur > 0:
			var taken_h: int = mini(_helmet_dur, remaining)
			_helmet_dur -= taken_h
			remaining -= taken_h
		_hud.set_armor(_armor_pct, _armor_dur, _armor_max,
				_helmet_pct, _helmet_dur, _helmet_max)
		if _armor_dur <= 0 and _helmet_dur <= 0 and not _armor_broken:
			_armor_broken = true
			_hud.flash_message("护甲已损毁 · 失去防护")
	_player_health.take_damage(maxi(1, scaled - absorbed))


## Broadcasts one noise event. Radius comes from Combat's noise table so the
## loudness of each action lives next to the damage model instead of here.
func _emit_noise(pos: Vector3, radius: float, kind: StringName) -> void:
	EventBus.noise_emitted.emit(pos, radius, kind)


## Footsteps are the one noise the weapon cannot report: sprinting is loud
## enough to pull a hostile from the next room, walking is not.
func _on_footstep_noise() -> void:
	var running: bool = _player.velocity.length() > _player.walk_speed * 1.05
	_emit_noise(_player.global_position,
			Combat.NOISE_STEP_RUN if running else Combat.NOISE_STEP_WALK, &"step")


func _on_enemy_killed(_id: StringName, pos: Vector3) -> void:
	_kills += 1
	if _audio != null:
		_audio.play_target_down()
	# Kill rewards (T2/T3/T4b): a deterministic drop on the body, a red kill
	# marker on the crosshair, and the additive on-kill perks.
	_drop_kill_loot(pos)
	_apply_kill_modifiers()
	if _hud != null:
		_hud.on_kill_confirmed(_kills, _enemies.size())
	if not _enemies.is_empty() and _kills >= _enemies.size():
		_hud.flash_message("区域清除 · 撤离点安全")
	else:
		_hud.flash_message("目标清除 · %d / %d" % [_kills, _enemies.size()])
	# Deferred: the kill signal may arrive from inside a physics callback, and
	# the perk draft must not steal the mouse while another hostile is shooting
	# (T4) — _request_draft() decides whether to open now or wait for calm.
	call_deferred("_request_draft")


## Perk draft gate (T4). Opens immediately when nobody is fighting, otherwise
## parks the offer and lets _process() re-try after DRAFT_CALM_DELAY of calm.
## A screen that owns the mouse (backpack / pause / another draft) also parks
## it, so the offer is never dropped just because the bag happened to be open.
func _request_draft() -> void:
	if _finished or not _flow.is_playable():
		return
	if _any_enemy_engaged() or _ui.is_open() or _menu.is_open() \
			or (_pickup != null and _pickup.is_open()):
		_draft_pending = true
		_calm_timer = 0.0
		return
	_offer_modifiers()


## True while any living hostile is in the COMBAT state (T4).
func _any_enemy_engaged() -> bool:
	for e: Enemy in _enemies:
		if is_instance_valid(e) and e.is_engaged():
			return true
	return false


## Additive on-kill perks (T4b): read through ModifierStack.add_stat() so the
## multipliers from stat() stay untouched. In-raid only — nothing persisted.
func _apply_kill_modifiers() -> void:
	var stack: ModifierStack = RunState.modifier_stack
	var heal: int = int(round(stack.add_stat("kill_heal")))
	if heal > 0 and _player_health != null:
		_player_health.heal(heal)
	var rounds: int = int(round(stack.add_stat("kill_ammo")))
	if rounds > 0 and _weapon != null and not _weapon.is_unarmed() and _ammo != null:
		_ammo.add_ammo(_weapon.current_ammo_type(), rounds)


## Kill drop (T2). Deterministic per (raid_seed, kill index) so the same seed
## always drops the same items; the first kill of a raid always drops ammo.
## Kept separate from _on_enemy_killed() so tests can exercise it directly
## without triggering the perk draft.
func _drop_kill_loot(pos: Vector3) -> void:
	if _dropped.size() >= KILL_DROP_CAP:
		return
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = (RunState.raid_seed + _kills * 104729) & 0x7FFFFFFF
	var item: LootItem = null
	if _kills <= 1:
		item = ItemCatalog.ammo_item(0)
	else:
		var roll: float = rng.randf()
		if roll < 0.60:
			item = ItemCatalog.ammo_item(rng.randi_range(0, 2))
		elif roll < 0.80:
			item = ItemCatalog.med_item("bandage")
		else:
			item = LootItem.roll(rng, 1)
	if item == null:
		return
	var drop: DroppedItem = DroppedItem.new()
	drop.name = "DroppedItem"
	drop.position = pos + Vector3(0.0, 0.15, 0.0)
	add_child(drop)
	drop.setup(item)
	_dropped.append(drop)
	if _audio != null:
		_audio.play_shell_land()


func _offer_modifiers() -> void:
	if _finished or not _flow.is_playable() or _pickup == null \
			or _pickup.is_open() or _ui.is_open() or _menu.is_open():
		return
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = (RunState.raid_seed + _kills * 7919) & 0x7FFFFFFF
	var choices: Array[RaidModifier] = ModifierPool.roll_choices(
			rng, 3, MetaSave.unlocked_modifiers(), RunState.modifier_stack)
	if choices.is_empty():
		return
	_flow.enter(RaidFlow.State.DRAFT)
	_menu.input_locked = true
	_pickup.open(choices)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _on_modifier_chosen(mod: RaidModifier) -> void:
	if not RunState.modifier_stack.add(mod):
		_flow.enter(RaidFlow.State.ACTIVE)
		return
	_flow.enter(RaidFlow.State.ACTIVE)
	_menu.input_locked = false
	_apply_run_modifiers()
	if _audio != null:
		_audio.play_target_down()
	_hud.flash_message("战术强化 · %s" % mod.display_name)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


## Re-applies every run-scoped perk. Idempotent, so it can run both at deploy
## and immediately after each draft pick.
func _apply_run_modifiers() -> void:
	var stack: ModifierStack = RunState.modifier_stack
	if _weapon != null:
		_weapon.set_run_modifiers(stack.weapon_multipliers())
	if _player != null:
		var speed: float = stack.stat("move_speed") \
				* (1.0 + 0.03 * float(MetaSave.upgrade_level(&"field_stride")))
		_player.set_speed_multiplier(speed)
	if _player_health != null:
		var health: float = 100.0 * stack.stat("max_health") \
				+ 10.0 * float(MetaSave.upgrade_level(&"vital_plate"))
		_player_health.set_max_health(int(round(health)))
	if _inventory != null:
		var bonus: Vector2i = stack.bag_bonus()
		_inventory.resize_preserving(_base_bag_size.x + bonus.x, _base_bag_size.y + bonus.y)


func _finish(extracted: bool, reason: StringName) -> void:
	if _finished:
		return
	_finished = true
	# A pending draft must never open over the after-action report (T4).
	_draft_pending = false
	_calm_timer = 0.0
	_cancel_med_use("")
	if _med_wheel != null and _med_wheel.is_open():
		_med_wheel.cancel()
	_flow.enter(RaidFlow.State.RESULT)
	if _ui.is_open():
		_ui.close()
	if _pickup != null and _pickup.is_open():
		_pickup.close()
	_menu.input_locked = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_hud.set_extraction(false, 0.0, 0.0)
	_hud.set_interact_prompt("")

	var value_mult: float = RunState.modifier_stack.stat("loot_value") \
			* (1.0 + 0.05 * float(MetaSave.upgrade_level(&"salvage_network")))
	var bag_value: int = int(round(float(_inventory.total_value()) * value_mult))
	var bag_items: Array = []
	for item: LootItem in _inventory.items():
		var d: Dictionary = item.to_dict()
		# The value perk only inflates salvage — its whole point is a richer
		# sale, and gear must keep its true market price.
		if item.kind == LootItem.Kind.SALVAGE:
			var boosted: int = int(round(float(item.value) * value_mult / 5.0)) * 5
			d["value"] = maxi(0, boosted)
		bag_items.append(d)
	var secure_items: Array = []
	for item: LootItem in _secure.items():
		secure_items.append(item.to_dict())

	# Hand the raid's outcome back to the meta layer: what was saved, what was
	# secured, what was lost, and how much life the plate has left.
	var gear_state: Dictionary = {}
	if _gear.has("armor"):
		gear_state["armor"] = _armor_dur
	if _gear.has("helmet"):
		gear_state["helmet"] = _helmet_dur
	var summary: Dictionary = MetaSave.resolve_raid(
			extracted, bag_items, secure_items, gear_state)
	MetaSave.record_kills(_kills)

	RunState.record_result(extracted, bag_items, bag_value, _kills, reason, secure_items)
	RunState.set_summary(summary)
	var stored: int = int(summary.get("saved", 0)) + int(summary.get("secured", 0))
	RunState.set_banked(stored)
	EventBus.raid_finished.emit(extracted, reason, stored)
	_show_result(extracted, stored, reason)


func _show_result(extracted: bool, banked: int, reason: StringName) -> void:
	# Own the cursor for the whole result screen: the player's left-click
	# recapture must stay disabled so the "返回靶场" button remains clickable.
	EventBus.push_modal()
	_result_layer = CanvasLayer.new()
	_result_layer.name = "ResultLayer"
	add_child(_result_layer)

	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.01, 0.015, 0.012, 0.86)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_result_layer.add_child(dim)

	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	# One extra stat row was added for lost gear; keep the return button visible.
	panel.position = Vector2(-280, -332)
	panel.size = Vector2(560, 664)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.045, 0.035, 0.98)
	sb.border_color = UITheme.GREEN if extracted else UITheme.BAD
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	panel.add_theme_stylebox_override("panel", sb)
	_result_layer.add_child(panel)

	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var overline: Label = UITheme.label("AFTER ACTION REPORT", 10, UITheme.MUTED, true, true)
	box.add_child(overline)
	var title: Label = UITheme.label("撤离成功" if extracted else "行动失败", 30,
			UITheme.GREEN if extracted else UITheme.BAD, true, true)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	box.add_child(title)
	# Failure cause line — extracted runs show where the haul went; failures
	# spell out why so the player understands what ended the raid.
	var cause_text: String = ""
	if extracted:
		cause_text = "撤离成功 · 背包与安全箱全部入库"
	else:
		cause_text = "失败原因 · " + _reason_label(reason)
	var cause: Label = UITheme.label(cause_text, 12,
			UITheme.GREEN if extracted else UITheme.BAD, false, true)
	box.add_child(cause)
	if not extracted:
		var loss_note: String = "背包物资、携带枪械与身上装备已丢失"
		if _secure != null and not _secure.is_empty():
			loss_note += " · 安全箱内容已带回"
		box.add_child(UITheme.label(loss_note, 11, UITheme.MUTED, false, true))
	var rule: ColorRect = ColorRect.new()
	rule.color = UITheme.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	box.add_child(rule)

	var manifest_tag: Label = UITheme.label("战利品清单 / SALVAGE", 11, UITheme.GREEN, true, true)
	box.add_child(manifest_tag)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 130)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var rows: VBoxContainer = VBoxContainer.new()
	rows.add_theme_constant_override("separation", 3)
	scroll.add_child(rows)
	var bag: Array = RunState.loot_items
	if bag.is_empty():
		var empty: Label = UITheme.label("— 无战利品 —", 13, UITheme.FAINT, false, true)
		empty.custom_minimum_size = Vector2(0, 40)
		rows.add_child(empty)
	else:
		for d: Variant in bag:
			rows.add_child(_result_row(d as Dictionary, extracted))
	var secured_items: Array = RunState.secure_items
	if not secured_items.is_empty():
		var sec_tag: Label = UITheme.label("— 安全箱带回 —", 10, UITheme.WARN, true, true)
		sec_tag.custom_minimum_size = Vector2(0, 20)
		rows.add_child(sec_tag)
		for d: Variant in secured_items:
			rows.add_child(_result_row(d as Dictionary, true))

	var summary: VBoxContainer = VBoxContainer.new()
	summary.add_theme_constant_override("separation", 4)
	box.add_child(summary)
	var sm: Dictionary = RunState.result_summary
	summary.add_child(_stat_row("击杀目标", "%d" % _kills, UITheme.TEXT))
	if extracted:
		summary.add_child(_stat_row("背包入库", "+%d" % int(sm.get("saved", 0)),
				UITheme.GREEN))
	else:
		summary.add_child(_stat_row("遗失物资", "-%d" % int(sm.get("lost", 0)),
				UITheme.BAD))
	var secured_value: int = int(sm.get("secured", 0))
	if secured_value > 0:
		summary.add_child(_stat_row("安全箱带回", "+%d" % secured_value, UITheme.WARN))
	var weapons_lost: int = int(sm.get("weapons_lost", 0))
	if weapons_lost > 0:
		summary.add_child(_stat_row("损失枪械", "×%d" % weapons_lost, UITheme.BAD))
	var gear_lost: int = int(sm.get("gear_lost", 0))
	if gear_lost > 0:
		summary.add_child(_stat_row("损失装备", "×%d  -%d" % [
				gear_lost, int(sm.get("gear_lost_value", 0))], UITheme.BAD))
	var gear_broken: int = int(sm.get("gear_broken", 0))
	if gear_broken > 0:
		summary.add_child(_stat_row("损毁装备", "×%d" % gear_broken, UITheme.BAD))

	# Build recap: the perks chosen this run are part of the story of the raid.
	var build_tag: Label = UITheme.label("本局强化 / BUILD", 11, UITheme.GREEN, true, true)
	box.add_child(build_tag)
	var build_names: Array[String] = RunState.modifier_stack.names()
	if build_names.is_empty():
		box.add_child(UITheme.label("— 未选择强化 —", 12, UITheme.FAINT, false, true))
	else:
		for name_text: String in build_names:
			box.add_child(UITheme.label("▸ " + name_text, 12, UITheme.TEXT, false, true))

	var back: Button = UITheme.button("返回靶场", true)
	back.custom_minimum_size = Vector2(240, 44)
	back.add_theme_font_size_override("font_size", 16)
	back.pressed.connect(_return_to_range)
	box.add_child(back)


## Human-readable cause shown on the after-action report for a failed raid.
func _reason_label(reason: StringName) -> String:
	match reason:
		&"killed":
			return "作战阵亡 · 生命值归零"
		&"timeout":
			return "撤离超时 · 未能在时限内抵达撤离点"
		&"aborted":
			return "行动中止"
		_:
			return "未知原因 · 行动中断"


func _result_row(d: Dictionary, extracted: bool) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var name: String = String(d.get("name", "回收物"))
	var rar: int = clampi(int(d.get("rarity", 0)), 0, LootItem.RARITY_COLORS.size() - 1)
	var val: int = maxi(0, int(d.get("value", 0)))
	var col: Color = LootItem.RARITY_COLORS[rar]
	if not extracted:
		col = col.lerp(UITheme.FAINT, 0.55)
	var tick: ColorRect = ColorRect.new()
	tick.color = col
	tick.custom_minimum_size = Vector2(4, 16)
	row.add_child(tick)
	var tag: Label = UITheme.label(LootItem.RARITY_TAGS[rar], 9, col, true, true)
	tag.custom_minimum_size = Vector2(44, 0)
	row.add_child(tag)
	var label: Label = UITheme.label(name, 13, UITheme.TEXT if extracted else UITheme.MUTED)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var value: Label = UITheme.number("%d" % val, 14, col)
	row.add_child(value)
	return row


func _stat_row(tag: String, value: String, color: Color) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	var label: Label = UITheme.label(tag, 12, UITheme.MUTED, false, true)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var number: Label = UITheme.number(value, 15, color)
	row.add_child(number)
	return row


func _return_to_range() -> void:
	# Release the cursor lock the result screen registered before leaving —
	# EventBus is an autoload and would otherwise keep the count on the range.
	EventBus.pop_modal()
	get_tree().change_scene_to_file(RunState.RANGE_SCENE)
