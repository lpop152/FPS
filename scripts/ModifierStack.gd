## The picked perks of ONE raid. Lives only in RunState: every modifier is
## discarded on extraction/death, while the range's loadout and MetaSave stay
## pristine. All aggregation happens here so gameplay code never edits a weapon
## base stat directly.
class_name ModifierStack
extends RefCounted

const WEAPON_KEYS: Array[String] = [
	"spread_hip", "spread_aim", "spread_move", "recoil", "recover",
	"bullet_speed", "aim_fov", "flash", "mag_size", "damage",
]

var picks: Array[RaidModifier] = []


func add(mod: RaidModifier) -> bool:
	if mod == null:
		return false
	if count(mod.id) >= mod.max_stacks:
		return false
	picks.append(mod)
	return true


func count(wanted: StringName) -> int:
	var n: int = 0
	for m: RaidModifier in picks:
		if m.id == wanted:
			n += 1
	return n


func clear() -> void:
	picks.clear()


func is_empty() -> bool:
	return picks.is_empty()


## Multipliers consumed by Weapon.set_run_modifiers(). Missing keys stay 1.0,
## so a perk can touch one stat without disturbing the others.
func weapon_multipliers() -> Dictionary:
	var out: Dictionary = {}
	for key: String in WEAPON_KEYS:
		out[key] = 1.0
	for m: RaidModifier in picks:
		for key: String in m.weapon_mods:
			if out.has(key):
				out[key] = float(out[key]) * float(m.weapon_mods[key])
	return out


## Product of a non-weapon multiplier. Defaults to 1.0 for untouched stats.
func stat(key: String) -> float:
	var value: float = 1.0
	for m: RaidModifier in picks:
		if m.stat_mods.has(key):
			value *= maxf(0.01, float(m.stat_mods[key]))
	return value


## Sum of an additive rule-type effect (T4b), e.g. kill_heal / kill_ammo.
## Missing keys stay 0.0 — this is deliberately NOT stat(): stat() multiplies
## and defaults to 1.0, which would make an absent heal look like +0 health.
func add_stat(key: String) -> float:
	var value: float = 0.0
	for m: RaidModifier in picks:
		if m.add_mods.has(key):
			value += float(m.add_mods[key])
	return value


func bag_bonus() -> Vector2i:
	var bonus: Vector2i = Vector2i.ZERO
	for m: RaidModifier in picks:
		bonus += Vector2i(m.bag_cols, m.bag_rows)
	return bonus


func names() -> Array[String]:
	var out: Array[String] = []
	for m: RaidModifier in picks:
		out.append(m.display_name)
	return out


func summaries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: RaidModifier in picks:
		out.append(m.to_dict())
	return out
