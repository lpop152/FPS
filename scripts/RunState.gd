## Cross-scene run state. Autoload singleton, lifetime = one deployment.
## Holds only data: the kit prepared in the range (guns, gear, grids) plus the
## full result of the raid that just ended. No gameplay logic lives here —
## MetaSave owns persistence and the stash, RaidLevel owns raid rules.
extends Node

const RANGE_SCENE: String = "res://scenes/Main.tscn"
const RAID_SCENE: String = "res://scenes/RaidLevel.tscn"

## Selectable raid maps. The id travels in the deploy payload so the raid scene
## never has to read the meta layer directly.
const MAP_PROCEDURAL: int = 0
const MAP_METRO: int = 1
const MAP_NAMES: Array[String] = ["随机仓库区", "像素地铁站"]
## Persisted choice, refreshed by prepare_raid() on every deployment.
var selected_map: int = MAP_PROCEDURAL

## Payload produced by MetaSave.build_raid_payload() at deploy time.
##   weapons: Array[{slot:int, attachments:Array, item:Dictionary}]
##   gear: Dictionary slot -> item dict
##   bag / secure: Array[{item, x, y, rotated}]
##   bag_size / secure_size: [cols, rows]
##   ammo: [rifle, pistol, shells]
var raid_payload: Dictionary = {}
var _has_loadout: bool = false

## --- Result of the raid that just finished ------------------------------- #
## True after begin_raid() and until clear(). Prevents the raid scene from
## resetting a deploy-time modifier stack that was prepared before loading.
var raid_initialized: bool = false
var raid_seed: int = 0
var loot_value: int = 0            # total value of the bag at extraction time
var loot_items: Array = []         # Array[Dictionary] from LootItem.to_dict()
var secure_items: Array = []       # survived regardless of outcome
var kills: int = 0
var extracted: bool = false
var fail_reason: StringName = &""  # why the raid ended: "killed" | "timeout" | ...
var banked: int = 0                # legacy display value (items are banked, not credits)
## Resolution summary written by MetaSave.resolve_raid().
var result_summary: Dictionary = {}
## Roguelite perks picked during THIS raid. Intentionally reset by begin_raid
## and never written to MetaSave — the meta layer only stores unlocks.
var modifier_stack: ModifierStack = ModifierStack.new()

var _result_ready: bool = false


func has_loadout() -> bool:
	return _has_loadout


func has_result() -> bool:
	return _result_ready


## Called by the range just before changing scenes.
func prepare_raid(payload: Dictionary) -> void:
	raid_payload = payload.duplicate(true)
	selected_map = clampi(int(payload.get("map", MAP_PROCEDURAL)), 0, MAP_NAMES.size() - 1)
	_has_loadout = true


func map_name() -> String:
	return MAP_NAMES[clampi(selected_map, 0, MAP_NAMES.size() - 1)]


## Convenience accessors used by the raid scene.
func carried_weapons() -> Array:
	return raid_payload.get("weapons", [])


func carried_gear() -> Dictionary:
	return raid_payload.get("gear", {})


func carried_bag() -> Array:
	return raid_payload.get("bag", [])


func carried_secure() -> Array:
	return raid_payload.get("secure", [])


func bag_size() -> Vector2i:
	var s: Array = raid_payload.get("bag_size", [6, 1])
	return Vector2i(int(s[0]), int(s[1]))


func secure_size() -> Vector2i:
	var s: Array = raid_payload.get("secure_size", [0, 0])
	return Vector2i(int(s[0]), int(s[1]))


func carried_ammo() -> Array:
	return raid_payload.get("ammo", [0, 0, 0])


## Applies the carried guns' attachments and restricts switching to them.
## An empty kit is passed through on purpose: the raid then starts unarmed
## (knife only) instead of holding a gun that was never packed.
func apply_to(weapon: Node) -> void:
	if weapon == null:
		return
	var weapons: Array = carried_weapons()
	var slots: Array[int] = []
	for entry: Variant in weapons:
		var d: Dictionary = entry as Dictionary
		var slot: int = int(d.get("slot", 0))
		var row: Array = d.get("attachments", [])
		for at_slot: int in range(row.size()):
			weapon.call("set_attachment", slot, at_slot, int(row[at_slot]))
		if not slots.has(slot):
			slots.append(slot)
	weapon.call("set_carried_slots", slots)


func begin_raid(seed_value: int) -> void:
	_reset_result()
	# Set AFTER _reset_result(), which clears result fields including the seed.
	raid_seed = seed_value
	raid_initialized = true


## Records the bag contents when a raid ends. `items` is Array[Dictionary].
func record_result(extracted_ok: bool, items: Array, value: int, kill_count: int,
		reason: StringName = &"", secured: Array = []) -> void:
	extracted = extracted_ok
	loot_items = items.duplicate(true)
	secure_items = secured.duplicate(true)
	loot_value = maxi(0, value)
	kills = maxi(0, kill_count)
	fail_reason = reason if not extracted_ok else &""
	_result_ready = true


func set_banked(amount: int) -> void:
	banked = maxi(0, amount)


func set_summary(summary: Dictionary) -> void:
	result_summary = summary.duplicate(true)


func result_snapshot() -> Dictionary:
	return {
		"extracted": extracted,
		"items": loot_items.duplicate(true),
		"secure_items": secure_items.duplicate(true),
		"loot_value": loot_value,
		"kills": kills,
		"banked": banked,
		"seed": raid_seed,
		"fail_reason": fail_reason,
		"modifiers": modifier_stack.summaries(),
		"summary": result_summary.duplicate(true),
	}


## Clears only the finished-run data. The prepared kit survives so the range
## can hand it back to the weapon and the loadout screen.
func clear() -> void:
	raid_initialized = false
	raid_payload = {}
	_has_loadout = false
	_reset_result()


func clear_result() -> void:
	_reset_result()


func _reset_result() -> void:
	modifier_stack = ModifierStack.new()
	raid_seed = 0
	loot_value = 0
	loot_items = []
	secure_items = []
	kills = 0
	extracted = false
	fail_reason = &""
	banked = 0
	result_summary = {}
	_result_ready = false
