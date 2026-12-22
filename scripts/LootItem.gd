## A single item. Pure data (RefCounted). `size` is its footprint in the grid
## inventory (e.g. 1x1, 1x2, 2x2, 3x3); rotation is handled by the inventory/UI,
## not stored on the item. Rarity drives value band, colour and the likely
## footprint — rare gear is bulkier, which is the whole spatial puzzle of the
## backpack.
##
## `kind` splits the item taxonomy: salvage is what you sell, weapons and gear
## live outside the grid, ammo/meds/attachments are physical objects that can be
## carried. `data` holds the per-kind payload (weapon slot, attachment option,
## ammo count, heal amount, armour value, grid rows...) so a single value type
## covers the whole economy and round-trips through JSON.
class_name LootItem
extends RefCounted

enum Rarity { COMMON, RARE, EPIC, LEGENDARY }
## Item taxonomy. Order is stable — it is written into save files.
enum Kind {
	## Sellable loot. The only thing that is pure money.
	SALVAGE,
	## A whole gun. Never fits in a grid; occupies a carried-weapon slot.
	WEAPON,
	## A gunsmith part: data = {slot:int, option:int}.
	ATTACHMENT,
	## A box of rounds: data = {type:int, rounds:int}.
	AMMO,
	## Healing consumable: data = {heal:int}.
	MED,
	## Body armour: data = {armor:int, durability:int, max_durability:int}.
	ARMOR,
	## Helmet: data = {armor:int, durability:int, max_durability:int}.
	HELMET,
	## Chest rig: data = {rows:int}.
	RIG,
	## Backpack: data = {rows:int}.
	BACKPACK,
	## Secure container: data = {cols:int, rows:int}. Contents survive death.
	SECURE,
}

const RARITY_TAGS: Array[String] = ["STD", "RARE", "EPIC", "LGND"]
const RARITY_NAMES: Array[String] = ["标准", "稀有", "史诗", "传奇"]
const RARITY_COLORS: Array[Color] = [
	Color(0.800, 0.845, 0.800),   # COMMON - text grey
	Color(0.647, 1.0, 0.180),     # RARE - signal green
	Color(1.0, 0.686, 0.196),     # EPIC - amber
	Color(1.0, 0.290, 0.235),     # LEGENDARY - alarm red
]

const KIND_TAGS: Array[String] = [
	"收集品", "武器", "配件", "弹药", "药物", "护甲", "头盔", "胸挂", "背包", "安全箱",
]
const KIND_NAMES: Array[String] = [
	"SALVAGE", "WEAPON", "PART", "AMMO", "MED", "ARMOR", "HELMET", "RIG", "PACK", "SECURE",
]

## name / base value / footprint. Footprints are the grid footprint in cells.
const POOL: Array = [
	# COMMON — small, 1x1 or 1x2
	{"name": "磨损电路板", "value": 45, "size": Vector2i(1, 1)},
	{"name": "回收弹壳", "value": 28, "size": Vector2i(1, 1)},
	{"name": "旧式医疗包", "value": 60, "size": Vector2i(1, 2)},
	{"name": "磨损护甲片", "value": 52, "size": Vector2i(1, 2)},
	{"name": "民用电池组", "value": 36, "size": Vector2i(1, 1)},
	# RARE — 1x2 / 2x2
	{"name": "加密存储芯片", "value": 180, "size": Vector2i(1, 1)},
	{"name": "精密光学瞄具", "value": 220, "size": Vector2i(2, 1)},
	{"name": "军用电池组", "value": 145, "size": Vector2i(1, 2)},
	{"name": "战术数据盘", "value": 195, "size": Vector2i(2, 2)},
	# EPIC — 2x2 / 2x3
	{"name": "原型武器核心", "value": 460, "size": Vector2i(2, 2)},
	{"name": "机密情报硬盘", "value": 520, "size": Vector2i(2, 1)},
	{"name": "稀有合金护板", "value": 385, "size": Vector2i(2, 3)},
	# LEGENDARY — 3x3
	{"name": "黑箱数据源", "value": 940, "size": Vector2i(3, 3)},
	{"name": "实验型能量核心", "value": 1180, "size": Vector2i(3, 3)},
]

const BANDS: Array[Vector2i] = [
	Vector2i(0, 5), Vector2i(5, 9), Vector2i(9, 12), Vector2i(12, 14),
]

var item_id: StringName = &"salvage"
var display_name: String = "回收物"
var rarity: int = Rarity.COMMON
## `value` doubles as the shop price for buyable entries.
var value: int = 0
## Base footprint in cells, before any rotation.
var size: Vector2i = Vector2i(1, 1)
var kind: int = Kind.SALVAGE
var data: Dictionary = {}


static func create(id: StringName, name: String, rar: int, val: int,
		sz: Vector2i = Vector2i(1, 1)) -> LootItem:
	return make(Kind.SALVAGE, id, name, rar, val, sz, {})


static func make(item_kind: int, id: StringName, name: String, rar: int, val: int,
		sz: Vector2i, payload: Dictionary = {}) -> LootItem:
	var item: LootItem = LootItem.new()
	item.kind = clampi(item_kind, 0, KIND_TAGS.size() - 1)
	item.item_id = id
	item.display_name = name
	item.rarity = clampi(rar, 0, RARITY_COLORS.size() - 1)
	item.value = maxi(0, val)
	item.size = Vector2i(maxi(1, sz.x), maxi(1, sz.y))
	item.data = payload.duplicate(true)
	return item


## Backwards-compatible slot count = footprint area.
func slots() -> int:
	return size.x * size.y


static func roll(rng: RandomNumberGenerator, tier: int = 0) -> LootItem:
	var rar: int = _roll_rarity(rng, tier)
	var band: Vector2i = BANDS[rar]
	var idx: int = rng.randi_range(band.x, band.y - 1)
	var tpl: Dictionary = POOL[idx]
	var base: int = int(tpl["value"])
	var jitter: float = rng.randf_range(0.85, 1.15)
	var val: int = int(round(float(base) * jitter / 5.0)) * 5
	return create(&"salvage_%d" % idx, String(tpl["name"]), rar, val, tpl["size"])


static func _roll_rarity(rng: RandomNumberGenerator, tier: int) -> int:
	var t: int = clampi(tier, 0, 3)
	var weights: Array[float] = [
		64.0 - 14.0 * float(t),
		28.0 + 4.0 * float(t),
		7.0 + 8.0 * float(t),
		1.0 + 2.0 * float(t),
	]
	var total: float = 0.0
	for w: float in weights:
		total += w
	var pick: float = rng.randf_range(0.0, total)
	for i: int in range(weights.size()):
		pick -= weights[i]
		if pick <= 0.0:
			return i
	return 0


func rarity_tag() -> String:
	return RARITY_TAGS[rarity]


func rarity_name() -> String:
	return RARITY_NAMES[rarity]


func color() -> Color:
	return RARITY_COLORS[rarity]


func kind_tag() -> String:
	return KIND_TAGS[kind]


func kind_name() -> String:
	return KIND_NAMES[kind]


## Gear occupies an equipment slot instead of a grid cell.
func is_equipment() -> bool:
	return kind == Kind.WEAPON or kind == Kind.ARMOR or kind == Kind.HELMET \
			or kind == Kind.RIG or kind == Kind.BACKPACK or kind == Kind.SECURE


## May this item be dropped into a grid bag / container?
func fits_in_grid() -> bool:
	return not is_equipment()


## One-line stat summary for the detail pane / shop rows.
func summary() -> String:
	match kind:
		Kind.WEAPON:
			var slot: int = int(data.get("slot", 0))
			var row: Array = data.get("attachments", [])
			var parts: int = 0
			for v: Variant in row:
				if int(v) > 0:
					parts += 1
			return "枪械 · 配件 %d/4" % parts if parts > 0 else "枪械 · 原厂配置"
		Kind.ATTACHMENT:
			return "配件 · %s" % String(data.get("label", ""))
		Kind.AMMO:
			return "弹药 · %d 发" % int(data.get("rounds", 0))
		Kind.MED:
			var left: int = int(data.get("heal_remaining", data.get("heal", 0)))
			return "药物 · 余量 %d · 使用 %.1fs" % [
					left, ItemCatalog.med_use_time(self)]
		Kind.ARMOR, Kind.HELMET:
			return "%s · 减伤 %d%% · 耐久 %d/%d" % [
				"护甲" if kind == Kind.ARMOR else "头盔",
				int(data.get("armor", 0)), int(data.get("durability", 0)),
				int(data.get("max_durability", 1))]
		Kind.RIG:
			return "胸挂 · 背包 +%d 行" % int(data.get("rows", 0))
		Kind.BACKPACK:
			return "背包 · 背包 +%d 行" % int(data.get("rows", 0))
		Kind.SECURE:
			return "安全箱 · %d×%d · 死亡不丢失" % [
				int(data.get("cols", 2)), int(data.get("rows", 2))]
		_:
			return "收集品 · 可出售"


## Sub-line used by the shop to explain trade-offs.
func shelf_note() -> String:
	match kind:
		Kind.AMMO:
			return "补充对应口径的备弹"
		Kind.MED:
			return "局内长按 [5] 打开医疗轮盘"
		Kind.RIG, Kind.BACKPACK:
			return "扩展局内背包行数"
		Kind.SECURE:
			return "箱内物品阵亡后仍可带出"
		Kind.ARMOR, Kind.HELMET:
			return "抵消部分受到的伤害"
		Kind.WEAPON:
			return "占用一个携带枪械槽位"
		_:
			return ""


func to_dict() -> Dictionary:
	return {
		"id": String(item_id), "name": display_name, "rarity": rarity,
		"value": value, "size": [size.x, size.y],
		"kind": kind, "data": data.duplicate(true),
	}


static func from_dict(d: Dictionary) -> LootItem:
	var sz: Variant = d.get("size", null)
	var vec: Vector2i = Vector2i(1, 1)
	if sz is Array and (sz as Array).size() >= 2:
		vec = Vector2i(maxi(1, int(sz[0])), maxi(1, int(sz[1])))
	elif d.has("slots"):
		var s: int = maxi(1, int(d["slots"]))
		vec = Vector2i(s, 1)
	var kind_value: int = clampi(int(d.get("kind", 0)), 0, KIND_TAGS.size() - 1)
	var payload: Variant = d.get("data", {})
	return make(kind_value, StringName(d.get("id", "salvage")),
			String(d.get("name", "回收物")), int(d.get("rarity", 0)),
			int(d.get("value", 0)), vec,
			payload if payload is Dictionary else {})
