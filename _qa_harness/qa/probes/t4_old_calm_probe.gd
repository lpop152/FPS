extends "res://_qa_harness/qa/QATestCase.gd"
## ARCHIVED ONE-OFF PROBE（不自动发现，放 tests/qa/probes/ —— 只有 suites/ 下的 test_*.gd 会被 TestRunner 扫到）
##
## 目的：反事实验证 SMK-04 T4 的新回归断言（team-lead 2026-12-16 补）能在「旧实现」上红。
## 旧实现 = `_process` 的 `if _draft_pending:` 分支**交战期间 _calm_timer 照涨**（只在弹出前判 not engaged）：
##   if _draft_pending:
##       _calm_timer += delta
##       if _calm_timer >= DRAFT_CALM_DELAY and not _any_enemy_engaged():
##           _draft_pending = false
##           _offer_modifiers()
## 新实现（engineering 已落盘）= `if _any_enemy_engaged(): _calm_timer = 0.0 else: _calm_timer += delta`。
##
## 手法（**不动任何产品文件**）：读 res://scripts/RaidLevel.gd 源码 -> 在内存里把新分支替换回旧分支
## -> `GDScript.new(); source_code = ...; reload()` 编译成独立脚本 -> 实例化 RaidLevel.tscn 后、
## add_child 之前 `inst.set_script(旧脚本)` -> `_ready` 用旧脚本跑 -> 跑与 SMK-04 T4 相同的回归序列 ->
## 旧实现下断言红（期望的"旧红原文"）。
##
## 重跑方法：拷到 `tests/suites/smoke/test_zz_t4old_probe.gd` -> 跑 `run_all.ps1` -> 读 `[QA-T4-OLD]`
## 与 T4 回归断言的 FAIL 行 -> 删掉副本。

const SEED: int = 20261214
const ENGAGED_HOLD_MS: int = 3000

const NEW_BLOCK: String = "\tif _draft_pending:\n\t\tif _any_enemy_engaged():\n\t\t\t_calm_timer = 0.0\n\t\telse:\n\t\t\t_calm_timer += delta\n\t\t\tif _calm_timer >= DRAFT_CALM_DELAY:\n\t\t\t\t_draft_pending = false\n\t\t\t\t_offer_modifiers()"
const OLD_BLOCK: String = "\tif _draft_pending:\n\t\t_calm_timer += delta\n\t\tif _calm_timer >= DRAFT_CALM_DELAY and not _any_enemy_engaged():\n\t\t\t_draft_pending = false\n\t\t\t_offer_modifiers()"

var _modal_baseline: int = 0


func setup() -> void:
	_modal_baseline = EventBus.modal_ui_count


func teardown() -> void:
	var guard: int = 0
	while EventBus.modal_ui_count > _modal_baseline and guard < 16:
		EventBus.pop_modal()
		guard += 1
	print("[QA-T4-OLD] teardown: modal_ui_count -> %d (baseline=%d)" % [EventBus.modal_ui_count, _modal_baseline])


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _drop(inst: Node) -> void:
	if inst != null and is_instance_valid(inst):
		inst.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func run() -> void:
	suite_name = "probe/SMK04_T4_old_impl"
	var src: String = FileAccess.get_file_as_string("res://scripts/RaidLevel.gd")
	var old_src: String = src.replace(NEW_BLOCK, OLD_BLOCK)
	print("[QA-T4-OLD] replace_ok=%s src_len=%d old_len=%d" % [str(old_src != src), src.length(), old_src.length()])
	if old_src == src:
		a.is_true(false, "[QA-T4-OLD] 未能匹配新口径 _draft_pending 分支（源码已变，探针需更新）")
		return
	var gd: GDScript = GDScript.new()
	gd.source_code = old_src
	var err: int = gd.reload()
	print("[QA-T4-OLD] old_script_compiled=%s err=%d can_instantiate=%s" % [str(err == OK), err, str(gd.can_instantiate())])
	if err != OK or not gd.can_instantiate():
		a.is_true(false, "[QA-T4-OLD] 旧口径脚本编译失败 err=%d" % err)
		return

	RunState.selected_map = RunState.MAP_PROCEDURAL
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	var inst: Node = packed.instantiate()
	inst.set_script(gd)   # 必须在 add_child 之前：_ready 就用旧口径脚本
	attach(inst)
	await _wait_frames(3)

	var enemies: Variant = inst.get("_enemies")
	if enemies == null or enemies.size() < 1:
		a.is_true(false, "[QA-T4-OLD] 旧脚本实例没有 _enemies")
		await _drop(inst)
		return
	for e in enemies:
		if e != null and is_instance_valid(e):
			e.set_physics_process(false)
			e.set_process(false)
	var e0: Variant = enemies[0]
	e0.set("_state", Enemy.State.COMBAT)
	inst.set("_kills", 1)
	inst.call("_on_enemy_killed", &"sentinel_01", Vector3.ZERO)
	await _wait_frames(2)
	var pickup: Node = inst.get("_pickup")
	var opened_engaged: bool = false
	print("[QA-T4-OLD] after_kill pending=%s pickup_open=%s" % [str(inst.get("_draft_pending")), str(pickup.call("is_open"))])
	# 保持交战 3.0s（旧实现：_calm_timer 会涨到 ~3.0；新实现保持 0.0）
	var t: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t < ENGAGED_HOLD_MS:
		await get_tree().process_frame
		if bool(pickup.call("is_open")):
			opened_engaged = true
			break
	var calm_eng: float = float(inst.get("_calm_timer"))
	print("[QA-T4-OLD] held_engaged_calm_timer=%.3f opened_while_engaged=%s pending=%s" % [calm_eng, str(opened_engaged), str(inst.get("_draft_pending"))])
	# 旧红断言 1：交战期间 calm 应清零（旧实现 ~3.0 -> 红）
	a.is_true(absf(calm_eng) <= 0.001, "[QA-T4-OLD] [T4回归] 交战期间 _calm_timer 清零不累积 | calm_timer=%.3f" % calm_eng)
	a.eq(opened_engaged, false, "[QA-T4-OLD] [T4回归] 交战持续 >=3.0s 期间 _pickup.is_open() 始终 == false")
	# 敌人转 IDLE 后 3 帧（旧实现：下一帧就弹 -> 红）
	e0.set("_state", Enemy.State.IDLE)
	await _wait_frames(3)
	var open3: bool = bool(pickup.call("is_open"))
	print("[QA-T4-OLD] after_idle_3f pickup_open=%s pending=%s calm_timer=%.3f" % [str(open3), str(inst.get("_draft_pending")), float(inst.get("_calm_timer"))])
	a.eq(open3, false, "[QA-T4-OLD] [T4回归] 敌人转 IDLE 后 3 帧内 _pickup.is_open() == false（脱离瞬间不得弹窗）")
	a.eq(inst.get("_draft_pending"), true, "[QA-T4-OLD] [T4回归] 敌人转 IDLE 后 3 帧内仍挂起 (_draft_pending == true)")
	await _drop(inst)
