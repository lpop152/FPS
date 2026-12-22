## A single roguelite perk. Pure Resource data — never mutates the weapon's
## base config. The run stack multiplies all selected modifiers into one set
## of stat multipliers, so the range loadout and MetaSave stay untouched.
class_name RaidModifier
extends Resource

enum Kind { WEAPON, SURVIVAL, TACTICAL, ECONOMY }

const RARITY_NAMES: Array[String] = ["标准", "稀有", "史诗", "传奇"]
const RARITY_COLORS: Array[Color] = [
	Color(0.800, 0.845, 0.800),
	Color(0.647, 1.0, 0.180),
	Color(1.0, 0.686, 0.196),
	Color(1.0, 0.290, 0.235),
]

@export var id: StringName = &""
@export var display_name: String = ""
@export var description: String = ""
@export var kind: Kind = Kind.WEAPON
@export var rarity: int = 0
@export var max_stacks: int = 1
## Locked perks only appear after being bought in the range's upgrade terminal.
@export var locked: bool = false
## Weapon stat multipliers. Keys match Weapon's runtime mult dictionary:
## spread_hip / spread_aim / spread_move / recoil / recover / bullet_speed /
## aim_fov / flash / mag_size / damage.
@export var weapon_mods: Dictionary = {}
## Non-weapon multipliers: max_health / move_speed / damage_taken /
## loot_value / extraction_speed / enemy_sight.
@export var stat_mods: Dictionary = {}
## Additive grid capacity bonus, applied to the raid backpack.
@export var bag_cols: int = 0
@export var bag_rows: int = 0
## Additive rule-type effects (T4b): e.g. kill_heal / kill_ammo. Summed by
## ModifierStack.add_stat() — never multiplied, and never written to save data
## (to_dict() only stores id / name / rarity).
@export var add_mods: Dictionary = {}


static func make(mod_id: StringName, name_text: String, desc: String,
		mod_kind: Kind, rar: int, weapon: Dictionary = {},
		stats: Dictionary = {}, extra: Dictionary = {}) -> RaidModifier:
	var m: RaidModifier = RaidModifier.new()
	m.id = mod_id
	m.display_name = name_text
	m.description = desc
	m.kind = mod_kind
	m.rarity = clampi(rar, 0, RARITY_COLORS.size() - 1)
	m.weapon_mods = weapon.duplicate()
	m.stat_mods = stats.duplicate()
	m.max_stacks = maxi(1, int(extra.get("stacks", 1)))
	m.locked = bool(extra.get("locked", false))
	m.bag_cols = maxi(0, int(extra.get("bag_cols", 0)))
	m.bag_rows = maxi(0, int(extra.get("bag_rows", 0)))
	var add: Dictionary = extra.get("add", {}) as Dictionary
	m.add_mods = add.duplicate()
	return m


func color() -> Color:
	return RARITY_COLORS[rarity]


func rarity_name() -> String:
	return RARITY_NAMES[rarity]


func kind_tag() -> String:
	match kind:
		Kind.WEAPON:
			return "火力 / FIREPOWER"
		Kind.SURVIVAL:
			return "生存 / SURVIVAL"
		Kind.TACTICAL:
			return "战术 / TACTICAL"
		_:
			return "物资 / ECONOMY"


func to_dict() -> Dictionary:
	return {"id": String(id), "name": display_name, "rarity": rarity}


static func from_dict(d: Dictionary) -> RaidModifier:
	var found: RaidModifier = ModifierPool.by_id(StringName(d.get("id", "")))
	return found
