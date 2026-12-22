extends "res://_qa_harness/qa/QATestCase.gd"
## Task #9b：把 INV-06/INV-08 的墙体判定从 AABB 升级为 OBB（真实墙段 / 有向矩形）。
##
## 这套件与 test_nav_walls.gd（AABB 版）**并存**：
##   - AABB 版保留作回归基线（Stage 3 已签收的证据不动）；
##   - OBB 版是新的载荷门（更能代表"导航边是否压到真实墙"）；
##   - 两者共享同一批导航/路径，数字可直接对照。
## 用例数只增不减：这是新增套件，不替换任何既有断言。
##
## 三条硬约束（team-lead Task #9b）：
##   1. 只改 tests/，不动产品代码、不重烘产物；
##   2. 不靠降低判据凑绿：artifact 应为 0、旧 carved 必须仍能抓到真实缺陷；
##   3. 必须有可证伪的注入实验（人造穿墙边：OBB 抓到、旧 AABB 抓不到）。

const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")
const NavWalls = preload("res://_qa_harness/qa/nav_walls.gd")
const NavObb = preload("res://_qa_harness/qa/nav_obb.gd")

const SEED: int = 20261214
const OLD_CARVED_NAV: String = "res://maps/PixelDriftMetro/metro_nav_carved.tres"
## Stage 5 多层导航重烘（1.2.0，2026-12-17）后按 tres 现场重算重钉。
const PINNED_BASELINE_KEY: String = "1.2.0@398f55cd84bbc2e4"

func run() -> void:
	suite_name = "invariants/nav_walls_obb"
	_injection_test()
	await _run_metro()
	await _run_proc()

## ---- 注入实验（无需场景，纯函数）：证明新判据有区分力 -------------------------
## 构造一条 45 度斜墙：长 14.14m、厚 0.3m、高 2m。
## 它的 AABB 是 10x2x10 —— 两个水平维都 >= WALL_MAX_THIN(1.0)，**旧 collect_walls 会整条筛掉**；
## OBB 判据按真实厚度 0.3m 收进来，于是能抓到横穿它的导航边。
## 这就是"AABB 漏斜墙"的最小复现，也是本判据的可证伪点：
##   若 OBB 也抓不到，说明我的 OBB 实现有 bug（而不是判据不需要升级）。
func _injection_test() -> void:
	var wall: Dictionary = {
		"a": Vector3(-5, 0, -5), "b": Vector3(5, 0, 5),
		"bottom": 0.0, "top": 2.0, "thickness": 0.3,
	}
	var segs: Array = [wall]
	var obb_walls: Array[Dictionary] = NavObb.collect(segs)
	a.eq(obb_walls.size(), 1, "INJ obb collects diagonal wall (thickness-based filter)")

	# 旧判据的筛墙口径：AABB 的 y>=1.5 且 至少一水平维<1.0
	var wall_aabb: AABB = AABB(Vector3(-5, 0, -5), Vector3(10, 2, 10))
	var sz: Vector3 = wall_aabb.size
	var old_keeps: bool = sz.y >= NavWalls.WALL_MIN_HEIGHT \
			and (sz.x < NavWalls.WALL_MAX_THIN or sz.z < NavWalls.WALL_MAX_THIN)
	a.is_true(not old_keeps, "INJ old AABB filter drops diagonal wall (both horiz dims >= 1.0)")

	# 一条横穿该斜墙的线段：(0,0,-3) -> (0,0,3)，在原点处与斜墙正中相交
	var p1: Vector3 = Vector3(0, 0, -3)
	var p2: Vector3 = Vector3(0, 0, 3)
	var hit_obb: bool = NavObb.seg_pierces(p1, p2, obb_walls[0])
	a.is_true(hit_obb, "INJ OBB criterion CATCHES injected wall-piercing edge")
	var hit_aabb: bool = NavWalls.seg_pierces_wall(p1, p2, wall_aabb)
	a.is_true(not old_keeps and not (hit_aabb and old_keeps),
			"INJ old AABB criterion cannot catch it (wall filtered out before intersection test)")

	# 反向控制组 1：明显不相交的线段，不能被误报（防"判据太松"）
	var q1: Vector3 = Vector3(-4, 0, 4)
	var q2: Vector3 = Vector3(4, 0, 4)
	a.is_true(not NavObb.seg_pierces(q1, q2, obb_walls[0]),
			"INJ negative control 1: clear edge not reported")

	# 反向控制组 2：与墙平行、偏在同一侧（垂直偏移 0.707m > 半厚 0.15m）的边，不算穿透。
	# 这正对应"导航沿墙走"的真实形态——若这条被判穿透，说明判据会把正常贴墙当穿墙。
	var off: Vector3 = Vector3(-0.5, 0, 0.5)
	var s1: Vector3 = Vector3(-5, 0, -5) + off
	var s2: Vector3 = Vector3(5, 0, 5) + off
	a.is_true(not NavObb.seg_pierces(s1, s2, obb_walls[0]),
			"INJ negative control 2: parallel same-side edge not reported")

	# 反向控制组 3：在墙"轴线延长线"之外相交的边不算穿透（长度维度必须真的夹住）。
	# 这条防的是"把墙当无限长直线"的经典实现错误。
	var c1: Vector3 = Vector3(6, 0, 8)
	var c2: Vector3 = Vector3(8, 0, 6)
	a.is_true(not NavObb.seg_pierces(c1, c2, obb_walls[0]),
			"INJ negative control 3: crossing beyond wall ends not reported")
	print("[QA-OBB-INJ] diagonal_wall kept_by_obb=%s kept_by_aabb=%s pierce_obb=%s pierce_aabb=%s" % [
		obb_walls.size(), old_keeps, hit_obb, hit_aabb])

## ---- METRO：artifact 导航 + 旧 carved 导航，同墙集同判据 ---------------------
func _run_metro() -> void:
	RunState.selected_map = RunState.MAP_METRO
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "METRO RaidLevel.tscn loadable")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	for i in 12:
		await get_tree().process_frame
	var map: Node = inst.get("_rooms")
	a.not_null(map, "METRO _rooms built")
	if map == null:
		inst.queue_free()
		return
	var adapter = MapProbeAdapter.new(map)
	if not map.has_method("artifact_walls"):
		print("[QA-OBB] METRO SKIP interface_absent (contract v2.1 not landed)")
		inst.queue_free()
		return
	a.is_true(bool(map.call("using_artifact_nav")), "METRO using_artifact_nav==true")
	var segs: Array = map.call("artifact_walls")
	var obb_walls: Array[Dictionary] = NavObb.collect(segs)
	var aabb_walls: Array[AABB] = NavWalls.collect_walls(adapter)
	a.ok(obb_walls.size() > aabb_walls.size(),
			"METRO OBB wall set larger than AABB set (diagonals recovered) %d > %d" % [
				obb_walls.size(), aabb_walls.size()])

	# INV-08(OBB)：artifact 导航边穿墙（硬门；team-lead 要求严格 0）
	var nm: NavigationMesh = adapter.navmesh()
	var verts: int = nm.get_vertices().size() if nm != null else 0
	var res: Dictionary = NavObb.count_nav_edges(nm, obb_walls, 6, true)
	var cross: int = int(res["count"])
	var ratio: float = (float(cross) / float(maxi(verts, 1))) * 100.0
	a.eq(cross, 0, "METRO INV-08(OBB) nav_edges_crossing_wall==0 (%d/%d, %.2f%%, edge_y=[%.2f,%.2f], endpoint_gap_min=%.2f)" % [
		cross, verts, ratio, float(res["y_min"]), float(res["y_max"]), float(res["gap_min"])])
	for s in res["samples"]:
		print("[QA-OBB-EDGE] METRO %s" % s)

	# INV-06(OBB)：BFS 实际路径穿墙（硬门）
	var path_pts: Array[Vector3] = NavWalls.bfs_path_points(adapter)
	a.ok(path_pts.size() > 0, "METRO BFS path points non-empty (%d)" % path_pts.size())
	var cross_path: int = NavObb.count_path_segments(path_pts, obb_walls)
	a.eq(cross_path, 0, "METRO INV-06(OBB) path_segments_crossing_wall==0 (%d segs)" % cross_path)

	# 路径离墙最小间隙：改算到有向墙段的真实距离（旧 AABB 口径并列打印，供对照）
	var gap_obb: float = 1e18
	var gap_aabb: float = 1e18
	for p in path_pts:
		var g1: float = NavObb.min_gap(p, obb_walls)
		if g1 >= 0.0:
			gap_obb = minf(gap_obb, g1)
		var g2: float = NavWalls.min_gap_xz(p, aabb_walls)
		if g2 >= 0.0:
			gap_aabb = minf(gap_aabb, g2)
	if gap_obb > 1e17:
		gap_obb = -1.0
	if gap_aabb > 1e17:
		gap_aabb = -1.0
	print("[QA-OBB-GAP] METRO min_gap obb=%.3fm aabb=%.3fm (path_pts=%d)" % [
		gap_obb, gap_aabb, path_pts.size()])

	# 包含性检查（防"新判据更松"）：旧 AABB 抓到的每条边，OBB 必须也抓到
	var aabb_hits: Array = NavObb.aabb_piercing_edges(nm, aabb_walls)
	var missed: int = 0
	for e in aabb_hits:
		var ea: Vector3 = e["a"]
		var eb: Vector3 = e["b"]
		var caught: bool = false
		for w in obb_walls:
			if NavObb.seg_pierces(ea, eb, w):
				caught = true
				break
		if not caught:
			missed += 1
	a.eq(missed, 0, "METRO containment: every AABB-piercing edge also pierces OBB (%d/%d missed)" % [
		missed, aabb_hits.size()])

	# A/B：同一墙集、同一 OBB 判据，旧 carved 导航必须仍暴露真实缺陷（不得变 0）
	var old_nm: NavigationMesh = load(OLD_CARVED_NAV) as NavigationMesh
	a.not_null(old_nm, "METRO old carved nav loadable")
	var old_cross: int = -1
	var old_verts: int = 0
	if old_nm != null:
		old_verts = old_nm.get_vertices().size()
		old_cross = int(NavObb.count_nav_edges(old_nm, obb_walls, 0).get("count", -1))
		a.ok(old_cross > 0, "METRO old carved nav still caught under OBB criterion (%d/%d)" % [
			old_cross, old_verts])
	print("[QA-OBB-AB] METRO obb: artifact_nav=%d/%d | old_carved_nav=%d/%d | walls_obb=%d walls_aabb=%d obb_minus_aabb=%d" % [
		cross, verts, old_cross, old_verts, obb_walls.size(), aabb_walls.size(),
		obb_walls.size() - aabb_walls.size()])

	inst.queue_free()

## ---- PROC：旧 RoomGenerator 导航没有 artifact 墙段，显式 SKIP 并说明原因 ------
func _run_proc() -> void:
	RunState.selected_map = RunState.MAP_PROCEDURAL
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "PROC RaidLevel.tscn loadable")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	for i in 12:
		await get_tree().process_frame
	var map: Node = inst.get("_rooms")
	a.not_null(map, "PROC _rooms built")
	if map != null:
		var adapter = MapProbeAdapter.new(map)
		var has_segments: bool = map.has_method("artifact_walls") \
				and (map.call("using_artifact_nav") as bool)
		# PROC 墙段来源不是 artifact（RoomGenerator 自己生成碰撞），OBB 判据没有墙段可读。
		# 这一条是"能力缺失"而不是"通过"：如实打印，不做假绿。
		print("[QA-OBB] PROC SKIP obb_walls_unavailable (artifact_walls_usable=%s) - PROC collision comes from RoomGenerator, there are no wall segments to read" % has_segments)
		var path_pts: Array[Vector3] = NavWalls.bfs_path_points(adapter)
		a.ok(path_pts.size() > 0, "PROC BFS path points non-empty (%d)" % path_pts.size())
		var aabb_walls: Array[AABB] = NavWalls.collect_walls(adapter)
		var cross_path: int = NavWalls.count_path_segments_crossing_wall(path_pts, aabb_walls)
		a.eq(cross_path, 0, "PROC INV-06(AABB fallback) path_segments_crossing_wall==0 (%d segs)" % cross_path)
	inst.queue_free()
