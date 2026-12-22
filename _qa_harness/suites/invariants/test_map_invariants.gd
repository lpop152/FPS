extends "res://_qa_harness/qa/QATestCase.gd"
## 地图不变量套件：对程序图 + 地铁图各跑 INV-M1~M7。
## 采样坐标全部来自 MapProbeAdapter（markers + navmesh），不硬编码地图坐标。

const Invariants = preload("res://_qa_harness/qa/invariants.gd")
const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")

const SEED: int = 20261214

func run() -> void:
	suite_name = "invariants/map_geometry"
	await _run_map(RunState.MAP_PROCEDURAL, "PROC")
	await _run_map(RunState.MAP_METRO, "METRO")

func _run_map(map_id: int, label: String) -> void:
	RunState.selected_map = map_id
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, label + " RaidLevel.tscn loadable")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	# 等待地图 build + 物理/nav 空间同步（避免 --script 坑与同步时序）
	for i in 12:
		await get_tree().process_frame
	var rooms = inst.get("_rooms")
	a.not_null(rooms, label + " _rooms built")
	if rooms == null:
		inst.queue_free()
		return
	var adapter = MapProbeAdapter.new(rooms)
	var inv = Invariants.new()
	print("[QA-INV] === %s start ===" % label)
	inv.run_all(adapter, a)
	print("[QA-INV] === %s done ===" % label)
	inst.queue_free()
