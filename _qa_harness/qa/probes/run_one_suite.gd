extends SceneTree
## 定向单套件运行器（probes/ 下，不进自动发现）：只跑一个指定 suite，避免工程组重烘期间
## 反复 run_all.ps1 抢锁/负载噪声。用完即弃的运维探针，不属于验收门。
##
## 用法（先 sync_harness.ps1）：
##   godot --headless --path <FPS> --script res://_qa_harness/qa/probes/run_one_suite.gd
## 环境变量 QA_ONE_SUITE 可覆盖套件路径（默认 invariants/nav_layers 门禁）。
## 输出：[QA-ONE] <suite> pass=N fail=M 与 [QA-ONE-FAIL] 行；exit 0/1。
## 存档守护照样 arm/restore（走 QABootstrap），防止直跑泄漏。

const QABootstrap = preload("res://_qa_harness/qa/QABootstrap.gd")
const DEFAULT_SUITE: String = "res://_qa_harness/suites/invariants/test_nav_layers.gd"

var _case: Node = null

func _initialize() -> void:
	# 不能在 _initialize 里直接挂节点：此刻 SceneTree 尚未进入处理循环，root 的 get_tree() 还是 null。
	# 推迟到第一帧 process_frame（一次性）再建自动加载与 suite。
	process_frame.connect(_start_one_shot, CONNECT_ONE_SHOT)

func _start_one_shot() -> void:
	_go()

func _go() -> void:
	for pair in [["EventBus", "res://scripts/EventBus.gd"], ["RunState", "res://scripts/RunState.gd"], ["MetaSave", "res://scripts/MetaSave.gd"]]:
		if root.get_node_or_null(NodePath(pair[0])) == null:
			var inst: Node = load(pair[1]).new()
			inst.name = pair[0]
			root.add_child(inst)
	QABootstrap.arm_guard()
	var suite_path: String = OS.get_environment("QA_ONE_SUITE")
	if suite_path == "":
		suite_path = DEFAULT_SUITE
	var script: Script = load(suite_path)
	if script == null or not script.can_instantiate():
		print("[QA-ONE] cannot load suite: " + suite_path)
		QABootstrap.restore_save()
		quit(1)
		return
	var case = script.new()
	root.add_child(case)
	case.suite_name = str(case.suite_name)
	case.setup()
	await case.run()
	case.teardown()
	var p: int = int(case.a.passed)
	var f: int = int(case.a.failed)
	print("[QA-ONE] %s pass=%d fail=%d" % [case.suite_name, p, f])
	for m in case.a.failures:
		print("[QA-ONE-FAIL] " + str(m))
	var res: Dictionary = QABootstrap.restore_save()
	if not bool(res.get("ok", false)):
		print("[QA-ONE] SAVE GUARD FAIL: " + str(res))
		f += 1
	quit(1 if f > 0 else 0)
