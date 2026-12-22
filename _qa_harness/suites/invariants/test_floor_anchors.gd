extends "res://_qa_harness/qa/QATestCase.gd"
## 锚点地板门禁（P0 线上事故「地铁站一出生就掉出地图」的回归门）。
##
## 为什么现有 INV-M1/M2 抓不到那次 P0：
##   M1/M2 的采样点是"可见地板面片"（三角重心/边中点）——它们从**我们以为该测的面**出发；
##   出生点那块 77.9m^2 的朝下三角被导入器判据误杀后，它连"面"都不在采样集合里，
##   于是 87 条全绿也没看见"出生点脚下没地板"。
##
## 这条门禁反过来：**从玩家真实会站的位置出发，向下打 ray**。
##   锚点只取地图标记，不硬编码坐标：
##     player = spawn / extract       （玩家真实站位）
##     enemy  = enemy_spawns[i]        （已是 _snap_enemies_to_nav 之后的落点）
##     loot   = loot_spawns[i].pos
##   判据（team-lead 2026-12-16 分型裁定 + 同日 §4 支撑面裁定）：
##     - 所有类：锚点正上方 1m 向下 30m 必须命中 layer2，且 |命中面 y - 锚点 y| <= 2.5m。
##       （允许命中面在锚点**上方**：METRO 平面导航 y=-0.25、地面顶 0.02，命中会在锚点上方 0.27m。）
##     - player：锚点 ±2m、0.25m 步长 17x17 网格逐点向下打 ray，miss 必须为 0。
##     - enemy ：锚点 ±1.0m、0.25m 步长 9x9 网格逐点向下打 ray，miss 必须为 0。
##     - loot  ：不做网格（PROC 物资贴墙摆位，±2m 网格必然越过房间边界），改"支撑面"判据：
##               中心列从 p.y+1 起打，命中后得 center_hit.y；
##               4 个邻点（±0.25m X / ±0.25m Z）**以中心命中面为基准起打**
##               （起点 (px±0.25, center_hit.y + 0.151, pz±0.25)，向下 30m，team-lead §4 裁定 B），
##               各自必须命中且 |邻点 hit.y - center_hit.y| <= 0.15m → 5/5 全中。
##               等价于"支撑面至少 0.5m 见方"；纯几何判据，不依赖 collider 命名
##               （PROC 没有 ArtifactFloor 容器名）。0.3m 厚墙顶自然过不了；
##               邻点从中心命中面起打，可避免"邻点上方有更高墙顶/箱顶"造成的遮挡假阳性
##               （如 loot 5 的 3.0 高墙顶），同时仍封住"邻点落在更低台阶下"的假通过。
##   "miss" = 该点正下方 30m 内没有任何 layer2 命中。判的是"脚下是否空"，不是"是不是地板面"。
##
## 输出字符串保持 ASCII。

const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")

const SEED: int = 20261214
const GRID_HALF_PLAYER: float = 2.0
const GRID_HALF_ENEMY: float = 1.0
const GRID_STEP: float = 0.25
const RAY_UP: float = 1.0
const RAY_DEPTH: float = 30.0
## 命中面允许偏离锚点的最大绝对值（人站在地板上该有的高差范围；掉出地图是 30m 级）
const MAX_DROP: float = 2.5
## loot 支撑面邻点偏移（±0.25m 十字）、邻点起打高度（中心命中面上方 0.151m）与同面高差容差
const SUPPORT_OFFSET: float = 0.25
const SUPPORT_RAY_UP: float = 0.151
const SUPPORT_LEVEL_TOL: float = 0.15
const SUPPORT_OFFSETS: Array[Vector3] = [
	Vector3(0.25, 0.0, 0.0), Vector3(-0.25, 0.0, 0.0),
	Vector3(0.0, 0.0, 0.25), Vector3(0.0, 0.0, -0.25),
]

func run() -> void:
	suite_name = "invariants/floor_anchors"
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
	for i in 12:
		await get_tree().process_frame
	var rooms = inst.get("_rooms")
	a.not_null(rooms, label + " _rooms built")
	if rooms == null:
		inst.queue_free()
		return
	var adapter = MapProbeAdapter.new(rooms)
	var anchors: Array[Dictionary] = _anchors(adapter, label)
	a.ok(anchors.size() >= 4, label + " anchors collected (%d: player+enemy+loot)" % anchors.size())

	var st: Dictionary = {
		"player": {"n": 0, "ray_bad": 0, "miss": 0, "pts": 0},
		"enemy": {"n": 0, "ray_bad": 0, "miss": 0, "pts": 0},
		"loot": {"n": 0, "ray_bad": 0, "support_bad": 0, "miss": 0, "pts": 0},
	}
	var worst_dev: float = -1.0
	var worst_label: String = "-"
	for an in anchors:
		var cat: String = an["cat"]
		var tag: String = an["tag"]
		var p: Vector3 = an["pos"]
		var s: Dictionary = st[cat]
		s["n"] = int(s["n"]) + 1
		# 1) 锚点列射线：必须命中且 |hit.y - anchor.y| <= MAX_DROP
		var r: Dictionary = adapter.ray_down(p + Vector3(0, RAY_UP, 0), RAY_DEPTH)
		var hit: bool = bool(r["hit"])
		var dev: float = absf(float(r["y"]) - p.y) if hit else 999.0
		if dev > worst_dev:
			worst_dev = dev
			worst_label = "%s/%s#%d" % [cat, tag, int(an["i"])]
		var ray_bad: bool = (not hit) or dev > MAX_DROP
		if ray_bad:
			s["ray_bad"] = int(s["ray_bad"]) + 1
			print("[QA-FLOOR-ANCHOR] %s ANCHOR_MISS cat=%s tag=%s i=%d at=(%.2f,%.2f,%.2f) hit=%s dev=%.2f" % [
				label, cat, tag, int(an["i"]), p.x, p.y, p.z, hit, dev])
		# 2) 网格（按类取半径；loot 不做网格）
		var half: float = -1.0
		if cat == "player":
			half = GRID_HALF_PLAYER
		elif cat == "enemy":
			half = GRID_HALF_ENEMY
		var miss: int = 0
		var pts: int = 0
		var miss_z: float = 0.0
		var miss_x: float = 0.0
		if half > 0.0:
			var grid_n: int = int(round(half * 2.0 / GRID_STEP)) + 1
			pts = grid_n * grid_n
			for gx in grid_n:
				for gz in grid_n:
					var x: float = p.x - half + float(gx) * GRID_STEP
					var z: float = p.z - half + float(gz) * GRID_STEP
					var rr: Dictionary = adapter.ray_down(Vector3(x, p.y + RAY_UP, z), RAY_DEPTH)
					if not bool(rr["hit"]):
						miss += 1
						if miss == 1:
							miss_x = x
							miss_z = z
		s["miss"] = int(s["miss"]) + miss
		s["pts"] = int(s["pts"]) + pts
		# 3) loot 支撑面（纯几何，team-lead §4 裁定 B）：
		#    中心列命中后以 center_hit.y 为基准 —— 4 邻点从 (px±0.25, center_hit.y+0.151, pz±0.25)
		#    向下 30m，各自命中且 |邻点 hit.y - center_hit.y| <= 0.15m → 5/5（含中心）
		var nb_ok: int = 0
		var nb_worst_dy: float = 0.0
		var nb_bad_off: Vector3 = Vector3.ZERO
		var support_ok: bool = false
		if cat == "loot":
			if hit and dev <= MAX_DROP:
				var center_y: float = float(r["y"])
				for off: Vector3 in SUPPORT_OFFSETS:
					var from: Vector3 = Vector3(p.x + off.x, center_y + SUPPORT_RAY_UP, p.z + off.z)
					var rn: Dictionary = adapter.ray_down(from, RAY_DEPTH)
					var good: bool = false
					if bool(rn["hit"]):
						var dy: float = absf(float(rn["y"]) - center_y)
						if dy > nb_worst_dy:
							nb_worst_dy = dy
						if dy <= SUPPORT_LEVEL_TOL:
							good = true
							nb_ok += 1
					if not good and nb_bad_off == Vector3.ZERO:
						nb_bad_off = off
			support_ok = (nb_ok == 4)
			if not support_ok:
				s["support_bad"] = int(s["support_bad"]) + 1
				print("[QA-FLOOR-ANCHOR] %s LOOT_SUPPORT_MISS cat=loot tag=%s i=%d at=(%.2f,%.2f,%.2f) center_hit=%s center_y_dev=%.2f nb_ok=%d/4 worst_nb_dy=%.2f first_bad_off=(%+.2f,%+.2f)" % [
					label, tag, int(an["i"]), p.x, p.y, p.z, hit, dev, nb_ok, nb_worst_dy,
					nb_bad_off.x, nb_bad_off.z])
		var gtxt: String = "grid=none(by design)"
		if pts > 0:
			gtxt = "grid_half=%.1fm grid_miss=%d/%d" % [half, miss, pts]
		elif cat == "loot":
			gtxt = "grid=none(by design) support_ok=%s nb_ok=%d/4 worst_nb_dy=%.2f" % [
				support_ok, nb_ok, nb_worst_dy]
		print("[QA-FLOOR-ANCHOR] %s cat=%s tag=%s i=%d at=(%.2f,%.2f,%.2f) hit=%s hit_y_dev=%.2f %s%s" % [
			label, cat, tag, int(an["i"]), p.x, p.y, p.z, hit, dev, gtxt,
			("" if miss == 0 else " first=(%.2f,%.2f)" % [miss_x, miss_z])])

	# 硬门：按类断言
	var sp: Dictionary = st["player"]
	var se: Dictionary = st["enemy"]
	var sl: Dictionary = st["loot"]
	a.eq(int(sp["ray_bad"]), 0, "%s player anchor ray hits (bad=%d/%d, |hit.y-anchor.y|<=%.2fm)" % [
		label, int(sp["ray_bad"]), int(sp["n"]), MAX_DROP])
	a.eq(int(sp["miss"]), 0, "%s player anchor +-%.1fm/%.2fm grid miss=%d/%d (spawn+extract)" % [
		label, GRID_HALF_PLAYER, GRID_STEP, int(sp["miss"]), int(sp["pts"])])
	a.eq(int(se["ray_bad"]), 0, "%s enemy anchor ray hits (bad=%d/%d, |hit.y-anchor.y|<=%.2fm)" % [
		label, int(se["ray_bad"]), int(se["n"]), MAX_DROP])
	a.eq(int(se["miss"]), 0, "%s enemy anchor +-%.1fm/%.2fm grid miss=%d/%d" % [
		label, GRID_HALF_ENEMY, GRID_STEP, int(se["miss"]), int(se["pts"])])
	a.eq(int(sl["ray_bad"]), 0, "%s loot anchor center ray hits (bad=%d/%d, |hit.y-anchor.y|<=%.2fm)" % [
		label, int(sl["ray_bad"]), int(sl["n"]), MAX_DROP])
	a.eq(int(sl["support_bad"]), 0, "%s loot anchor support 5/5 (center+4nb @%.2fm from center_y+%.3fm, |dy|<=%.2fm) bad=%d/%d" % [
		label, SUPPORT_OFFSET, SUPPORT_RAY_UP, SUPPORT_LEVEL_TOL, int(sl["support_bad"]), int(sl["n"])])
	print("[QA-FLOOR-DET] %s anchors=%d | player n=%d ray_bad=%d grid_miss=%d/%d | enemy n=%d ray_bad=%d grid_miss=%d/%d | loot n=%d center_bad=%d support_bad=%d grid=none | worst_hit_y_dev=%.2fm (%s)" % [
		label, anchors.size(), int(sp["n"]), int(sp["ray_bad"]), int(sp["miss"]), int(sp["pts"]),
		int(se["n"]), int(se["ray_bad"]), int(se["miss"]), int(se["pts"]),
		int(sl["n"]), int(sl["ray_bad"]), int(sl["support_bad"]), worst_dev, worst_label])
	inst.queue_free()

## 锚点集合：只从适配器/地图标记取，不硬编码坐标。
## cat = 判据类别（player/enemy/loot）；tag = 来源标记名（spawn/extract/enemy/loot）。
## 兼容两种 loot 形状：Dictionary{"pos"} 或 Vector3（取不到就报，不猜）。
func _anchors(adapter, label: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({"cat": "player", "tag": "spawn", "i": 0, "pos": adapter.spawn()})
	out.append({"cat": "player", "tag": "extract", "i": 0, "pos": adapter.extract()})
	var en: Array = adapter.enemies()
	for i in en.size():
		var e: Variant = en[i]
		if e is Vector3:
			out.append({"cat": "enemy", "tag": "enemy", "i": i, "pos": e})
		elif e is Dictionary and (e as Dictionary).has("pos"):
			out.append({"cat": "enemy", "tag": "enemy", "i": i, "pos": (e as Dictionary)["pos"]})
		else:
			print("[QA-FLOOR-ANCHOR] %s UNKNOWN enemy_spawns[%d] type=%s" % [label, i, typeof(e)])
	var lt: Array = adapter.loot()
	for i in lt.size():
		var e: Variant = lt[i]
		if e is Dictionary and (e as Dictionary).has("pos"):
			out.append({"cat": "loot", "tag": "loot", "i": i, "pos": (e as Dictionary)["pos"]})
		elif e is Vector3:
			out.append({"cat": "loot", "tag": "loot", "i": i, "pos": e})
		else:
			print("[QA-FLOOR-ANCHOR] %s UNKNOWN loot_spawns[%d] type=%s" % [label, i, typeof(e)])
	return out
