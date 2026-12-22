extends "res://_qa_harness/qa/QATestCase.gd"
## SMK-01 主场景（靶场）240 帧 0 错误冒烟。
## 注意：GDScript 无全局 error hook，"0 错误"由 run_all.ps1 扫 stderr 兜底；
## 本套件断言场景节点在整段帧推进中存活、结构完整。

const FRAMES: int = 240

func run() -> void:
	suite_name = "smoke/SMK-01_main_240f"
	var packed: PackedScene = load("res://scenes/Main.tscn")
	a.not_null(packed, "Main.tscn 可加载")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	a.not_null(inst, "Main 可实例化")
	if inst == null:
		return
	attach(inst)
	# 逐帧推进 240 帧；任何 SCRIPT ERROR 会进 stderr，由 PowerShell 门控捕获
	for i in FRAMES:
		await get_tree().process_frame
	a.is_true(is_instance_valid(inst), "Main 240 帧后仍存活")
	a.not_null(inst.get_node_or_null("Player"), "Player 节点存在")
