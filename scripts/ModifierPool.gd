## Static catalogue of run perks. Base perks are always available; four
## stronger perks are locked until unlocked with credits in the range terminal.
## Loading is lazy so no .tres files are needed and every entry stays inspectable.
class_name ModifierPool
extends RefCounted

static var _all: Array[RaidModifier] = []


static func all() -> Array[RaidModifier]:
	if _all.is_empty():
		_build()
	return _all


static func by_id(wanted: StringName) -> RaidModifier:
	for m: RaidModifier in all():
		if m.id == wanted:
			return m
	return null


static func unlockable() -> Array[RaidModifier]:
	var out: Array[RaidModifier] = []
	for m: RaidModifier in all():
		if m.locked:
			out.append(m)
	return out


## Weighted draw without replacement. Locked perks require a MetaSave unlock;
## perks already at max stacks are excluded from the offer.
static func roll_choices(rng: RandomNumberGenerator, count: int = 3,
		unlocked: Array[StringName] = [], stack: ModifierStack = null) -> Array[RaidModifier]:
	var pool: Array[RaidModifier] = []
	for m: RaidModifier in all():
		if m.locked and not unlocked.has(m.id):
			continue
		if stack != null and stack.count(m.id) >= m.max_stacks:
			continue
		pool.append(m)
	var out: Array[RaidModifier] = []
	while out.size() < count and not pool.is_empty():
		var total: float = 0.0
		for m: RaidModifier in pool:
			total += _weight(m.rarity)
		var pick: float = rng.randf_range(0.0, total)
		var chosen: int = 0
		for i: int in range(pool.size()):
			pick -= _weight(pool[i].rarity)
			if pick <= 0.0:
				chosen = i
				break
		out.append(pool[chosen])
		pool.remove_at(chosen)
	return out


static func _weight(rarity: int) -> float:
	return [6.0, 3.2, 1.2, 0.35][clampi(rarity, 0, 3)]


static func _add(m: RaidModifier) -> void:
	_all.append(m)


static func _build() -> void:
	_all.clear()
	var K: int = RaidModifier.Kind.WEAPON
	var S: int = RaidModifier.Kind.SURVIVAL
	var T: int = RaidModifier.Kind.TACTICAL
	var E: int = RaidModifier.Kind.ECONOMY

	_add(RaidModifier.make(&"precision", "精密枪机",
			"瞄准扩散 ×0.72 · 腰射扩散 ×0.88", K, 1,
			{"spread_aim": 0.72, "spread_hip": 0.88}, {}, {"stacks": 2}))
	_add(RaidModifier.make(&"steady", "稳定平台",
			"后坐力 ×0.74 · 回复速度 ×1.15", K, 0,
			{"recoil": 0.74, "recover": 1.15}, {}, {"stacks": 2}))
	_add(RaidModifier.make(&"overpressure", "高压弹药",
			"单发伤害 ×1.25 · 后坐力 ×1.12", K, 2,
			{"damage": 1.25, "recoil": 1.12}))
	_add(RaidModifier.make(&"extended_mag", "扩容弹匣",
			"弹匣容量 ×1.30 · 回复速度 ×0.92", K, 0,
			{"mag_size": 1.30, "recover": 0.92}, {}, {"stacks": 2}))
	_add(RaidModifier.make(&"lightweight", "轻量化",
			"移动速度 ×1.12", S, 0, {}, {"move_speed": 1.12}))
	_add(RaidModifier.make(&"plating", "复合装甲",
			"最大生命 ×1.25 · 移动速度 ×0.96", S, 1,
			{}, {"max_health": 1.25, "move_speed": 0.96}, {"stacks": 2}))
	_add(RaidModifier.make(&"adrenaline", "肾上腺素",
			"受到伤害 ×0.75 · 移动速度 ×1.08", S, 2,
			{}, {"damage_taken": 0.75, "move_speed": 1.08}))
	_add(RaidModifier.make(&"scavenger", "拾荒者",
			"战利品价值 ×1.15", T, 0, {}, {"loot_value": 1.15}, {"stacks": 2}))
	_add(RaidModifier.make(&"packrat", "空间管理",
			"背包增加 1 列", T, 1, {}, {}, {"bag_cols": 1}))
	_add(RaidModifier.make(&"fast_extract", "快速撤离",
			"撤离读条速度 ×1.35", T, 0, {}, {"extraction_speed": 1.35}, {"stacks": 2}))
	_add(RaidModifier.make(&"silent_step", "静默行动",
			"敌人视距 ×0.75", T, 1, {}, {"enemy_sight": 0.75}, {"stacks": 2}))
	# Rule-type perks (T4b): they change how a fight is played instead of just
	# scaling a number. Additive — read through ModifierStack.add_stat().
	_add(RaidModifier.make(&"executioner", "处决协议",
			"击杀回复 12 生命", T, 1, {}, {},
			{"stacks": 2, "add": {"kill_heal": 12.0}}))
	_add(RaidModifier.make(&"salvage_rounds", "弹药回收",
			"击杀返还 3 发当前口径备弹", T, 0, {}, {},
			{"stacks": 2, "add": {"kill_ammo": 3.0}}))

	# Meta progression: bought once in the range, then permanently in the pool.
	_add(RaidModifier.make(&"headhunter", "猎头协议",
			"单发伤害 ×1.40 · 瞄准扩散 ×0.85", K, 3,
			{"damage": 1.40, "spread_aim": 0.85}, {}, {"locked": true}))
	_add(RaidModifier.make(&"bulwark", "堡垒核心",
			"最大生命 ×1.50 · 受伤 ×0.85 · 移动速度 ×0.92", S, 3,
			{}, {"max_health": 1.50, "damage_taken": 0.85,
					"move_speed": 0.92}, {"locked": true}))
	_add(RaidModifier.make(&"quartermaster", "军需官",
			"背包增加 1 列 1 行 · 战利品价值 ×1.10", E, 3,
			{}, {"loot_value": 1.10},
			{"locked": true, "bag_cols": 1, "bag_rows": 1}))
