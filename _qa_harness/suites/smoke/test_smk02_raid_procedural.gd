extends "res://_qa_harness/qa/QATestCase.gd"
## SMK-02 局内场景（程序化随机地图）240 帧 0 错误冒烟。

const FRAMES: int = 240
const SEED: int = 20261214

func setup() -> void:
	RunState.selected_map = RunState.MAP_PROCEDURAL
	RunState.begin_raid(SEED)

func run() -> void:
	suite_name = "smoke/SMK-02_raid_procedural_240f"
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "RaidLevel.tscn 可加载")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	for i in FRAMES:
		await get_tree().process_frame
	a.is_true(is_instance_valid(inst), "RaidLevel 240 帧后仍存活")
	var rooms = inst.get("_rooms")
	a.not_null(rooms, "_rooms 已构建")
	if rooms != null:
		var spawns: Array = rooms.get("enemy_spawns")
		a.eq(spawns.size(), 4, "程序图敌人数=4（日志基线）")
	a.not_null(inst.get_node_or_null("Player"), "Player 节点存在")
	a.not_null(inst.get_node_or_null("HUD"), "HUD 节点存在")
