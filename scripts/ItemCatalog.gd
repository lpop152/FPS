## Single source of truth for every item id, price, footprint and stat line in
## the game economy. The stash, shop, loadout screen and raid all build items
## through here so a gun bought in the shop and a gun carried out of a raid are
## literally the same value object.
##
## Pricing intent (credits):
##   one successful raid nets roughly 700–2600 credits of salvage,
##   so a rifle is ~2–3 raids, a full kit ~6 raids, and dying with a rifle
##   genuinely hurts. Consumables are cheap enough to always restock.
class_name ItemCatalog
extends RefCounted

# --- Weapons ------------------------------------------------------------- #
## Indices match Weapon.WEAPON_NAMES / Weapon.WEAPON_CODES.
const WEAPON_PRICES: Array[int] = [3200, 900, 3600, 2800, 2400, 5200]
const WEAPON_SIZES: Array[Vector2i] = [
	Vector2i(4, 2), Vector2i(2, 2), Vector2i(4, 2),
	Vector2i(4, 2), Vector2i(2, 2), Vector2i(4, 3),
]
const WEAPON_RARITY: Array[int] = [
	LootItem.Rarity.RARE, LootItem.Rarity.COMMON, LootItem.Rarity.RARE,
	LootItem.Rarity.RARE, LootItem.Rarity.EPIC, LootItem.Rarity.EPIC,
]

# --- Attachments --------------------------------------------------------- #
## Mirror of Weapon.ATT_MODS layout: [slot][option]. Index 0 is the stock part
## and is never sold — every gun ships with it.
const ATT_PRICES: Array[Array] = [
	[0, 900, 750],            # 枪管: 加长 / 短突击
	[0, 650, 480, 1500],      # 枪口: 补偿 / 消焰 / 消音
	[0, 700, 1700, 2500],     # 准镜: 红点 / 3倍 / 4倍
	[0, 600, 520],            # 枪托: 战术 / 轻型
]
const ATT_SIZES: Array[Vector2i] = [
	Vector2i(2, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(2, 1),
]

# --- Ammunition ---------------------------------------------------------- #
## One shop box. `rounds` is what lands in the shared calibre pool.
const AMMO_BOXES: Array[Dictionary] = [
	{"type": 0, "rounds": 60, "price": 240, "size": Vector2i(1, 2), "name": "步枪弹箱"},
	{"type": 1, "rounds": 40, "price": 170, "size": Vector2i(1, 1), "name": "手枪弹盒"},
	{"type": 2, "rounds": 12, "price": 200, "size": Vector2i(1, 2), "name": "霰弹盒"},
]

# --- Medical ------------------------------------------------------------- #
## `use_time` is the treatment duration in seconds: better kit heals more but
## leaves the operator exposed for longer. `heal` is both the total pool and
## the amount a fresh item can restore; partial treatments burn only what they
## actually healed, so an interrupted kit keeps its remainder.
const MEDS: Array[Dictionary] = [
	{"key": "bandage", "name": "急救绷带", "heal": 25, "use_time": 1.6, "price": 140,
		"size": Vector2i(1, 1), "rarity": LootItem.Rarity.COMMON},
	{"key": "medkit", "name": "战地医疗包", "heal": 60, "use_time": 3.2, "price": 380,
		"size": Vector2i(1, 2), "rarity": LootItem.Rarity.RARE},
	{"key": "surgery", "name": "野战手术包", "heal": 100, "use_time": 5.5, "price": 850,
		"size": Vector2i(2, 2), "rarity": LootItem.Rarity.EPIC},
]

## Fallback for items saved before `use_time` existed.
const MED_USE_TIME: Dictionary = {"bandage": 1.6, "medkit": 3.2, "surgery": 5.5}


static func med_use_time(item: LootItem) -> float:
	if item == null:
		return 1.6
	var explicit: float = float(item.data.get("use_time", 0.0))
	if explicit > 0.0:
		return explicit
	return float(MED_USE_TIME.get(String(item.data.get("key", "bandage")), 1.6))


## Remaining heal in a med. Old saves have no `heal_remaining`, so they read
## as fresh. Never negative, never above the catalog heal.
static func med_remaining(item: LootItem) -> int:
	if item == null:
		return 0
	var fresh: int = maxi(0, int(item.data.get("heal", 0)))
	if not item.data.has("heal_remaining"):
		return fresh
	return clampi(int(item.data.get("heal_remaining", fresh)), 0, fresh)


## Write the post-treatment remainder back onto the item. Returns true when the
## item is spent and should leave the grid.
static func med_spend(item: LootItem, amount: int) -> bool:
	if item == null:
		return true
	var left: int = maxi(0, med_remaining(item) - maxi(0, amount))
	item.data["heal_remaining"] = left
	item.data["heal"] = maxi(0, int(item.data.get("heal", left)))
	return left <= 0

# --- Gear (equipment slots, never inside the grid) ----------------------- #
## armor / helmet: `armor` is % damage reduction, `durability` is the pool of
## damage it can absorb before it stops helping.
## rig / backpack: `rows` added to the raid grid (6 columns wide).
## secure: `cols` × `rows` protected grid that survives death.
const GEAR: Array[Dictionary] = [
	{"key": "armor_light", "kind": LootItem.Kind.ARMOR, "name": "轻型防弹衣",
		"price": 1400, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.COMMON,
		"armor": 40, "durability": 60},
	{"key": "armor_heavy", "kind": LootItem.Kind.ARMOR, "name": "重型防弹衣",
		"price": 3300, "size": Vector2i(2, 3), "rarity": LootItem.Rarity.RARE,
		"armor": 55, "durability": 120},
	{"key": "helmet_tac", "kind": LootItem.Kind.HELMET, "name": "战术头盔",
		"price": 900, "size": Vector2i(1, 2), "rarity": LootItem.Rarity.COMMON,
		"armor": 25, "durability": 45},
	{"key": "helmet_heavy", "kind": LootItem.Kind.HELMET, "name": "重型头盔",
		"price": 2200, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.RARE,
		"armor": 40, "durability": 90},
	{"key": "rig_light", "kind": LootItem.Kind.RIG, "name": "轻型胸挂",
		"price": 1300, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.COMMON,
		"rows": 2},
	{"key": "rig_tac", "kind": LootItem.Kind.RIG, "name": "战术胸挂",
		"price": 2800, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.RARE,
		"rows": 3},
	{"key": "pack_small", "kind": LootItem.Kind.BACKPACK, "name": "突击背包",
		"price": 2100, "size": Vector2i(3, 3), "rarity": LootItem.Rarity.COMMON,
		"rows": 3},
	{"key": "pack_large", "kind": LootItem.Kind.BACKPACK, "name": "远征背包",
		"price": 5200, "size": Vector2i(3, 4), "rarity": LootItem.Rarity.RARE,
		"rows": 5},
	{"key": "secure_a", "kind": LootItem.Kind.SECURE, "name": "安全箱 α",
		"price": 2600, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.RARE,
		"cols": 2, "rows": 2},
	{"key": "secure_b", "kind": LootItem.Kind.SECURE, "name": "安全箱 β",
		"price": 6200, "size": Vector2i(2, 2), "rarity": LootItem.Rarity.EPIC,
		"cols": 2, "rows": 3},
	{"key": "secure_c", "kind": LootItem.Kind.SECURE, "name": "安全箱 γ",
		"price": 11500, "size": Vector2i(3, 3), "rarity": LootItem.Rarity.LEGENDARY,
		"cols": 3, "rows": 3},
]

## Groups in the order the shop and stash tabs show them.
const GROUPS: Array[String] = ["枪械", "配件", "弹药", "药物", "护甲", "容器"]

## Cost of a permanent extra pocket row (bought on the upgrade terminal).
const PRICE_SELL_GEAR_RATIO: float = 0.55


# --- Factories ----------------------------------------------------------- #
static func weapon_item(slot: int, attachments: Array = []) -> LootItem:
	var s: int = clampi(slot, 0, WEAPON_PRICES.size() - 1)
	var row: Array = []
	for v: Variant in attachments:
		row.append(int(v))
	while row.size() < 4:
		row.append(0)
	var item: LootItem = LootItem.make(LootItem.Kind.WEAPON,
			StringName("w_%d" % s), Weapon.WEAPON_NAMES[s],
			WEAPON_RARITY[s], WEAPON_PRICES[s], WEAPON_SIZES[s],
			{"slot": s, "attachments": row})
	return item


static func attachment_item(at_slot: int, option: int) -> LootItem:
	var s: int = clampi(at_slot, 0, ATT_PRICES.size() - 1)
	var o: int = clampi(option, 1, ATT_PRICES[s].size() - 1)
	var label: String = String(Weapon.ATT_OPTIONS[s][o])
	var item: LootItem = LootItem.make(LootItem.Kind.ATTACHMENT,
			StringName("att_%d_%d" % [s, o]),
			"%s · %s" % [Weapon.ATT_SLOT_NAMES[s], label],
			LootItem.Rarity.RARE if int(ATT_PRICES[s][o]) < 1200 else LootItem.Rarity.EPIC,
			int(ATT_PRICES[s][o]), ATT_SIZES[s],
			{"slot": s, "option": o, "label": label})
	return item


static func ammo_item(ammo_type: int, rounds: int = -1) -> LootItem:
	var t: int = clampi(ammo_type, 0, AMMO_BOXES.size() - 1)
	var box: Dictionary = AMMO_BOXES[t]
	var amount: int = int(box["rounds"]) if rounds < 0 else maxi(1, rounds)
	var price: int = int(box["price"]) if rounds < 0 \
			else maxi(1, int(round(float(box["price"]) * float(amount) / float(box["rounds"]))))
	return LootItem.make(LootItem.Kind.AMMO, StringName("ammo_%d" % t),
			String(box["name"]), LootItem.Rarity.COMMON, price,
			box["size"] as Vector2i, {"type": t, "rounds": amount})


static func med_item(key: String) -> LootItem:
	for m: Dictionary in MEDS:
		if String(m["key"]) == key:
			var heal: int = int(m["heal"])
			return LootItem.make(LootItem.Kind.MED, StringName("med_%s" % key),
					String(m["name"]), int(m["rarity"]), int(m["price"]),
					m["size"] as Vector2i, {"heal": heal, "heal_remaining": heal,
					"use_time": float(m["use_time"]), "key": key})
	return med_item("bandage")


static func gear_item(key: String) -> LootItem:
	for g: Dictionary in GEAR:
		if String(g["key"]) != key:
			continue
		var payload: Dictionary = {"key": key}
		match int(g["kind"]):
			LootItem.Kind.ARMOR, LootItem.Kind.HELMET:
				payload["armor"] = int(g["armor"])
				payload["durability"] = int(g["durability"])
				payload["max_durability"] = int(g["durability"])
			LootItem.Kind.RIG, LootItem.Kind.BACKPACK:
				payload["rows"] = int(g["rows"])
			LootItem.Kind.SECURE:
				payload["cols"] = int(g["cols"])
				payload["rows"] = int(g["rows"])
		return LootItem.make(int(g["kind"]), StringName("gear_%s" % key),
				String(g["name"]), int(g["rarity"]), int(g["price"]),
				g["size"] as Vector2i, payload)
	return gear_item("armor_light")


## Rebuild any catalog item from its stable item_id. Used by shop rows that
## only store an id, and by probes. Accepts both the full id ("gear_rig_light",
## "med_medkit") and the bare catalog key ("rig_light", "medkit").
static func from_id(id: StringName) -> LootItem:
	var s: String = String(id)
	if s.begins_with("w_"):
		return weapon_item(int(s.substr(2)))
	if s.begins_with("att_"):
		var parts: PackedStringArray = s.substr(4).split("_")
		if parts.size() >= 2:
			return attachment_item(int(parts[0]), int(parts[1]))
	if s.begins_with("ammo_"):
		return ammo_item(int(s.substr(5)))
	if s.begins_with("med_"):
		return med_item(s.substr(4))
	if s.begins_with("gear_"):
		return gear_item(s.substr(5))
	for g: Dictionary in GEAR:
		if String(g["key"]) == s:
			return gear_item(s)
	for m: Dictionary in MEDS:
		if String(m["key"]) == s:
			return med_item(s)
	return LootItem.create(id, "未知物品", LootItem.Rarity.COMMON, 0)


# --- Shop catalogue ------------------------------------------------------ #
## Flat list of everything purchasable, in display order.
## Each entry: {item: LootItem, price: int, group: String}
static func shop_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s: int in range(WEAPON_PRICES.size()):
		out.append({"item": weapon_item(s), "price": WEAPON_PRICES[s], "group": "枪械"})
	for at_slot: int in range(ATT_PRICES.size()):
		for opt: int in range(1, ATT_PRICES[at_slot].size()):
			var item: LootItem = attachment_item(at_slot, opt)
			out.append({"item": item, "price": item.value, "group": "配件"})
	for t: int in range(AMMO_BOXES.size()):
		var item: LootItem = ammo_item(t)
		out.append({"item": item, "price": item.value, "group": "弹药"})
	for m: Dictionary in MEDS:
		var item: LootItem = med_item(String(m["key"]))
		out.append({"item": item, "price": item.value, "group": "药物"})
	for g: Dictionary in GEAR:
		var item: LootItem = gear_item(String(g["key"]))
		var group: String = "护甲" if item.kind == LootItem.Kind.ARMOR \
				or item.kind == LootItem.Kind.HELMET else "容器"
		out.append({"item": item, "price": item.value, "group": group})
	return out


## What a brand-new save owns: a rifle, a sidearm, one box of each calibre and
## a bandage. No rig and no secure box — the 6-cell pocket is the first problem
## the player solves in the shop.
static func starter_kit() -> Array[LootItem]:
	return [
		weapon_item(0),
		weapon_item(1),
		ammo_item(0),
		ammo_item(1),
		med_item("bandage"),
	]


static func sell_price(item: LootItem) -> int:
	if item == null:
		return 0
	if item.kind == LootItem.Kind.SALVAGE:
		return maxi(0, item.value)
	return maxi(0, int(round(float(item.value) * PRICE_SELL_GEAR_RATIO)))
