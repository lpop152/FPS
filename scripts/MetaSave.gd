## Out-of-raid persistent progression. Autoload singleton backed by a JSON file
## under user://. The split from RunState is deliberate: RunState is one raid
## (discarded on death), MetaSave is the meta layer and owns the stash.
##
## The stash is the heart of the extraction loop:
##   shop --credits--> stash --equip--> loadout --deploy--> raid
##   raid --extract--> stash --sell--> credits
## Losing a raid destroys the prepared bag, the carried guns and every piece of
## worn gear — only the secure container (and its contents) still comes home.
extends Node

signal changed

const SAVE_PATH: String = "user://meta_save.json"
const SAVE_VERSION: int = 3

## Keys are stable across saves; levels are small integers.
const UPGRADE_KEYS: Array[StringName] = [
	&"vital_plate", &"field_stride", &"pack_frame", &"salvage_network",
]
const UPGRADE_NAMES: Array[String] = [
	"复合插板", "轻量步幅", "外挂框", "回收网络",
]
const UPGRADE_DESCS: Array[String] = [
	"每级开局最大生命 +10",
	"每级移动速度 +3%",
	"每级口袋 +1 列",
	"每级战利品价值 +5%",
]
const UPGRADE_MAX: Array[int] = [5, 4, 2, 4]
const UPGRADE_BASE_COST: Array[int] = [180, 150, 320, 200]

## Grid geometry. The pocket row is always there (1×6); a rig and a backpack
## add rows on top, which is exactly why they are worth buying.
const BASE_COLUMNS: int = 6
const POCKET_ROWS: int = 1
const MAX_WEAPONS: int = 2
const GEAR_SLOTS: Array[String] = ["armor", "helmet", "rig", "backpack", "secure"]
const GEAR_SLOT_NAMES: Array[String] = ["护甲", "头盔", "胸挂", "背包", "安全箱"]
## Gear physically worn into the raid. Unlike the secure container, all of it
## is lost when the operator fails to extract — durability is irrelevant then.
const RAID_GEAR_SLOTS: Array[String] = ["armor", "helmet", "rig", "backpack"]

var credits: int = 0
var raids_extracted: int = 0
var raids_lost: int = 0
var total_kills: int = 0
var best_haul: int = 0
## Roguelite perks that have been permanently added to the draft pool.
var unlocked_ids: Array[StringName] = []
## Permanent, small out-of-raid upgrades bought with banked credits.
var permanent_upgrades: Dictionary = {}
## Every item the player owns but has not prepared for a raid: Array[Dictionary]
## produced by LootItem.to_dict(). Salvage, guns, parts, ammo, meds, gear.
var stash: Array = []
## The prepared kit. Items here have physically left the stash.
##   weapons: Array[Dictionary]  item dicts with kind WEAPON (max 2)
##   gear:    Dictionary        slot -> item dict
##   bag:     Array[Dictionary]  {item, x, y, rotated}
##   secure:  Array[Dictionary]  {item, x, y, rotated}
var loadout: Dictionary = {}
## Last map chosen on the pre-raid screen. Persisted next to the kit so the
## selection survives restarts and is carried into RunState at deploy time.
var selected_map_id: int = 0

var _loaded: bool = false
## Version of the file just read. Migration must only run for legacy saves:
## a v3 player who sold every gun still has a valid (knife-only) loadout.
var _save_version: int = 0


func _ready() -> void:
	_loaded = load_save()
	if not _loaded:
		_grant_starter_kit()
	else:
		_migrate_save()
	save()


# --------------------------------------------------------------------------- #
# Grid geometry derived from the prepared kit
# --------------------------------------------------------------------------- #
func bag_columns() -> int:
	return BASE_COLUMNS + upgrade_level(&"pack_frame")


func bag_rows() -> int:
	var rows: int = POCKET_ROWS
	var rig: Dictionary = gear_dict("rig")
	if not rig.is_empty():
		rows += int((rig.get("data", {}) as Dictionary).get("rows", 0))
	var pack: Dictionary = gear_dict("backpack")
	if not pack.is_empty():
		rows += int((pack.get("data", {}) as Dictionary).get("rows", 0))
	return maxi(1, rows)


func secure_size() -> Vector2i:
	var sec: Dictionary = gear_dict("secure")
	if sec.is_empty():
		return Vector2i.ZERO
	var d: Dictionary = sec.get("data", {})
	return Vector2i(maxi(1, int(d.get("cols", 2))), maxi(1, int(d.get("rows", 2))))


# --------------------------------------------------------------------------- #
# Loadout queries / edits
# --------------------------------------------------------------------------- #
func gear_dict(slot: String) -> Dictionary:
	var g: Dictionary = loadout.get("gear", {})
	var d: Variant = g.get(slot, null)
	return d if d is Dictionary else {}


func equipped_weapon_dicts() -> Array:
	return (loadout.get("weapons", []) as Array).duplicate()


## Slot indices of the carried guns, in loadout order.
func carried_weapon_slots() -> Array[int]:
	var out: Array[int] = []
	for d: Variant in loadout.get("weapons", []):
		var item: Dictionary = d as Dictionary
		var slot: int = int((item.get("data", {}) as Dictionary).get("slot", -1))
		if slot >= 0 and not out.has(slot):
			out.append(slot)
	return out


## Moves a stash item into its equipment slot (guns go to a weapon slot).
## Returns an error string, or "" on success.
func equip_from_stash(index: int) -> String:
	if index < 0 or index >= stash.size():
		return "物品不存在"
	var item: Dictionary = stash[index] as Dictionary
	var kind: int = int(item.get("kind", LootItem.Kind.SALVAGE))
	var name_text: String = String(item.get("name", "物品"))
	if kind == LootItem.Kind.WEAPON:
		var weapons: Array = loadout.get("weapons", [])
		if weapons.size() >= MAX_WEAPONS:
			return "携带槽已满（最多 2 把）"
		# A gun with the same model can't be carried twice (shared config).
		var slot: int = int((item.get("data", {}) as Dictionary).get("slot", -1))
		if carried_weapon_slots().has(slot):
			return "已携带同型号枪械"
		weapons.append(item)
		loadout["weapons"] = weapons
		stash.remove_at(index)
		save()
		changed.emit()
		return ""
	var slot_key: String = _slot_for_kind(kind)
	if slot_key == "":
		return "%s 无法装备" % name_text
	var previous: Dictionary = gear_dict(slot_key)
	if not previous.is_empty():
		stash.append(previous)
	var gear: Dictionary = loadout.get("gear", {})
	gear[slot_key] = item
	loadout["gear"] = gear
	stash.remove_at(index)
	save()
	changed.emit()
	return ""


## Returns an equipped item to the stash.
func unequip(slot_key: String) -> void:
	var gear: Dictionary = loadout.get("gear", {})
	if gear.has(slot_key):
		stash.append(gear[slot_key])
		gear.erase(slot_key)
		loadout["gear"] = gear
		save()
		changed.emit()


func unequip_weapon(index: int) -> void:
	var weapons: Array = loadout.get("weapons", [])
	if index < 0 or index >= weapons.size():
		return
	stash.append(weapons[index])
	weapons.remove_at(index)
	loadout["weapons"] = weapons
	save()
	changed.emit()


func _slot_for_kind(kind: int) -> String:
	match kind:
		LootItem.Kind.ARMOR:
			return "armor"
		LootItem.Kind.HELMET:
			return "helmet"
		LootItem.Kind.RIG:
			return "rig"
		LootItem.Kind.BACKPACK:
			return "backpack"
		LootItem.Kind.SECURE:
			return "secure"
		_:
			return ""


## Replaces the prepared bag / secure grid contents with the given placements.
## Called by the loadout screen whenever the player closes it.
func set_prepared_grids(bag: Array, secure: Array) -> void:
	loadout["bag"] = bag.duplicate(true)
	loadout["secure"] = secure.duplicate(true)
	save()


## Re-syncs a carried gun's attachment row after the gunsmith bench is used.
func sync_weapon_attachments(slot: int, row: Array) -> void:
	var weapons: Array = loadout.get("weapons", [])
	for i: int in range(weapons.size()):
		var item: Dictionary = weapons[i] as Dictionary
		var d: Dictionary = item.get("data", {})
		if int(d.get("slot", -1)) != slot:
			continue
		var clean: Array = []
		for v: Variant in row:
			clean.append(int(v))
		d["attachments"] = clean
		item["data"] = d
		weapons[i] = item
		loadout["weapons"] = weapons
		save()
		return


# --------------------------------------------------------------------------- #
# Stash economy
# --------------------------------------------------------------------------- #
func stash_add(item: LootItem) -> void:
	if item == null:
		return
	stash.append(item.to_dict())
	save()
	changed.emit()


func stash_add_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	stash.append(d.duplicate(true))
	save()
	changed.emit()


func stash_remove(index: int) -> void:
	if index < 0 or index >= stash.size():
		return
	stash.remove_at(index)
	save()
	changed.emit()


func stash_count(kind: int = -1) -> int:
	if kind < 0:
		return stash.size()
	var n: int = 0
	for d: Variant in stash:
		if int((d as Dictionary).get("kind", 0)) == kind:
			n += 1
	return n


func stash_total_value() -> int:
	var sum: int = 0
	for d: Variant in stash:
		sum += maxi(0, int((d as Dictionary).get("value", 0)))
	return sum


## Grants credits from a non-stash reward source (e.g. the range's hidden
## photo plate). Persists and notifies listeners just like a sale does.
func grant_credits(amount: int) -> void:
	var gain: int = maxi(0, amount)
	if gain <= 0:
		return
	credits += gain
	save()
	changed.emit()


## Sells one stash row. Returns the credits gained (0 if invalid).
func sell_at(index: int) -> int:
	if index < 0 or index >= stash.size():
		return 0
	var item: LootItem = LootItem.from_dict(stash[index])
	var price: int = ItemCatalog.sell_price(item)
	stash.remove_at(index)
	credits += price
	save()
	changed.emit()
	return price


## Bulk-sells every salvage item, keeping gear and consumables. Returns credits.
func sell_all_salvage() -> int:
	var gained: int = 0
	var keep: Array = []
	for d: Variant in stash:
		var entry: Dictionary = d as Dictionary
		if int(entry.get("kind", 0)) == LootItem.Kind.SALVAGE:
			gained += ItemCatalog.sell_price(LootItem.from_dict(entry))
		else:
			keep.append(entry)
	if gained <= 0:
		return 0
	stash = keep
	credits += gained
	save()
	changed.emit()
	return gained


## Buys one catalog entry straight into the stash.
func buy(item_id: StringName) -> bool:
	var item: LootItem = ItemCatalog.from_id(item_id)
	if item == null or item.value <= 0:
		return false
	if credits < item.value:
		return false
	credits -= item.value
	stash.append(item.to_dict())
	save()
	changed.emit()
	return true


func can_afford(item_id: StringName) -> bool:
	var item: LootItem = ItemCatalog.from_id(item_id)
	return item != null and credits >= item.value


# --------------------------------------------------------------------------- #
# Raid hand-off
# --------------------------------------------------------------------------- #
## Builds the payload the raid scene instantiates. Opening ammo boxes here (not
## in the raid) keeps the raid read-only towards the prepared kit.
## Returns:
##   weapons: Array[{slot:int, attachments:Array, item:Dictionary}]
##   gear: Dictionary slot -> item dict
##   bag / secure: Array[{item, x, y, rotated}]
##   bag_size / secure_size: [cols, rows]
##   ammo: [rifle, pistol, shells] rounds
## Map choice helpers. The id is validated against RunState's map table at the
## UI boundary; the meta layer only stores a small integer.
func selected_map() -> int:
	return selected_map_id


func set_selected_map(id: int) -> void:
	selected_map_id = clampi(id, 0, 1)
	save()
	changed.emit()


func build_raid_payload() -> Dictionary:
	var payload: Dictionary = {
		"map": selected_map_id,
		"weapons": [], "gear": {}, "bag": [], "secure": [],
		"bag_size": [bag_columns(), bag_rows()],
		"secure_size": [secure_size().x, secure_size().y],
		"ammo": [0, 0, 0],
	}
	for d: Variant in loadout.get("weapons", []):
		var item: Dictionary = d as Dictionary
		var data: Dictionary = item.get("data", {})
		payload["weapons"].append({
			"slot": int(data.get("slot", 0)),
			"attachments": (data.get("attachments", [0, 0, 0, 0]) as Array).duplicate(),
			"item": item.duplicate(true),
		})
	payload["gear"] = (loadout.get("gear", {}) as Dictionary).duplicate(true)

	var ammo: Array = payload["ammo"]
	for source: String in ["bag", "secure"]:
		var kept: Array = []
		for entry: Variant in loadout.get(source, []):
			var placement: Dictionary = entry as Dictionary
			var item: Dictionary = placement.get("item", {})
			if int(item.get("kind", 0)) == LootItem.Kind.AMMO:
				var d: Dictionary = item.get("data", {})
				var t: int = clampi(int(d.get("type", 0)), 0, 2)
				ammo[t] = int(ammo[t]) + int(d.get("rounds", 0))
				continue
			kept.append(placement)
		payload[source] = kept
	payload["ammo"] = ammo
	# Persist the opened boxes: they are now rounds in the magazine pool.
	loadout["bag"] = (payload["bag"] as Array).duplicate(true)
	loadout["secure"] = (payload["secure"] as Array).duplicate(true)
	save()
	return payload


## Resolves a finished raid against the stash and the prepared kit.
## `bag_items` / `secure_items` are arrays of LootItem dictionaries actually in
## the player's grids when the raid ended. `gear_state` carries post-fight
## durability: {"armor": int, "helmet": int} (missing key = untouched). Wear is
## only committed on extraction; a failed raid loses the worn gear outright.
## Returns a summary used by the result screen.
func resolve_raid(extracted: bool, bag_items: Array, secure_items: Array,
		gear_state: Dictionary = {}) -> Dictionary:
	var summary: Dictionary = {
		"saved": 0, "saved_items": 0, "secured": 0, "secured_items": 0,
		"lost": 0, "lost_items": 0, "weapons_lost": 0, "gear_broken": 0,
		"gear_lost": 0, "gear_lost_value": 0,
	}
	# Secure container contents always come home.
	for d: Variant in secure_items:
		var entry: Dictionary = d as Dictionary
		stash.append(entry.duplicate(true))
		summary["secured"] = int(summary["secured"]) + maxi(0, int(entry.get("value", 0)))
		summary["secured_items"] = int(summary["secured_items"]) + 1
	var gear: Dictionary = loadout.get("gear", {})
	if extracted:
		for d: Variant in bag_items:
			var entry: Dictionary = d as Dictionary
			stash.append(entry.duplicate(true))
			summary["saved"] = int(summary["saved"]) + maxi(0, int(entry.get("value", 0)))
			summary["saved_items"] = int(summary["saved_items"]) + 1
		# Equipped gear keeps its wear; at zero durability it is destroyed.
		for key: Variant in gear_state:
			var slot: String = String(key)
			if not gear.has(slot):
				continue
			var item: Dictionary = gear[slot] as Dictionary
			var data: Dictionary = item.get("data", {})
			var dur: int = maxi(0, int(gear_state[key]))
			data["durability"] = dur
			item["data"] = data
			if dur <= 0:
				gear.erase(slot)
				summary["gear_broken"] = int(summary["gear_broken"]) + 1
			else:
				gear[slot] = item
	else:
		for d: Variant in bag_items:
			var entry: Dictionary = d as Dictionary
			summary["lost"] = int(summary["lost"]) + maxi(0, int(entry.get("value", 0)))
			summary["lost_items"] = int(summary["lost_items"]) + 1
		# Carried guns go down with the operator.
		var lost_weapons: Array = loadout.get("weapons", [])
		summary["weapons_lost"] = lost_weapons.size()
		loadout["weapons"] = []
		# Worn kit goes down with the operator too. The secure container is the
		# one exception: it is protected, so both it and its contents come home.
		for slot: String in RAID_GEAR_SLOTS:
			if not gear.has(slot):
				continue
			var lost_item: Dictionary = gear[slot] as Dictionary
			summary["gear_lost"] = int(summary["gear_lost"]) + 1
			summary["gear_lost_value"] = int(summary["gear_lost_value"]) \
					+ maxi(0, int(lost_item.get("value", 0)))
			gear.erase(slot)
	loadout["gear"] = gear

	# The prepared grids are empty until the player re-packs.
	loadout["bag"] = []
	loadout["secure"] = []

	if extracted:
		raids_extracted += 1
		var haul: int = int(summary["saved"]) + int(summary["secured"])
		best_haul = maxi(best_haul, haul)
	else:
		raids_lost += 1
	save()
	changed.emit()
	return summary


## Records kills for the meta layer (called once per raid end).
func record_kills(kills: int) -> void:
	total_kills += maxi(0, kills)
	save()


# --------------------------------------------------------------------------- #
# Meta progression (unchanged contract from P2)
# --------------------------------------------------------------------------- #
func unlocked_modifiers() -> Array[StringName]:
	return unlocked_ids.duplicate()


func is_unlocked(id: StringName) -> bool:
	return unlocked_ids.has(id)


## Adds a locked perk to the permanent draft pool.
func unlock_modifier(id: StringName, cost: int) -> bool:
	if is_unlocked(id) or credits < maxi(0, cost):
		return false
	credits -= maxi(0, cost)
	unlocked_ids.append(id)
	save()
	changed.emit()
	return true


func upgrade_level(key: StringName) -> int:
	return maxi(0, int(permanent_upgrades.get(key, 0)))


func upgrade_index(key: StringName) -> int:
	for i: int in range(UPGRADE_KEYS.size()):
		if UPGRADE_KEYS[i] == key:
			return i
	return -1


func upgrade_cost(key: StringName) -> int:
	var i: int = upgrade_index(key)
	if i < 0 or upgrade_level(key) >= UPGRADE_MAX[i]:
		return -1
	return UPGRADE_BASE_COST[i] * (upgrade_level(key) + 1)


func buy_upgrade(key: StringName) -> bool:
	var cost: int = upgrade_cost(key)
	if cost < 0 or credits < cost:
		return false
	credits -= cost
	permanent_upgrades[key] = upgrade_level(key) + 1
	save()
	changed.emit()
	return true


## Legacy helper kept for call sites that just want to report a raid result.
## Credits now come from SELLING loot in the stash, not from extracting, so this
## only records the attempt and returns the haul value for display.
func bank_raid(extracted: bool, haul_value: int, kills: int) -> int:
	total_kills += maxi(0, kills)
	if extracted:
		raids_extracted += 1
		best_haul = maxi(best_haul, maxi(0, haul_value))
	else:
		raids_lost += 1
	save()
	changed.emit()
	return maxi(0, haul_value) if extracted else 0


# --------------------------------------------------------------------------- #
# Save / load
# --------------------------------------------------------------------------- #
func load_save() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var file: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		push_warning("MetaSave: cannot open save for reading")
		return false
	var raw: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(raw)
	if not parsed is Dictionary:
		push_warning("MetaSave: save file is not a JSON object; ignoring")
		return false
	var d: Dictionary = parsed
	_save_version = int(d.get("version", 1))
	credits = maxi(0, int(d.get("credits", 0)))
	raids_extracted = maxi(0, int(d.get("raids_extracted", 0)))
	raids_lost = maxi(0, int(d.get("raids_lost", 0)))
	total_kills = maxi(0, int(d.get("total_kills", 0)))
	best_haul = maxi(0, int(d.get("best_haul", 0)))
	selected_map_id = clampi(int(d.get("selected_map", 0)), 0, 1)
	unlocked_ids.clear()
	for v: Variant in d.get("unlocked_modifiers", []):
		var id: StringName = StringName(String(v))
		if id != &"" and not unlocked_ids.has(id):
			unlocked_ids.append(id)
	permanent_upgrades.clear()
	var ups: Variant = d.get("permanent_upgrades", {})
	if ups is Dictionary:
		for key: StringName in UPGRADE_KEYS:
			var idx: int = upgrade_index(key)
			var level: int = clampi(int((ups as Dictionary).get(String(key), 0)), 0,
					UPGRADE_MAX[idx])
			if level > 0:
				permanent_upgrades[key] = level
	stash = []
	for v: Variant in d.get("stash", []):
		if v is Dictionary and not (v as Dictionary).is_empty():
			stash.append((v as Dictionary).duplicate(true))
	loadout = _default_loadout()
	var lo: Variant = d.get("loadout", {})
	if lo is Dictionary:
		var l: Dictionary = lo
		var weapons: Variant = l.get("weapons", [])
		if weapons is Array:
			for w: Variant in weapons:
				if w is Dictionary and not (w as Dictionary).is_empty():
					loadout["weapons"].append((w as Dictionary).duplicate(true))
		var gear: Variant = l.get("gear", {})
		if gear is Dictionary:
			for slot: String in GEAR_SLOTS:
				var g: Variant = (gear as Dictionary).get(slot, null)
				if g is Dictionary and not (g as Dictionary).is_empty():
					loadout["gear"][slot] = (g as Dictionary).duplicate(true)
		for key: String in ["bag", "secure"]:
			var arr: Variant = l.get(key, [])
			if arr is Array:
				for e: Variant in arr:
					if e is Dictionary and (e as Dictionary).has("item"):
						loadout[key].append((e as Dictionary).duplicate(true))
	return true


func save() -> void:
	var up_dict: Dictionary = {}
	for key: Variant in permanent_upgrades:
		up_dict[String(key)] = int(permanent_upgrades[key])
	var ids: Array[String] = []
	for id: StringName in unlocked_ids:
		ids.append(String(id))
	var d: Dictionary = {
		"version": SAVE_VERSION,
		"credits": credits,
		"raids_extracted": raids_extracted,
		"raids_lost": raids_lost,
		"total_kills": total_kills,
		"best_haul": best_haul,
		"selected_map": selected_map_id,
		"unlocked_modifiers": ids,
		"permanent_upgrades": up_dict,
		"stash": stash,
		"loadout": loadout,
	}
	var file: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("MetaSave: cannot open save for writing")
		return
	file.store_string(JSON.stringify(d))
	file.close()


# --------------------------------------------------------------------------- #
# Bootstrap
# --------------------------------------------------------------------------- #
func _default_loadout() -> Dictionary:
	return {"weapons": [], "gear": {}, "bag": [], "secure": []}


## Version 1/2 saves had credits and upgrades but no stash at all. Treat them
## as "player owns nothing yet" and hand out the starter kit exactly once.
## A v3 save may legitimately be empty-handed (everything sold), so it is left
## alone — the player deploys with the knife until they buy a gun again.
func _migrate_save() -> void:
	if _save_version >= 3:
		return
	if stash.is_empty() and (loadout.get("weapons", []) as Array).is_empty():
		_grant_starter_kit()


func _grant_starter_kit() -> void:
	loadout = _default_loadout()
	stash = []
	for item: LootItem in ItemCatalog.starter_kit():
		stash.append(item.to_dict())
	credits = maxi(credits, 700)


## Every gun the operator carries is gone the same frame. No auto-equip is
## performed here: an empty kit is a legal knife-only loadout.
func snapshot() -> Dictionary:
	return {
		"credits": credits,
		"raids_extracted": raids_extracted,
		"raids_lost": raids_lost,
		"total_kills": total_kills,
		"best_haul": best_haul,
		"unlocked_modifiers": unlocked_modifiers(),
		"permanent_upgrades": permanent_upgrades.duplicate(),
		"stash_items": stash.size(),
		"stash_value": stash_total_value(),
	}


## Test/debug helper — wipes the meta layer. Never called by gameplay.
func reset_progress() -> void:
	credits = 0
	raids_extracted = 0
	raids_lost = 0
	total_kills = 0
	best_haul = 0
	unlocked_ids.clear()
	permanent_upgrades.clear()
	stash = []
	loadout = _default_loadout()
	_grant_starter_kit()
	save()
	changed.emit()
