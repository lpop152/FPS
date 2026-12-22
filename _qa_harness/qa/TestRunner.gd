extends Node
## 常驻测试驱动：发现 suites/ 下所有 test_*.gd → 逐个执行 → 汇总 PASS/FAIL。
## 以「场景方式」启动（见 run_all.ps1），autoload 由 Godot 正常初始化。
## 通过 preload 引用依赖，无 class_name。

const QABootstrap = preload("res://_qa_harness/qa/QABootstrap.gd")

const SUITES_ROOT: String = "res://_qa_harness/suites"
const RESULT_PATH: String = "user://qa_last_run.json"

## 存档守护（见 QABootstrap 头注）：_ready 第一件事 arm，正常收尾 + 异常退出都 restore。
## _guard_finalized 保证 restore 只跑一次；restore 里 sha256 校验不通过就记 1 条 FAIL。
var _guard_finalized: bool = false

func _ready() -> void:
	QABootstrap.ensure_autoloads(self)   # 必须在 load 任何被测脚本之前
	QABootstrap.backup_save()            # 幂等 arm_guard()：backup + 记 length/sha256
	var t0: int = Time.get_ticks_msec()
	var total_pass: int = 0
	var total_fail: int = 0
	var results: Array = []

	for path in _discover(SUITES_ROOT):
		# 用例脚本加载失败（parse error / 依赖缺失）必须**快速失败**：
		# 之前 `script.new()` 对 null 抛错后整轮不退出，进程挂死到被外部 kill，
		# 门既不红也不绿（2026-12-14 实测踩到：镜像里 nav_obb.gd 半写状态导致挂 5 分钟）。
		var script: Script = load(path)
		# 解析失败的脚本可能返回 null，也可能返回"不可实例化"的对象（GDScript 解析错误时常见），
		# 后者直接 .new() 会抛 "Nonexistent function 'new'" 并让整轮挂死。两种都要快速失败。
		if script == null or not script.can_instantiate():
			total_fail += 1
			print("[QA] FAIL  %s  pass=0 fail=1 (script failed to load/parse)" % path)
			print("      - cannot load script (parse error / missing dependency): " + path)
			results.append({
				"suite": path, "path": path, "pass": 0, "fail": 1,
				"failures": ["cannot load script: " + path],
			})
			continue
		var case = script.new()
		if case == null:
			total_fail += 1
			print("[QA] FAIL  %s  pass=0 fail=1 (not instantiable)" % path)
			results.append({
				"suite": path, "path": path, "pass": 0, "fail": 1,
				"failures": ["cannot instantiate: " + path],
			})
			continue
		add_child(case)
		case.suite_name = str(case.suite_name)
		case.setup()
		await case.run()
		case.teardown()
		total_pass += case.a.passed
		total_fail += case.a.failed
		var verdict: String = "PASS" if case.a.failed == 0 else "FAIL"
		print("[QA] %s  %s  pass=%d fail=%d" % [verdict, case.suite_name, case.a.passed, case.a.failed])
		if case.a.failed > 0:
			for m in case.a.failures:
				print("      - " + m)
		results.append({
			"suite": case.suite_name, "path": path,
			"pass": case.a.passed, "fail": case.a.failed,
			"failures": case.a.failures.duplicate(),
		})
		case.queue_free()

	# 存档守护收尾：restore + sha256 校验（增量字节/哈希不一致 -> 记 1 条 FAIL，不静默过关）。
	var guard_res: Dictionary = QABootstrap.restore_save()
	_guard_finalized = true
	if not bool(guard_res.get("ok", false)):
		total_fail += 1
		print("[QA] FAIL  test/save_guard  pass=0 fail=1 (save restore verification failed)")
		print("      - save guard not verified: reason=%s expected=%d bytes / %s" % [
			str(guard_res.get("reason", "unknown")),
			int(guard_res.get("bytes", 0)),
			str(guard_res.get("sha256", "")),
		])
		results.append({
			"suite": "test/save_guard", "path": "QABootstrap.gd",
			"pass": 0, "fail": 1,
			"failures": ["save guard verification failed: reason=" + str(guard_res.get("reason", "unknown"))],
		})
	var elapsed: int = Time.get_ticks_msec() - t0
	print("[QA] TOTAL pass=%d fail=%d elapsed=%dms" % [total_pass, total_fail, elapsed])
	_write_json(results, total_pass, total_fail, elapsed)
	# 退出码即质量门：0=PASS，1=FAIL。PowerShell 端再叠加 stderr 关键字扫描。
	get_tree().quit(1 if total_fail > 0 else 0)

## 异常退出兜底（脚本运行时错误导致 _ready 中断、场景被切、进程被正常关）：只要还没正常
## 收尾，就把存档守护 restore 掉。被外部强杀（kill -9）时靠下次 arm 的 stale guard 回灌。
func _exit_tree() -> void:
	if _guard_finalized:
		return
	_restore_on_abnormal_exit("_exit_tree")

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not _guard_finalized:
		_restore_on_abnormal_exit("NOTIFICATION_PREDELETE")

func _restore_on_abnormal_exit(where: String) -> void:
	_guard_finalized = true
	print("[QA] runner leaving abnormally (%s) before normal finalize -> restoring save guard now" % where)
	var r: Dictionary = QABootstrap.restore_save()
	if bool(r.get("ok", false)):
		print("[QA] save guard restored on abnormal exit (%s)" % where)
	else:
		print("[QA] SAVE GUARD FAIL on abnormal exit (%s): reason=%s" % [where, str(r.get("reason", "unknown"))])

func _discover(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		push_error("[QA] cannot open suites dir: " + dir_path)
		return out
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while name != "":
		var full: String = dir_path + "/" + name
		if dir.current_is_dir():
			if not name.begins_with("."):
				out.append_array(_discover(full))
		elif name.begins_with("test_") and name.ends_with(".gd"):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out

func _write_json(results: Array, p: int, f: int, ms: int) -> void:
	var obj: Dictionary = {
		"pass": p, "fail": f, "elapsed_ms": ms, "suites": results,
		"stamp": Time.get_datetime_string_from_system(),
	}
	var file := FileAccess.open(RESULT_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(obj, "  "))
		file.close()
