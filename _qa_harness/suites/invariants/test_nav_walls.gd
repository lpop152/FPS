extends "res://_qa_harness/qa/QATestCase.gd"
## 导航层不变量套件：INV-06 路径不穿墙 / INV-08 导航与墙一致。
## Stage 3 切导航(artifact)的验收门。
## 实测前提：MetroMap.USE_ARTIFACT_NAV 取值随代码演进而变，故运行时打印该 flag，
## 让每次结果自带"跑的是 artifact 导航还是旧 carved 导航"的标注（避免误读基线）。
## 路径离墙最小间隙仅观测报告，不设硬阈值。

const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")
const NavWalls = preload("res://_qa_harness/qa/nav_walls.gd")

const SEED: int = 20261214
## 旧 carved 导航（Stage 3 之前使用），仅供 A/B 对照观测。
const OLD_CARVED_NAV: String = "res://maps/PixelDriftMetro/metro_nav_carved.tres"
## Stage 4 探针接口契约 v2.1 的产物（L2 离线路径直接读它，不建图）。
const ARTIFACT_PATH: String = "res://maps/PixelDriftMetro/metro_artifact.tres"
## 钉死的基线 key = "<bake_algo_version>@<importer_signature>"。
## 契约 v2.1 §4：key 不等即 FAIL，不是 WARN——重烘后必须有人显式改这一行才能变绿。
## 理由：今天那个 "0/1558 覆盖" 的假 PASS 本质是"数字在变、门在绿、没人知道基线换了"。
## P0 重烘后（1.1.1）：反向地板修补把出生三角补回 walkable（7727→8962 三角），
## nav_verts 9916→11444、nav_polygons 14778→18788；walls 3621 逐项未动（walls_hash 未变）。
## Stage 5 多层导航重烘（1.2.0，2026-12-17）：nav 从单层压平改为多层网（40995v/24746p）；
## signature 把烘焙期 _nav_cells（nav 多边形数）一起哈希 -> 每次重烘 key 都可能变；本行按 tres 现场重算重钉。
const PINNED_BASELINE_KEY: String = "1.2.0@398f55cd84bbc2e4"

func run() -> void:
	suite_name = "invariants/nav_walls"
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
	var flag: String = "n/a"
	var cmap: Variant = load("res://scripts/MetroMap.gd")
	if cmap != null:
		flag = str(cmap.get("USE_ARTIFACT_NAV"))
	print("[QA-NAV-FLAG] %s USE_ARTIFACT_NAV=%s" % [label, flag])
	# 在线接口可用性（契约 v2.1）：flag=true 却读不到 artifact 来源 -> 明确 SKIP 而不是当成"0 堵墙"。
	if rooms.has_method("using_artifact_nav"):
		var using: bool = bool(rooms.call("using_artifact_nav"))
		var src: String = str(rooms.call("wall_source")) if rooms.has_method("wall_source") else "n/a"
		print("[QA-NAV-SRC] %s using_artifact_nav=%s wall_source=%s" % [label, using, src])
		if map_id == RunState.MAP_METRO:
			a.is_true(using, label + " using_artifact_nav==true (wall_source=" + src + ")")
	else:
		print("[QA-NAV-SRC] %s interface_absent (contract v2.1 not landed)" % label)
	if map_id == RunState.MAP_METRO:
		await _assert_probe_interface(rooms, label)
	var walls: Array[AABB] = NavWalls.collect_walls(adapter)
	print("[QA-NAV-SEL] %s wall_selector=%s" % [label, NavWalls.wall_selector(adapter)])
	a.ok(walls.size() > 0, label + " wall AABBs collected (%d)" % walls.size())

	# INV-06：BFS 路径线段穿墙数 == 0（线段-AABB 相交判据，贴边/端点接触不算）
	var path_pts: Array[Vector3] = NavWalls.bfs_path_points(adapter)
	a.ok(path_pts.size() > 0, label + " BFS path points non-empty (%d)" % path_pts.size())
	var cross_path: int = NavWalls.count_path_segments_crossing_wall(path_pts, walls)
	a.eq(cross_path, 0, label + " INV-06 path_segments_crossing_wall==0 (%d segs, pts=%d)" % [
		cross_path, path_pts.size()])

	# INV-08：navmesh 多边形边穿墙数 == 0（导航与墙一致；边-AABB 相交判据，严格硬断言）。
	# 诊断数据：越界边样本见 QA-NAV-EDGE；这些边是否在 BFS 路径上由 INV-06 单独硬门覆盖。
	var nav_verts: int = _nav_vert_count(adapter)
	var edge_res: Dictionary = NavWalls.count_nav_edges_crossing_wall(adapter, walls, 6)
	var cross_edges: int = int(edge_res["count"])
	var ey_lo: float = float(edge_res.get("y_min", 0.0))
	var ey_hi: float = float(edge_res.get("y_max", 0.0))
	var egap: float = float(edge_res.get("gap_min", -1.0))
	var edge_ratio: float = (float(cross_edges) / float(maxi(nav_verts, 1))) * 100.0
	a.ok(cross_edges >= 0, label + " nav mesh available")
	if map_id == RunState.MAP_METRO:
		# INV-08 是 Stage 3 artifact 导航的验收门，仅对地铁(artifact nav)硬断言。
		a.eq(cross_edges, 0, label + " INV-08 nav_edges_crossing_wall==0 (%d/%d edges, %.2f%%, edge_y=[%.2f,%.2f], edge_endpoint_gap_min=%.2f)" % [
			cross_edges, nav_verts, edge_ratio, ey_lo, ey_hi, egap])
		for s in edge_res["samples"]:
			print("[QA-NAV-EDGE] %s %s" % [label, s])
	else:
		# 程序图用 RoomGenerator 旧导航（非 carved），导航面覆盖含墙地板、边天然贴隔墙，
		# 不属 Stage 3 artifact 验收范围。记录数字不门（判据适用范围，非放宽阈值）。
		print("[QA-NAV-INV08] %s SKIP (non-artifact nav) nav_edges_crossing_wall=%d/%d (%.2f%%) edge_y=[%.2f,%.2f] endpoint_gap_min=%.2f" % [
			label, cross_edges, nav_verts, edge_ratio, ey_lo, ey_hi, egap])

	# A/B 对照（仅观测，不门）：同墙集、同判据下，旧 carved 导航的边穿墙数。
	# 目的：区分"Stage 3 导航切换引入的问题"与"烘焙算法固有精度"，避免只报一个孤立数字。
	if map_id == RunState.MAP_METRO:
		var old_nm: NavigationMesh = load(OLD_CARVED_NAV) as NavigationMesh
		if old_nm != null:
			var ab: Dictionary = NavWalls.count_mesh_edges_crossing_wall(old_nm, walls, 0)
			var ab_verts: int = old_nm.get_vertices().size()
			var ab_ratio: float = (float(int(ab["count"])) / float(maxi(ab_verts, 1))) * 100.0
			print("[QA-NAV-AB] METRO artifact_nav=%d/%d (%.2f%%) | old_carved_nav=%d/%d (%.2f%%) [same walls=%d, same criterion]" % [
				cross_edges, nav_verts, edge_ratio, int(ab["count"]), ab_verts, ab_ratio, walls.size()])

	# 影响面观测：穿透边中点离"实际 spawn->extract 路线"最近有多远。
	# INV-06 已硬门证明路线本身 0 穿墙；这里回答"那 887 条边到底在不在会被走到的区域"。
	if map_id == RunState.MAP_METRO and path_pts.size() > 0:
		var mids: PackedVector3Array = edge_res.get("mids", PackedVector3Array())
		var near: float = 1e18
		var far: float = -1.0
		var within5: int = 0
		for m in mids:
			var best: float = 1e18
			for p in path_pts:
				var d: float = Vector2(m.x - p.x, m.z - p.z).length()
				if d < best:
					best = d
			near = minf(near, best)
			far = maxf(far, best)
			if best <= 5.0:
				within5 += 1
		if mids.is_empty():
			near = -1.0
			far = -1.0
		print("[QA-NAV-PROX] METRO crossing_edges=%d nearest_to_route=%.2fm farthest=%.2fm within5m=%d (edge instances, shared edges counted twice)" % [
			mids.size(), near, far, within5])

	# 路径离墙最小间隙：仅观测报告，不设阈值（膨胀是否致贴墙看这个数字）
	var min_gap: float = 1e18
	for p in path_pts:
		var g: float = NavWalls.min_gap_xz(p, walls)
		if g >= 0.0:
			min_gap = minf(min_gap, g)
	if min_gap > 1e17:
		min_gap = -1.0
	# 墙体 AABB 的 y 跨度（诊断"判据是否因 y 不重叠而空过"）：若墙的 y 段完全不覆盖
	# 站在导航面上的人形占位体（0.1~1.8m），穿透判据会恒 false -> 假 PASS。这里暴露出来。
	var w_lo: float = 1e18
	var w_hi: float = -1e18
	var cover: int = 0
	var py: float = path_pts[0].y if path_pts.size() > 0 else 0.0
	for box in walls:
		w_lo = minf(w_lo, box.position.y)
		w_hi = maxf(w_hi, box.position.y + box.size.y)
		if NavWalls.blocks_at_y(py, box):
			cover += 1
	if walls.is_empty():
		w_lo = 0.0
		w_hi = 0.0
	print("[QA-NAV-YDBG] %s path_y=%.3f wall_y=[%.3f,%.3f] walls_blocking_agent=%d/%d" % [
		label, py, w_lo, w_hi, cover, walls.size()])
	print("[QA-NAV-DET] %s walls=%d path_pts=%d cross_path_segs=%d nav_verts=%d cross_edges=%d min_gap=%.3fm" % [
		label, walls.size(), path_pts.size(), cross_path, nav_verts, cross_edges, min_gap])

	inst.queue_free()

func _nav_vert_count(adapter) -> int:
	var nm: NavigationMesh = adapter.navmesh()
	return nm.get_vertices().size() if nm != null else 0

## 探针接口一致性（契约 v2.1 §3 三层校验里属于探针侧的 L0/L2/L3）。
## 能力探测：接口未落地时只打印 SKIP，不红、不门——红只可能来自真实不一致。
## L1（derive(segments)==spec）由烘焙侧负责，不在这里。
func _assert_probe_interface(map, label: String) -> void:
	var art: Resource = load(ARTIFACT_PATH) if ResourceLoader.exists(ARTIFACT_PATH) else null
	a.not_null(art, label + " artifact loadable")
	if art == null:
		return
	if not art.has_method("wall_bodies_spec") or not map.has_method("wall_bodies_spec"):
		print("[QA-NAV-L23] %s SKIP interface_absent (contract v2.1 not landed)" % label)
		return

	# L0 基线钉签：硬断言。重烘后必须有人显式改 PINNED_BASELINE_KEY 才能变绿。
	var key: String = str(art.call("baseline_key"))
	a.eq(key, PINNED_BASELINE_KEY, label + " L0 baseline_key pinned")

	# wall_thickness 持久化一致性：等于默认值时 ResourceSaver 会省略该行，
	# 运行时静默回到默认值。字段与 stats 对不上 = "产物没存真值、只是碰巧相等"。
	var th_field: float = float(art.get("wall_thickness"))
	var stats: Variant = art.get("stats")
	var th_stat: float = float(stats.get("wall_thickness", -1.0)) if stats is Dictionary else -1.0
	a.near(th_field, th_stat, 1e-6, label + " wall_thickness field==stats")

	# L2 离线 wall_segments() == 在线 artifact_walls()（逐 index，逐字段）
	var off: Array = art.call("wall_segments")
	var on: Array = map.call("artifact_walls")
	a.eq(on.size(), off.size(), label + " L2 offline==online size")
	var bad2: int = 0
	for i in mini(off.size(), on.size()):
		var x: Dictionary = off[i]
		var y: Dictionary = on[i]
		var ok2: bool = (x["a"] as Vector3).is_equal_approx(y["a"]) \
				and (x["b"] as Vector3).is_equal_approx(y["b"]) \
				and is_equal_approx(float(x["bottom"]), float(y["bottom"])) \
				and is_equal_approx(float(x["top"]), float(y["top"])) \
				and is_equal_approx(float(x["thickness"]), float(y["thickness"]))
		if not ok2:
			bad2 += 1
	a.eq(bad2, 0, label + " L2 offline==online per-index mismatches==0 (%d/%d)" % [bad2, off.size()])

	# L3 在线 spec == 容器里的真实 StaticBody（按 index，yaw 用最短弧比较）
	var spec: Array = map.call("wall_bodies_spec")
	var actual: Array = NavWalls.wall_body_specs_from_scene(map)
	a.eq(actual.size(), spec.size(), label + " L3 spec==scene bodies size")
	var bad3: int = 0
	var first_bad: String = ""
	for i in mini(spec.size(), actual.size()):
		var s: Dictionary = spec[i]
		var b: Dictionary = actual[i]
		var ok3: bool = (s["pos"] as Vector3).is_equal_approx(b["pos"]) \
				and (s["size"] as Vector3).is_equal_approx(b["size"]) \
				and NavWalls.yaw_equal(float(s["yaw"]), float(b["yaw"])) \
				and String(b["name"]) == "Wall%d" % i
		if not ok3:
			bad3 += 1
			if first_bad == "":
				first_bad = "i=%d name=%s spec=(pos=%s yaw=%.6f size=%s) body=(pos=%s yaw=%.6f size=%s)" % [
					i, str(b["name"]), str(s["pos"]), float(s["yaw"]), str(s["size"]),
					str(b["pos"]), float(b["yaw"]), str(b["size"])]
	a.eq(bad3, 0, label + " L3 spec==scene bodies mismatches==0 (%d/%d) %s" % [bad3, spec.size(), first_bad])
	print("[QA-NAV-L23] %s key=%s segments=%d spec=%d bodies=%d bad_l2=%d bad_l3=%d" % [
		label, key, off.size(), spec.size(), actual.size(), bad2, bad3])
