extends "res://_qa_harness/qa/QATestCase.gd"
## SMK-03 局内场景（PixelDrift 地铁站）240 帧 0 错误冒烟。

const FRAMES: int = 240
const SEED: int = 20261214

func setup() -> void:
	RunState.selected_map = RunState.MAP_METRO
	RunState.begin_raid(SEED)

func run() -> void:
	suite_name = "smoke/SMK-03_raid_metro_240f"
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "RaidLevel.tscn 可加载")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	# 地铁图 build 较重（日志：建图 1.6~2.1s），首帧给足时间，随后 240 帧推进
	for i in FRAMES:
		await get_tree().process_frame
	a.is_true(is_instance_valid(inst), "RaidLevel 240 帧后仍存活")
	var rooms = inst.get("_rooms")
	a.not_null(rooms, "_rooms 已构建")
	if rooms != null:
		var spawns: Array = rooms.get("enemy_spawns")
		# Stage 5 多层导航：恢复 11 条二层驻点 -> 17 地面 + 11 二层 = 28（旧产物只有 17 条，
		# 本行随「多层导航」需求一起改口径；工程未落盘前沿用旧基线 17 会假绿，故提前钉 28）。
		a.eq(spawns.size(), 28, "地铁图敌人数=28（17 地面 + 11 二层驻点，Stage 5 多层导航口径）")
		var loots: Array = rooms.get("loot_spawns")
		a.eq(loots.size(), 11, "地铁图物资点=11（日志基线）")
