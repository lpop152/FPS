extends "res://_qa_harness/qa/QATestCase.gd"
## SMK-04 局内张力包（Raid Tension Pack）回归套件：T1 行动时钟 / T2 击杀掉落 / T3 击杀确认 /
## T4 三选一延后 / T5 地铁战利品随 raid_seed 随机化。
## 判据来源：docs/design/fun-sprint-proposal.md §3.2（T1-T5 验收数字），接口名以 §3.2 为准。
##
## 写用例时踩过的坑（QA 备注）：
## 1) _finish() -> _show_result() 会 EventBus.push_modal() 且不配对 pop（RaidLevel.gd:879）。
##    teardown 把 modal_ui_count 恢复到 suite 开始前的基线，避免 modal 计数泄漏到后续套件。
## 2) T2/T3 不走 _on_enemy_killed（它末尾 call_deferred 会去弹三选一）：
##    T2 调独立入口 _drop_kill_loot(pos)；T3 调 HUD.on_kill_confirmed(kills,total)。
##    只有 T4 调 _on_enemy_killed —— 它正是 T4 的待测入口（交战中应挂起、不弹）。
## 3) _finish 会经 MetaSave.resolve_raid 写 user://meta_save.json；QABootstrap 已 backup/restore 兜底。
##    终局断言（fail_reason / extracted / flow.state）一律放在 _finish 之后的最后一步。
## 4) T5 全部运行时读 inst._loots，不硬编码容器坐标 / item_id（LOOT_SLOTS 已被 engineering 重排）。
## 5) headless 下 process_frame 约 0.008s（实测 ~125fps），不是 60fps：T4 的 2.5s 冷静计时
##    必须按真实时钟等（200 帧只有 ~1.6s，会误红）；T1 超时用"最多 N 帧直到 _finished"而非死等 5 帧。
## 6) 工程未落 T1-T5 时：新 API 一律 has_method()/get() 守卫，缺功能只红断言、不抛错挂死。
## 7) T4 口径（team-lead 2026-12-16 裁定，engineering 已改 `_process`）：**交战期间 _calm_timer 清零、
##    只在无交战时累积**（if engaged: _calm_timer = 0.0 else: += delta）。回归断言：交战保持 >=3.0s
##    -> 不弹 / 仍挂起 / _calm_timer==0.0；敌人转 IDLE 后 3 帧内不弹（旧实现"交战照涨"这里下一帧就弹）。

const FRAMES_SMOKE: int = 240
const RAID_SEED: int = 20261214
const LOOT_SEED_A: int = 111
const LOOT_SEED_B: int = 222
const CALM_WAIT_MS: int = 6000
## T4 回归：敌人在 COMBAT 状态保持的墙钟时长（须 > DRAFT_CALM_DELAY 2.5s）
const ENGAGED_HOLD_MS: int = 3000
## T4：IDLE 后到 _on_player_damaged 前的"无交战累积"观察窗（< 2.5s）
const CALM_PROBE_MS: int = 1000

var _modal_baseline: int = 0
var _popped_in_teardown: int = 0


func setup() -> void:
	_modal_baseline = EventBus.modal_ui_count
	_popped_in_teardown = 0


func teardown() -> void:
	# 头注 1：_finish -> _show_result 的 modal 不配对 pop，这里恢复到基线（含未预期的泄漏）。
	var before: int = EventBus.modal_ui_count
	var guard: int = 0
	while EventBus.modal_ui_count > _modal_baseline and guard < 16:
		EventBus.pop_modal()
		_popped_in_teardown += 1
		guard += 1
	print("[QA-SMK04] teardown: modal_ui_count %d -> %d (baseline=%d, popped=%d)" % [
			before, EventBus.modal_ui_count, _modal_baseline, _popped_in_teardown])


func run() -> void:
	suite_name = "smoke/SMK-04_raid_tension"
	var p0: int = a.passed
	var f0: int = a.failed
	await _t1_clock()
	_section("T1_raid_clock", p0, f0)
	p0 = a.passed
	f0 = a.failed
	var inst_b: Node = await _t2_kill_drop()
	_section("T2_kill_drop", p0, f0)
	p0 = a.passed
	f0 = a.failed
	_t3_kill_confirm(inst_b)
	_section("T3_kill_confirm", p0, f0)
	p0 = a.passed
	f0 = a.failed
	await _t4_draft_defer(inst_b)
	_section("T4_draft_defer", p0, f0)
	p0 = a.passed
	f0 = a.failed
	await _t5_loot_seed()
	_section("T5_loot_seed", p0, f0)


func _section(tag: String, p0: int, f0: int) -> void:
	print("[QA-SMK04-DET] %s pass=%d fail=%d" % [tag, a.passed - p0, a.failed - f0])


# --------------------------------------------------------------------------- #
# 小工具
# --------------------------------------------------------------------------- #

func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _spawn_raid(map_kind: int, seed_value: int) -> Node:
	RunState.selected_map = map_kind
	RunState.begin_raid(seed_value)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	if packed == null:
		return null
	var inst: Node = packed.instantiate()
	attach(inst)
	return inst


func _free_raid(inst: Node) -> void:
	if inst != null and is_instance_valid(inst):
		inst.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


## 清空 _dropped 后按 _kills = 1,2,3 连调 3 次 _drop_kill_loot，返回 {"ids": [String], "kinds": [int]}。
## 说明：_drop_kill_loot 的骰子种子 = (RunState.raid_seed + _kills * 104729)，调用时读 RunState，
## 所以这里显式写 RunState.raid_seed = seed_value（同 seed 跨实例可复现 / 换 seed 可对比）。
func _drop_series(inst: Node, seed_value: int) -> Dictionary:
	RunState.raid_seed = seed_value
	var dropped: Variant = inst.get("_dropped")
	if dropped == null or not (dropped is Array):
		return {"ids": [], "kinds": []}
	for d in dropped:
		if d != null and is_instance_valid(d):
			d.queue_free()
	dropped.clear()
	for k in [1, 2, 3]:
		inst.set("_kills", k)
		inst.call("_drop_kill_loot", Vector3.ZERO)
	var ids: Array = []
	var kinds: Array = []
	for d in dropped:
		var it: Variant = d.get("item") if d != null else null
		ids.append(String(it.get("item_id")) if it != null else "<nil>")
		kinds.append(int(it.get("kind")) if it != null else -1)
	return {"ids": ids, "kinds": kinds}


## 运行时读 inst._loots 的每个容器 item_id 序列（不硬编码坐标 / item_id）。
func _loot_series(inst: Node) -> Array:
	var out: Array = []
	var loots: Variant = inst.get("_loots")
	if loots == null or not (loots is Array):
		return out
	for c in loots:
		var ids: Array = []
		if c != null and is_instance_valid(c) and c.has_method("get_items"):
			var items: Variant = c.call("get_items")
			if items is Array:
				for it in items:
					if it != null:
						ids.append(String(it.get("item_id")))
		out.append(ids)
	return out


func _first_rect_color(root: Variant) -> Variant:
	if root == null or not (root is Node):
		return null
	return _find_rect_color(root as Node)


func _find_rect_color(n: Node) -> Variant:
	for ch in n.get_children():
		if ch is ColorRect:
			return (ch as ColorRect).color
		var r: Variant = _find_rect_color(ch)
		if r != null:
			return r
	return null


# --------------------------------------------------------------------------- #
# T1 行动时钟
# --------------------------------------------------------------------------- #

func _t1_clock() -> void:
	var inst: Node = _spawn_raid(RunState.MAP_PROCEDURAL, RAID_SEED)
	a.not_null(inst, "T1 行动时钟: RaidLevel.tscn 实例化")
	if inst == null:
		return
	var cmap: Dictionary = inst.get_script().get_script_constant_map() \
			if inst.get_script() != null else {}
	var limit_val: float = float(cmap.get("RAID_TIME_LIMIT", -1.0))
	a.near(limit_val, 300.0, 0.0001, "T1 行动时钟: RaidLevel.RAID_TIME_LIMIT == 300.0s")
	var has_tl: bool = inst.has_method("time_left")
	a.is_true(has_tl, "T1 行动时钟: RaidLevel.time_left() 访问器存在")
	a.is_true(inst.get("_time_left") != null, "T1 行动时钟: _time_left 字段存在")

	# (1) 实例化后初始值
	var tl0: float = float(inst.call("time_left")) if has_tl else -1.0
	a.in_range(tl0, 299.0, 300.0, "T1 行动时钟: 实例化后 time_left() in [299.0, 300.0]")

	# HUD 时钟读数
	await _wait_frames(3)
	var hud: Node = inst.get("_hud")
	a.not_null(hud, "T1 行动时钟: _hud 存在")
	var clock_panel: Variant = hud.get("_clock_panel") if hud != null else null
	if clock_panel != null and clock_panel is CanvasItem:
		a.eq((clock_panel as CanvasItem).visible, true,
				"T1 行动时钟: HUD._clock_panel.visible == true")
	else:
		a.is_true(false, "T1 行动时钟: HUD._clock_panel 存在且可见 | panel=%s" % str(clock_panel))

	# (2) 240 帧冒烟不误触 + 时钟确实在走
	await _wait_frames(FRAMES_SMOKE)
	a.eq(inst.get("_finished"), false, "T1 行动时钟: 240 帧后 _finished == false（冒烟不误触）")
	var tl1: float = float(inst.call("time_left")) if has_tl else -1.0
	a.in_range(tl1, 290.0, 300.0, "T1 行动时钟: 240 帧后 time_left() in [290.0, 300.0]")
	a.is_true(tl1 < tl0 - 0.1, "T1 行动时钟: 240 帧内时钟确实在走 (%.3f -> %.3f)" % [tl0, tl1])

	# (5) busy 冻结：背包打开期间不烧时间；关掉后恢复
	var ui: Node = inst.get("_ui")
	a.is_true(ui != null and ui.has_method("is_open"), "T1 行动时钟: _ui 存在")
	var tl_before: float = float(inst.call("time_left")) if has_tl else -1.0
	inst.call("_open_backpack")
	await _wait_frames(2)
	a.eq(ui != null and bool(ui.call("is_open")), true,
			"T1 行动时钟: _open_backpack() 后 _ui.is_open() == true")
	await _wait_frames(60)
	var tl_busy: float = float(inst.call("time_left")) if has_tl else -1.0
	a.near(tl_busy, tl_before, 0.0005,
			"T1 行动时钟: busy（背包打开）60 帧期间 time_left 不下降")
	if ui != null and bool(ui.call("is_open")):
		ui.call("close")
	await _wait_frames(12)
	var tl_resumed: float = float(inst.call("time_left")) if has_tl else -1.0
	a.is_true(tl_resumed < tl_busy - 0.001,
			"T1 行动时钟: 关闭背包后时钟恢复走动 (%.4f -> %.4f)" % [tl_busy, tl_resumed])

	# EXTRACTING 仍烧：包里有 1 件战利品 + 置 _extract._inside=true（test seam，免 Area3D 物理帧抖动）
	var inv: Variant = inst.get("_inventory")
	var added: bool = false
	if inv != null and inv.has_method("add"):
		added = bool(inv.call("add", ItemCatalog.ammo_item(0)))
	a.is_true(added, "T1 行动时钟(EXTRACTING): 背包内放入 1 件战利品（满足撤离条件）")
	var ext: Node = inst.get("_extract")
	a.not_null(ext, "T1 行动时钟(EXTRACTING): _extract 存在")
	var flow: Variant = inst.get("_flow")
	if ext != null and flow != null:
		ext.set("_inside", true)
		var tl_ext0: float = float(inst.call("time_left")) if has_tl else -1.0
		var saw_ext: bool = false
		for i in 40:
			await get_tree().process_frame
			if int(flow.get("state")) == int(RaidFlow.State.EXTRACTING):
				saw_ext = true
			var now_tl: float = float(inst.call("time_left")) if has_tl else -1.0
			if now_tl < tl_ext0 - 0.05:
				break
			if bool(inst.get("_finished")):
				break
		a.is_true(saw_ext, "T1 行动时钟(EXTRACTING): 进入 EXTRACTING 读秒")
		var tl_ext1: float = float(inst.call("time_left")) if has_tl else -1.0
		a.is_true(tl_ext1 < tl_ext0 - 0.04,
				"T1 行动时钟(EXTRACTING): 撤离读秒期间时钟照烧（不冻结） (%.4f -> %.4f)" % [tl_ext0, tl_ext1])
		# 撤掉撤离区占位，回 ACTIVE，避免 3s 读秒走完把本实例提前结算掉
		ext.set("_inside", false)
		await _wait_frames(3)

	# (3) 超时终局：_time_left = 0.02 -> _finish(false, &"timeout")；终局断言放最后
	inst.set("_time_left", 0.02)
	var finished: bool = false
	for i in 300:
		await get_tree().process_frame
		if bool(inst.get("_finished")):
			finished = true
			break
	a.is_true(finished, "T1 行动时钟超时: _time_left=0.02 -> _finished == true")
	a.eq(RunState.fail_reason, &"timeout", "T1 行动时钟超时: RunState.fail_reason == timeout")
	a.eq(RunState.extracted, false, "T1 行动时钟超时: RunState.extracted == false")
	var fstate: int = int(flow.get("state")) if flow != null else -1
	a.eq(fstate, int(RaidFlow.State.RESULT), "T1 行动时钟超时: _flow.state == RaidFlow.State.RESULT")
	await _free_raid(inst)


# --------------------------------------------------------------------------- #
# T2 击杀掉落（返回实例给 T3/T4 复用）
# --------------------------------------------------------------------------- #

func _t2_kill_drop() -> Node:
	var inst: Node = _spawn_raid(RunState.MAP_PROCEDURAL, RAID_SEED)
	a.not_null(inst, "T2 击杀掉落: RaidLevel.tscn 实例化")
	if inst == null:
		return null
	var has_drop: bool = inst.has_method("_drop_kill_loot")
	a.is_true(has_drop, "T2 击杀掉落: RaidLevel._drop_kill_loot(pos) 独立入口存在")
	var dropped: Variant = inst.get("_dropped")
	var dropped_ok: bool = dropped != null and dropped is Array
	a.is_true(dropped_ok, "T2 击杀掉落: _dropped 列表存在")

	if dropped_ok and has_drop:
		# (1) _kills = 2 调一次
		inst.set("_kills", 2)
		inst.call("_drop_kill_loot", Vector3.ZERO)
		a.eq(dropped.size(), 1, "T2 击杀掉落: _kills=2 调一次 _drop_kill_loot -> _dropped.size() == 1")
		var d0: Variant = dropped[0] if dropped.size() > 0 else null
		var it0: Variant = d0.get("item") if d0 != null else null
		a.is_true(it0 != null, "T2 击杀掉落: 掉落物 item != null")
		a.is_true(it0 != null and int(it0.get("value")) > 0,
				"T2 击杀掉落: 掉落物 item.value > 0")
		# (2) 再调两次 -> 3 个
		inst.call("_drop_kill_loot", Vector3.ZERO)
		inst.call("_drop_kill_loot", Vector3.ZERO)
		a.eq(dropped.size(), 3,
				"T2 击杀掉落: 连调 3 次 -> _dropped.size() == 3（上限与去重不吞）")

		# (3)(6) 确定性序列 + 首杀必掉 AMMO（本实例 seed = RAID_SEED）
		var s_b: Dictionary = _drop_series(inst, RAID_SEED)
		var ids_b: Array = s_b.get("ids", [])
		var kinds_b: Array = s_b.get("kinds", [])
		a.eq(ids_b.size(), 3, "T2 击杀掉落: _kills=1,2,3 三次掉落的 item_id 序列长度 == 3")
		a.is_true(kinds_b.size() >= 1 and int(kinds_b[0]) == int(LootItem.Kind.AMMO),
				"T2 击杀掉落: 首杀（_kills<=1）必掉 AMMO | kind=%s" % str(kinds_b[0] if kinds_b.size() >= 1 else "<none>"))

		# (4) 拾取：_dropped.size() 减 1 且 _inventory.used_cells() 增加
		var inv: Variant = inst.get("_inventory")
		var used_before: int = int(inv.call("used_cells")) \
				if inv != null and inv.has_method("used_cells") else -1
		if dropped.size() > 0:
			inst.call("_pick_up", dropped[0])
		a.eq(dropped.size(), 2, "T2 击杀掉落: _pick_up(_dropped[0]) -> _dropped.size() 减 1")
		var used_after: int = int(inv.call("used_cells")) \
				if inv != null and inv.has_method("used_cells") else -2
		a.is_true(used_after > used_before,
				"T2 击杀掉落: 拾取后 _inventory.used_cells() 增加 (%d -> %d)" % [used_before, used_after])

		# 上限 24
		for i in 40:
			inst.call("_drop_kill_loot", Vector3.ZERO)
		a.eq(dropped.size(), 24, "T2 击杀掉落: 上限保护 -> _dropped.size() 封顶 24")

		# 同 seed 两次实例化序列逐项相等；换 seed 至少 1 处不同
		var inst_c: Node = _spawn_raid(RunState.MAP_PROCEDURAL, RAID_SEED)
		a.not_null(inst_c, "T2 击杀掉落: 同 seed 第二实例化")
		if inst_c != null and inst_c.has_method("_drop_kill_loot"):
			var s_c: Dictionary = _drop_series(inst_c, RAID_SEED)
			var ids_c: Array = s_c.get("ids", [])
			a.eq(ids_c, ids_b, "T2 击杀掉落: 同 raid_seed 两次实例化 item_id 序列逐项相等")
			var s_d: Dictionary = _drop_series(inst_c, RAID_SEED + 777)
			var ids_d: Array = s_d.get("ids", [])
			var diff: int = 0
			for i in mini(ids_b.size(), ids_d.size()):
				if ids_b[i] != ids_d[i]:
					diff += 1
			a.is_true(diff >= 1, "T2 击杀掉落: 换 raid_seed -> 至少 1 处 item_id 不同 (diff=%d/3)" % diff)
		await _free_raid(inst_c)
		RunState.raid_seed = RAID_SEED

	return inst


# --------------------------------------------------------------------------- #
# T3 击杀确认（HUD 标记）
# --------------------------------------------------------------------------- #

func _t3_kill_confirm(inst: Node) -> void:
	if inst == null or not is_instance_valid(inst):
		a.is_true(false, "T3 击杀确认: 实例缺失（T2 实例化失败）")
		return
	var hud: Node = inst.get("_hud")
	a.not_null(hud, "T3 击杀确认: _hud 存在")
	if hud == null:
		return
	var has_fn: bool = hud.has_method("on_kill_confirmed")
	a.is_true(has_fn, "T3 击杀确认: HUD.on_kill_confirmed(kills,total) 存在")
	var km: Variant = hud.get("_kill_marker")
	var hm: Variant = hud.get("_hit_marker")
	a.is_true(km != null and km is Control, "T3 击杀确认: HUD._kill_marker 节点已构建")
	a.is_true(hm != null and hm is Control, "T3 击杀确认: HUD._hit_marker 节点已构建（对照）")
	a.is_true(km != null and hm != null and km != hm,
			"T3 击杀确认: _kill_marker 与 _hit_marker 不是同一节点")
	if has_fn:
		hud.call("on_kill_confirmed", 3, 17)
	if km != null and km is CanvasItem:
		a.eq((km as CanvasItem).visible, true,
				"T3 击杀确认: on_kill_confirmed(3,17) -> _kill_marker.visible == true")
	else:
		a.is_true(false, "T3 击杀确认: _kill_marker.visible 断言（节点缺失）")
	# 颜色：击杀标记 UITheme.BAD（红）vs 命中标记 UITheme.GREEN
	var c_kill: Variant = _first_rect_color(km)
	var c_hit: Variant = _first_rect_color(hm)
	a.is_true(c_kill != null and c_hit != null,
			"T3 击杀确认: 两个 marker 均有 ColorRect 短杠（可读颜色）")
	if c_kill != null and c_hit != null:
		a.is_true((c_kill as Color).is_equal_approx(UITheme.BAD),
				"T3 击杀确认: _kill_marker 色 == UITheme.BAD | actual=%s" % str(c_kill))
		a.is_true((c_hit as Color).is_equal_approx(UITheme.GREEN),
				"T3 击杀确认: _hit_marker 色 == UITheme.GREEN | actual=%s" % str(c_hit))


# --------------------------------------------------------------------------- #
# T4 三选一延后（复用 T2/T3 实例；结束即释放）
# --------------------------------------------------------------------------- #

func _t4_draft_defer(inst: Node) -> void:
	if inst == null or not is_instance_valid(inst):
		a.is_true(false, "T4 三选一延后: 实例缺失（T2 实例化失败）")
		return
	var enemies: Variant = inst.get("_enemies")
	var n_enemies: int = enemies.size() if enemies != null and enemies is Array else -1
	a.eq(n_enemies, 4, "T4 三选一延后: 程序图敌人 4 个（数量基线）")
	if n_enemies <= 0:
		await _free_raid(inst)
		return
	# 冻结全部敌人 AI：避免等待期间 Enemy 自己改 _state 让测试抖动
	for e in enemies:
		if e != null and is_instance_valid(e):
			e.set_physics_process(false)
			e.set_process(false)
	var e0: Variant = enemies[0]
	var has_engaged: bool = e0 != null and e0.has_method("is_engaged")
	a.is_true(has_engaged, "T4 三选一延后: Enemy.is_engaged() 存在")
	var any_fn: bool = inst.has_method("_any_enemy_engaged")
	a.is_true(any_fn, "T4 三选一延后: RaidLevel._any_enemy_engaged() 存在")
	if any_fn:
		a.eq(bool(inst.call("_any_enemy_engaged")), false,
				"T4 三选一延后: 初始无敌人交战 (_any_enemy_engaged() == false)")
	e0.set("_state", Enemy.State.COMBAT)
	if has_engaged:
		a.eq(bool(e0.call("is_engaged")), true, "T4 三选一延后: _state=COMBAT -> is_engaged() == true")
	if any_fn:
		a.eq(bool(inst.call("_any_enemy_engaged")), true,
				"T4 三选一延后: 有敌人 COMBAT -> _any_enemy_engaged() == true")

	# (1) 交战中击杀 -> 下一帧不弹三选一（_pickup 关着）且挂起 _draft_pending == true
	inst.set("_kills", 1)
	inst.call("_on_enemy_killed", &"sentinel_01", Vector3.ZERO)
	await _wait_frames(2)
	var pickup: Node = inst.get("_pickup")
	var pickup_open: bool = pickup != null and bool(pickup.call("is_open"))
	a.eq(pickup_open, false,
			"T4 三选一延后: 交战中击杀 -> 下一帧 _pickup.is_open() == false（不打断交火）")
	a.eq(inst.get("_draft_pending"), true,
			"T4 三选一延后: 交战中击杀 -> _draft_pending == true（挂起）")

	# T4 回归（team-lead 2026-12-16 补）：交战期间 _calm_timer 必须清零、不得"预充"。
	# 旧实现（交战也累积）：交战 > 2.5s 后敌人一转 IDLE，下一帧就弹 = 「脱离 0s 弹窗」。
	# 新实现（if engaged: _calm_timer = 0.0 else: += delta）：交战再久，脱离后仍须从 0 等满 2.5s。
	var t_eng: int = Time.get_ticks_msec()
	var opened_engaged: bool = false
	while Time.get_ticks_msec() - t_eng < ENGAGED_HOLD_MS:
		await get_tree().process_frame
		if pickup != null and bool(pickup.call("is_open")):
			opened_engaged = true
			break
	a.eq(opened_engaged, false,
			"T4 回归: 交战持续 >=3.0s 期间 _pickup.is_open() 始终 == false（不弹）")
	a.eq(inst.get("_draft_pending"), true,
			"T4 回归: 交战持续 >=3.0s 后仍挂起 (_draft_pending == true)")
	var ct_eng: Variant = inst.get("_calm_timer")
	a.is_true(ct_eng != null and absf(float(ct_eng)) <= 0.001,
			"T4 回归: 交战期间 _calm_timer 清零不累积 (== 0.0) | calm_timer=%s" % str(ct_eng))

	# (2a) 敌人切回 IDLE -> 脱离交战的瞬间/最初几帧**不得**弹窗（旧实现这里下一帧就弹 -> 回归断言能抓住）
	e0.set("_state", Enemy.State.IDLE)
	if has_engaged:
		a.eq(bool(e0.call("is_engaged")), false,
				"T4 三选一延后: _state=IDLE -> is_engaged() == false")
	await _wait_frames(3)
	a.eq(pickup != null and bool(pickup.call("is_open")), false,
			"T4 回归: 敌人转 IDLE 后 3 帧内 _pickup.is_open() == false（脱离瞬间不得弹窗）")
	a.eq(inst.get("_draft_pending"), true,
			"T4 回归: 敌人转 IDLE 后 3 帧内仍挂起 (_draft_pending == true)")

	# (2b) 无交战才累积：IDLE 后等 ~1.0s，_calm_timer 应 >0 且仍未弹；此时挨打 -> 计时清零
	var t_calm: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_calm < CALM_PROBE_MS:
		await get_tree().process_frame
		if pickup != null and bool(pickup.call("is_open")):
			break
	var ct_before: Variant = inst.get("_calm_timer")
	a.is_true(ct_before != null and float(ct_before) > 0.0,
			"T4 三选一延后: 无交战期间 _calm_timer 在累积 (>0) | calm_timer=%s" % str(ct_before))
	a.eq(pickup != null and bool(pickup.call("is_open")), false,
			"T4 回归: 无交战 1.0s（< 2.5s）时 _pickup 仍未开")
	inst.call("_on_player_damaged", 1)
	var t_reset: int = Time.get_ticks_msec()
	var ct_after: Variant = inst.get("_calm_timer")
	a.is_true(ct_after != null and absf(float(ct_after)) <= 0.0001,
			"T4 三选一延后: _on_player_damaged 后 _calm_timer == 0.0 | calm_timer=%s" % str(ct_after))

	# (2c) 挨打后重新满 2.5s 冷静 -> 自动弹出三选一（真实时钟等，见头注 5）
	var opened: bool = false
	var t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < CALM_WAIT_MS:
		await get_tree().process_frame
		if pickup != null and bool(pickup.call("is_open")):
			opened = true
			break
	a.is_true(opened, "T4 三选一延后: 脱离交战 + 2.5s 未受伤 -> _pickup.is_open() == true")
	a.is_true(opened and (Time.get_ticks_msec() - t_reset) >= 2400,
			"T4 回归: 挨打重计时后 >=2.4s 才弹（满 2.5s 冷静窗口）| since_reset_ms=%d" % (Time.get_ticks_msec() - t_reset))
	a.eq(inst.get("_draft_pending"), false,
			"T4 三选一延后: 三选一弹出后 _draft_pending == false")
	# 选一张卡走真实关闭路径（_on_card_pressed -> chosen -> _on_modifier_chosen -> flow 回 ACTIVE）。
	# 若只 close() 不选卡，flow 会停在 DRAFT，_request_draft() 按设计直接 return（不挂起），第 (4) 步没法测。
	if pickup != null and bool(pickup.call("is_open")):
		pickup.call("_on_card_pressed", 0)
	await _wait_frames(2)
	var flow_b: Variant = inst.get("_flow")
	a.eq(flow_b != null and int(flow_b.get("state")) == int(RaidFlow.State.ACTIVE), true,
			"T4 三选一延后: 选卡后 _flow.state 回到 ACTIVE")

	# (4) _finish 清挂起：再次挂起后直接 _finish -> _draft_pending 归 false 且不再弹
	e0.set("_state", Enemy.State.COMBAT)
	inst.set("_kills", 1)
	inst.call("_on_enemy_killed", &"sentinel_02", Vector3.ZERO)
	await _wait_frames(2)
	a.eq(inst.get("_draft_pending"), true,
			"T4 三选一延后: 第二次交战击杀再次挂起 (_draft_pending == true)")
	inst.call("_finish", false, &"timeout")
	a.eq(inst.get("_draft_pending"), false, "T4 三选一延后: _finish 清空 _draft_pending")
	await _wait_frames(10)
	a.eq(pickup != null and bool(pickup.call("is_open")), false,
			"T4 三选一延后: _finish 后挂起的三选一不再弹出")
	await _free_raid(inst)


# --------------------------------------------------------------------------- #
# T5 地铁战利品随 raid_seed 随机化
# --------------------------------------------------------------------------- #

func _t5_loot_seed() -> void:
	# 实例 1（seed 111）
	var m1: Node = _spawn_raid(RunState.MAP_METRO, LOOT_SEED_A)
	a.not_null(m1, "T5 箱子随机: 地铁 RaidLevel.tscn 实例化（seed=111）")
	if m1 == null:
		return
	var loots1: Variant = m1.get("_loots")
	a.is_true(loots1 != null and loots1 is Array and loots1.size() == 11,
			"T5 箱子随机: inst._loots.size() == 11")
	var rooms1: Variant = m1.get("_rooms")
	var ls1: Variant = rooms1.get("loot_spawns") if rooms1 != null else null
	a.is_true(ls1 != null and ls1 is Array and ls1.size() == 11,
			"T5 箱子随机: _rooms.loot_spawns.size() == 11")
	var series1: Array = _loot_series(m1)
	a.eq(series1.size(), 11, "T5 箱子随机: 11 个容器都读到内容序列")
	var nonempty: int = 0
	for ids in series1:
		if ids is Array and (ids as Array).size() >= 1:
			nonempty += 1
	a.eq(nonempty, 11, "T5 箱子随机: 每个容器 items().size() >= 1")
	await _free_raid(m1)

	# 实例 2（同 seed 111）-> 确定性
	var m2: Node = _spawn_raid(RunState.MAP_METRO, LOOT_SEED_A)
	a.not_null(m2, "T5 箱子随机: 地铁第二实例化（同 seed=111）")
	if m2 == null:
		return
	var series2: Array = _loot_series(m2)
	a.eq(series2, series1, "T5 箱子随机: 同 raid_seed=111 两次实例化 11 个容器 item_id 序列完全一致")

	# 换 seed 222：改 RunState.raid_seed 后重掷同一批容器。
	# _roll_contents 的种子只依赖 kind/tier/位置/raid_seed -> 与"以 222 实例化"等价。
	RunState.raid_seed = LOOT_SEED_B
	var loots2: Variant = m2.get("_loots")
	if loots2 != null and loots2 is Array:
		for c in loots2:
			if c != null and is_instance_valid(c) and c.has_method("_roll_contents"):
				c.call("_roll_contents")
	var series3: Array = _loot_series(m2)
	var diff: int = 0
	for i in mini(series2.size(), series3.size()):
		if series2[i] != series3[i]:
			diff += 1
	a.is_true(diff >= 3, "T5 箱子随机: raid_seed 111 vs 222 -> 至少 3 个容器内容不同 (diff=%d/11)" % diff)
	RunState.raid_seed = LOOT_SEED_A
	await _free_raid(m2)
