extends "res://_qa_harness/qa/QATestCase.gd"
## 多层导航门禁（Stage 5）：地铁大厅「单层压平」缺陷的结构性回归门。
##
## 需求：地铁图大厅存在分层（ground y≈-0.25 / 二层 y≈1.99~2.61），旧 artifact 的
## nav_mesh 把 11444 个顶点全部压到 y=-0.2525（单层），AI 在二层无法行走/残废。
## 工程组将改 MapImporter._bake_navigation（多层网）+ MetroMap（按层吸附 + 恢复 11 条二层驻点）
## 并重烘 metro_artifact.tres。本门禁**只从 artifact 数据 + 运行时 NavigationServer3D 取证**，
## 不读工程组自述/stats 结论；判据与实现路线（手搓多层栅格 or Recast）无关。
##
## 判据（终版口径 2026-12-17，含修订 1/2 与工程落盘后重定的 c1/c4c/c4d/c5）：
##   c1 支撑    每个 nav 顶点存在 walkable 三角：水平投影距离 <= 0.10m 且该三角平面高差 <= 0.10m；
##              （终版）同一 XZ 叠多层时取所有「覆盖三角」的 min|dy|（不是最近 xz 先命中）；违规 0；
##              另打 min|dy| 直方图与 worst_dy 现场读数。
##   c2 分层    （修订 2）nav 顶点按粗带分桶：ground y∈[-0.45,0.50] >= 600、upper y∈[1.50,3.00] >= 300
##              （面积依据见 MIN_GROUND_VERTS / MIN_UPPER_VERTS 注释），另打 0.25m 细直方图进日志。
##   c3 防穿墙  nav 顶点 + 每条 polygon 边的中点，在自身 y 上不得落在任一 OBB 墙体内
##              （同源 nav_obb 判据；blocks_at_y 语义 -> 墙顶上方不算穿墙）；违规 0。
##   c4a 地面连通回归：spawn -> extract 的 map_get_path 存在、全点 y 落在 GROUND_BAND [-0.45,0.50]、
##              路径长度 <= 1.25 x BASELINE_LEN（旧产物实测基线，写死在此）。
##   c4b 禁止跳层：spawn -> 大厅上层点（walkable 上 y≈1.986 的点）不得「假到达上层」
##              （终点 y∈UPPER_BAND 且水平距目标 <=5m -> FAIL），且返回路径任意相邻点 |dy| <= 0.48；
##              （修订 1）允许结局只有：空路径 OR 终点 y∈GROUND_BAND（不看 hdist）。
##   c4c 台阶链  （终局）STAIR_CHAINS（连通链，当前空表 -> 不断言）；STAIR_CHAINS_DISCONNECTED
##              记录表（东南楼梯 ground(66.5,0.22,-103.8) <-> deck(77.3,2.05,-103.8) 双向）：
##              任意返回路径相邻 |dy| <= 0.48（硬）、不得到达上层（终点 y>=1.50 且 end_hdist<=1.0
##              -> 假到达 FAIL）；允许空路径或中途停点。另从 walkable 现场量 0.5m 台阶剖面写日志。
##   c4d 同层连通：（终版）不依赖驻点对。y>=1.50 的 nav 多边形按共享顶点并查集聚分量，取多边形数
##              最多的分量，在其 nav 顶点里取水平最远两点 a/b：map_get_path(a->b) 存在、点数>=2、
##              到达（end_hdist<=2.0 且 end_y 差<=0.45）、全程 y>=1.50（不落回地面）、相邻 |dy|<=0.48。
##   c5 敌人驻点（修订 1 + 终版）：enemy_spawns 地面 17 条 y∈GROUND_BAND、上层 11 条 y∈UPPER_BAND 且
##              |y - 其 XZ 处 walkable 支撑面高| <= 0.35，总 28；上层两两水平间距 >= 1.8m；全部过
##              ±1m 9x9 锚点网格（同 floor_anchors 口径）、锚点列射线 |hit.y - p.y| <= 2.5m、不在 OBB 墙内。
##   c6 无退化：nav_verts >= 90% x 旧值(11444)=10299，nav_polygons > 0；建图耗时报告(>2500ms 标警不判红)。
##   c7 重钉：baseline_key() == bake_algo_version@importer_signature（现场重算），且 nav_walls /
##              nav_walls_obb 的 PINNED_BASELINE_KEY 与其一致（重烘后忘改钉签 -> 这里红）。
##
## 输出行前缀：[QA-NAV-LAYER]（汇总/判据行）与 [QA-NAV-LAYER-S]（样本/诊断）。
## 所有输出字符串保持 ASCII（PowerShell 5.1 GBK 坑）。

const NavObb = preload("res://_qa_harness/qa/nav_obb.gd")
const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")

const ARTIFACT_PATH: String = "res://maps/PixelDriftMetro/metro_artifact.tres"
const SEED: int = 20261214

## c1/c3 容差（team-lead 口径）
const SUPPORT_XZ_TOL: float = 0.10
const SUPPORT_TOL: float = 0.10
const WALL_TOL: float = 0.05         # 与 nav_obb.WALL_TOLERANCE 同值：贴边/端点接触不算穿

## c2 保守下限（面积依据见上；分桶按 GROUND_BAND/UPPER_BAND 粗带，另打 0.25m 直方图）
const MIN_GROUND_VERTS: int = 600
const MIN_UPPER_VERTS: int = 300

## c2/c4/c5 高度带（team-lead 2026-12-16 修订 1/2）：新多层网把每个 nav 顶点 y 贴到 walkable
## 真实面高（地面层本身横跨 -0.25~0.4；旧 nav 的 -0.2525 是压到 min(height_layers) 的系统偏移），
## 所以不再用 -0.2525±0.15 或 height_layers 聚类中心±0.10 当容差参考，改粗带：
const GROUND_BAND_LO: float = -0.45
const GROUND_BAND_HI: float = 0.50
const UPPER_BAND_LO: float = 1.50
const UPPER_BAND_HI: float = 3.00

## c4 路径判据
const GROUND_Y: float = -0.2525        # 仅作旧基线记录/日志标注，不再当判据
const STEP_MAX_DY: float = 0.48        # step_height 0.42 + 0.06 容差
## c4a 旧产物（1.1.1@b21d520a2e24e00c）上实测 spawn->extract 的 map_get_path 长度（2026-12-16
## 定向红基线读数：pts=293 len=305.73 max_dy=0.000 y_outside=0 end_hdist=3.13），写死为基线；
## 新产物要求 <= 1.25 x 305.73 = 382.16。
const BASELINE_LEN: float = 305.73
const LEN_SLACK: float = 1.25
## c4b 上层目标：(-100, *, -17.5) 附近的 1.986 层 walkable 点
const UPPER_TARGET_XZ: Vector2 = Vector2(-100.0, -17.5)
const UPPER_TARGET_LAYER: float = 1.986
const UPPER_TARGET_LAYER_TOL: float = 0.15
const ARRIVE_HDIST: float = 5.0
const ARRIVE_YDY: float = 0.45
## c4c 台阶链（终局 2026-12-17）：几何上大厅上层对地面仅 mantle 可达，无 <=0.42 台阶链。
##   STAIR_CHAINS = 连通链端点（当前空表；若后续工程补通并转来端点则填这里，断言双向连通）；
##   STAIR_CHAINS_DISCONNECTED = 实测不连通记录表（形状：
##     {"name": String, "ground_xz": Vector2, "ground_y": float, "upper_xz": Vector2, "upper_y": float}）。
##   不连通链的硬断言只有两条：任意返回路径相邻 |dy| <= 0.48；不得到达上层（终点 y >= 1.50 且
##   end_hdist <= 1.0 即假到达 FAIL）。允许空路径或停在半途。端点 xz 不直接信任，本测试在 walkable
##   上各自找最近有支撑点核对。
const STAIR_CHAINS: Array[Dictionary] = []
const STAIR_CHAINS_DISCONNECTED: Array[Dictionary] = [
	{"name": "southeast_stair_to_deck", "ground_xz": Vector2(66.5, -103.8), "ground_y": 0.22, "upper_xz": Vector2(77.3, -103.8), "upper_y": 2.05},
]
const STAIR_ARRIVE_HDIST: float = 1.0
const STAIR_PROFILE_STEP: float = 0.5
const STAIR_PROFILE_XZ_TOL: float = 0.15
## c5 上层驻点最小两两水平间距（防再挤成一排）
const UPPER_POST_MIN_SEP: float = 1.8

## c5 驻点
const POST_GROUND_N: int = 17
const POST_UPPER_N: int = 11
const POST_TOTAL_N: int = 28
const POST_SUPPORT_TOL: float = 0.35   # 上层驻点 y 与其 XZ 处 walkable 支撑面高差上限
const POST_SUPPORT_XZ: float = 0.25    # 找支撑面时允许的水平偏差
const GRID_HALF_ENEMY: float = 1.0
const GRID_STEP: float = 0.25
const RAY_UP: float = 1.0
const RAY_DEPTH: float = 30.0
const MAX_ANCHOR_DROP: float = 2.5

## c6
const OLD_NAV_VERTS: int = 11444
const MIN_NAV_VERTS: int = 10299        # int(11444 * 0.9)
const BUILD_WARN_MS: int = 2500

## 支撑扫描的 xz 网格（m）
const CELL: float = 4.0

func run() -> void:
	suite_name = "invariants/nav_layers"
	var art: Resource = load(ARTIFACT_PATH) if ResourceLoader.exists(ARTIFACT_PATH) else null
	a.not_null(art, "artifact loadable: " + ARTIFACT_PATH)
	if art == null:
		return
	var walk: PackedVector3Array = art.get("walkable") as PackedVector3Array
	var nm: NavigationMesh = art.get("nav_mesh") as NavigationMesh
	var layers: Array = art.get("height_layers") if art.get("height_layers") != null else []
	var bake_v: String = str(art.get("bake_algo_version"))
	var sig: String = str(art.get("importer_signature"))
	var art_key: String = str(art.call("baseline_key")) if art.has_method("baseline_key") else "n/a"
	a.not_null(nm, "artifact nav_mesh present")
	a.ok(walk.size() >= 3 and walk.size() % 3 == 0, "artifact walkable tris valid (%d verts)" % walk.size())
	a.ok(layers.size() >= 2, "artifact height_layers present (%d)" % layers.size())
	if nm == null or walk.size() < 3:
		return
	var verts: PackedVector3Array = nm.get_vertices()
	var poly_n: int = nm.get_polygon_count()
	var segs: Array = art.call("wall_segments") if art.has_method("wall_segments") else (art.get("walls") as Array)
	var obb_walls: Array[Dictionary] = NavObb.collect(segs)
	print("[QA-NAV-LAYER] artifact key=%s bake=%s sig=%s | walkable_tris=%d walls_obb=%d | nav_verts=%d nav_polys=%d layers=%d" % [
		art_key, bake_v, sig, int(walk.size() / 3), obb_walls.size(), verts.size(), poly_n, layers.size()])

	# ---------------- c1 支撑 ----------------
	var c1: Dictionary = _c1_support(walk, verts)
	print("[QA-NAV-LAYER] c1 support: nav_verts=%d unsupported=%d (no_cover=%d dy_bad=%d) worst_dy=%.4f worst_at=%s" % [
		verts.size(), int(c1["unsupported"]), int(c1["no_cover"]), int(c1["dy_bad"]), float(c1["worst_dy"]), str(c1["worst_at"])])
	print("[QA-NAV-LAYER] c1 min_dy hist: %s" % str(c1["hist_txt"]))
	for s in c1["samples"]:
		print("[QA-NAV-LAYER-S] c1 sample %s" % str(s))
	a.eq(int(c1["unsupported"]), 0, "c1 nav vertices supported: exists walkable tri within %.2fm xz with plane |dy| <= %.2fm (unsupported=%d/%d, worst_dy=%.4f at %s)" % [
		SUPPORT_XZ_TOL, SUPPORT_TOL, int(c1["unsupported"]), verts.size(), float(c1["worst_dy"]), str(c1["worst_at"])])

	# ---------------- c2 多高度层覆盖（粗带 + 0.25m 直方图） ----------------
	var c2: Dictionary = _c2_bands(walk, verts)
	print("[QA-NAV-LAYER] c2 bands: ground[%.2f,%.2f]=%d mid(%.2f,%.2f)=%d upper[%.2f,%.2f]=%d outside=%d | ground_area=%.1fm2 upper_area=%.1fm2 | ground_verts=%d(>=%d) upper_verts=%d(>=%d)" % [
		GROUND_BAND_LO, GROUND_BAND_HI, int(c2["ground_n"]), GROUND_BAND_HI, UPPER_BAND_LO, int(c2["mid_n"]),
		UPPER_BAND_LO, UPPER_BAND_HI, int(c2["upper_n"]), int(c2["out_n"]),
		float(c2["ground_area"]), float(c2["upper_area"]),
		int(c2["ground_n"]), MIN_GROUND_VERTS, int(c2["upper_n"]), MIN_UPPER_VERTS])
	print("[QA-NAV-LAYER] c2 hist_0.25m: %s" % str(c2["hist_txt"]))
	a.ok(int(c2["ground_n"]) >= MIN_GROUND_VERTS, "c2 ground-band nav verts (y in [%.2f,%.2f]) >= %d (actual=%d, ground_area=%.1f m2)" % [
		GROUND_BAND_LO, GROUND_BAND_HI, MIN_GROUND_VERTS, int(c2["ground_n"]), float(c2["ground_area"])])
	a.ok(int(c2["upper_n"]) >= MIN_UPPER_VERTS, "c2 upper-band nav verts (y in [%.2f,%.2f]) >= %d (actual=%d, upper_area=%.1f m2)" % [
		UPPER_BAND_LO, UPPER_BAND_HI, MIN_UPPER_VERTS, int(c2["upper_n"]), float(c2["upper_area"])])

	# ---------------- c3 按层防穿墙 ----------------
	var c3: Dictionary = _c3_walls(nm, verts, obb_walls)
	print("[QA-NAV-LAYER] c3 walls: verts_in_wall=%d/%d edges_mid_in_wall=%d (walls_obb=%d)" % [
		int(c3["vbad"]), verts.size(), int(c3["mbad"]), obb_walls.size()])
	for s in c3["samples"]:
		print("[QA-NAV-LAYER-S] c3 sample %s" % str(s))
	a.eq(int(c3["vbad"]), 0, "c3 nav vertices not inside OBB wall at own y (bad=%d/%d, walls_obb=%d)" % [
		int(c3["vbad"]), verts.size(), obb_walls.size()])
	a.eq(int(c3["mbad"]), 0, "c3 nav polygon edge midpoints not inside OBB wall at own y (bad=%d)" % int(c3["mbad"]))

	# ---------------- c6 无退化 ----------------
	a.ok(verts.size() >= MIN_NAV_VERTS, "c6 nav_verts >= 90%% of old %d = %d (actual=%d)" % [
		OLD_NAV_VERTS, MIN_NAV_VERTS, verts.size()])
	a.ok(poly_n > 0, "c6 nav_polygons > 0 (actual=%d)" % poly_n)

	# ---------------- c7 重钉基线 ----------------
	var recomputed: String = "%s@%s" % [bake_v, sig]
	a.eq(art_key, recomputed, "c7 baseline_key() equals freshly recomputed bake_algo_version@importer_signature (%s)" % recomputed)
	for pin_path: String in ["res://_qa_harness/suites/invariants/test_nav_walls.gd", "res://_qa_harness/suites/invariants/test_nav_walls_obb.gd"]:
		var pscript: Script = load(pin_path)
		var cm: Dictionary = pscript.get_script_constant_map() if pscript != null else {}
		var pinned: String = str(cm.get("PINNED_BASELINE_KEY", "<missing>"))
		a.eq(pinned, recomputed, "c7 PINNED_BASELINE_KEY re-pinned in %s (pinned=%s recomputed=%s)" % [
			pin_path.get_file(), pinned, recomputed])

	# ---------------- 运行时（c4 路径 + c5 驻点） ----------------
	var rs: Dictionary = await _runtime(art, obb_walls, layers)
	if not rs.is_empty():
		print("[QA-NAV-LAYER] SUMMARY key=%s | c1_unsupported=%d c1_worst_dy=%.4f c2_ground=%d c2_mid=%d c2_upper=%d c3_vbad=%d c3_mbad=%d | c4a_pts=%d c4a_len=%.2f c4a_youtside=%d c4b_jumps=%d c4b_arrived_upper=%s c4b_allowed=%s | c4c_disc=%d c4c_jump_bad=%d c4c_arrive_bad=%d | c4d_comp=%d c4d_polys=%d c4d_pts=%d c4d_sep=%.2f c4d_low=%d c4d_arrive=%s | c5_tot=%d g=%d u=%d min_sep=%.2f grid_miss=%d/%d | c6_nav_verts=%d nav_polys=%d build_ms=%d" % [
			art_key, int(c1["unsupported"]), float(c1["worst_dy"]), int(c2["ground_n"]), int(c2["mid_n"]), int(c2["upper_n"]),
			int(c3["vbad"]), int(c3["mbad"]),
			int(rs["p4a_pts"]), float(rs["p4a_len"]), int(rs["p4a_youtside"]),
			int(rs["p4b_jumps"]), str(rs["p4b_arrived_upper"]), str(rs["p4b_allowed"]),
			int(rs["disc_n"]), int(rs["disc_jump_bad"]), int(rs["disc_arrive_bad"]),
			int(rs["c4d_comp"]), int(rs["c4d_polys"]), int(rs["c4d_pts"]), float(rs["c4d_sep"]), int(rs["c4d_low"]), str(rs["c4d_arrive"]),
			int(rs["total"]), int(rs["ground"]), int(rs["upper"]), float(rs["upper_min_sep"]), int(rs["grid_miss"]), int(rs["grid_pts"]),
			verts.size(), poly_n, int(rs["build_ms"])])
	else:
		print("[QA-NAV-LAYER] SUMMARY (aborted early: runtime checks returned empty) key=%s | c1_unsupported=%d c2_ground=%d c2_upper=%d c3_vbad=%d c3_mbad=%d" % [
			art_key, int(c1["unsupported"]), int(c2["ground_n"]), int(c2["upper_n"]), int(c3["vbad"]), int(c3["mbad"])])

## ============================================================
## c1：nav 顶点必须有 walkable 三角支撑 —— 存在水平投影距离 <= 0.10m 的 walkable 三角，
## 且该三角平面高差 <= 0.10m。同一 XZ 叠多层时取「所有覆盖三角的 min|dy|」：
## 不能「最近 xz 先命中就 break」，否则叠层同 XZ 的地面顶点会被配到上层 2.006 平面（假红）。
## ============================================================
func _c1_support(walk: PackedVector3Array, verts: PackedVector3Array) -> Dictionary:
	var idx: Dictionary = _walk_index(walk)
	var no_cover: int = 0
	var dy_bad: int = 0
	var worst_dy: float = 0.0
	var worst_at: String = "-"
	var samples: Array[String] = []
	var hist: Array[int] = [0, 0, 0, 0, 0, 0]   # <0.001, <0.005, <0.01, <0.05, <=0.10, >0.10
	for vi in verts.size():
		var v: Vector3 = verts[vi]
		var cx: int = int(floorf(v.x / CELL))
		var cz: int = int(floorf(v.z / CELL))
		var covered: bool = false
		var best_dy: float = 1e9
		var best_py: float = 0.0
		for gx in range(cx - 1, cx + 2):
			for gz in range(cz - 1, cz + 2):
				var k: String = "%d_%d" % [gx, gz]
				if not idx.has(k):
					continue
				for ti in idx[k]:
					var r: Vector2 = _tri_closest_xz(v.x, v.z, walk[ti * 3], walk[ti * 3 + 1], walk[ti * 3 + 2])
					if r.x > SUPPORT_XZ_TOL:
						continue
					covered = true
					var dy_i: float = absf(v.y - r.y)
					if dy_i < best_dy:
						best_dy = dy_i
						best_py = r.y
		if not covered:
			no_cover += 1
			if samples.size() < 4:
				samples.append("v=(%.2f,%.2f,%.2f) no_cover(no walkable tri within xz %.2f)" % [v.x, v.y, v.z, SUPPORT_XZ_TOL])
			continue
		if best_dy > worst_dy:
			worst_dy = best_dy
			worst_at = "(%.2f,%.2f,%.2f) plane_y=%.4f" % [v.x, v.y, v.z, best_py]
		if best_dy > SUPPORT_TOL:
			dy_bad += 1
			hist[5] += 1
			if samples.size() < 8:
				samples.append("v=(%.2f,%.2f,%.2f) min_dy=%.4f plane_y=%.4f" % [v.x, v.y, v.z, best_dy, best_py])
		elif best_dy < 0.001:
			hist[0] += 1
		elif best_dy < 0.005:
			hist[1] += 1
		elif best_dy < 0.01:
			hist[2] += 1
		elif best_dy < 0.05:
			hist[3] += 1
		else:
			hist[4] += 1
	var hist_txt: String = "lt0.001=%d lt0.005=%d lt0.01=%d lt0.05=%d le0.10=%d gt0.10=%d" % [
		hist[0], hist[1], hist[2], hist[3], hist[4], hist[5]]
	return {"unsupported": no_cover + dy_bad, "no_cover": no_cover, "dy_bad": dy_bad,
			"worst_dy": worst_dy, "worst_at": worst_at, "hist_txt": hist_txt, "samples": samples}

## 返回 Vector2(到三角的 xz 最近距离, 该最近点对应三角平面高度)。
static func _tri_closest_xz(px: float, pz: float, a: Vector3, b: Vector3, c: Vector3) -> Vector2:
	var d1x: float = b.x - a.x
	var d1z: float = b.z - a.z
	var d2x: float = c.x - a.x
	var d2z: float = c.z - a.z
	var den: float = d1x * d2z - d2x * d1z
	if absf(den) > 1e-9:
		var vx: float = px - a.x
		var vz: float = pz - a.z
		var u: float = (vx * d2z - d2x * vz) / den
		var v: float = (d1x * vz - vx * d1z) / den
		var w: float = 1.0 - u - v
		if u >= 0.0 and v >= 0.0 and w >= 0.0:
			return Vector2(0.0, u * a.y + v * b.y + w * c.y)
	var bd: float = 1e9
	var by: float = 0.0
	for e in 3:
		var p0: Vector3 = a if e == 0 else (b if e == 1 else c)
		var p1: Vector3 = b if e == 0 else (c if e == 1 else a)
		var dx: float = p1.x - p0.x
		var dz: float = p1.z - p0.z
		var l2: float = dx * dx + dz * dz
		var t: float = 0.0
		if l2 > 1e-12:
			t = clampf(((px - p0.x) * dx + (pz - p0.z) * dz) / l2, 0.0, 1.0)
		var qx: float = p0.x + dx * t
		var qz: float = p0.z + dz * t
		var dd: float = sqrt((px - qx) * (px - qx) + (pz - qz) * (pz - qz))
		if dd < bd:
			bd = dd
			by = p0.y + (p1.y - p0.y) * t
	return Vector2(bd, by)

## ============================================================
## c2：粗带分桶（ground / mid / upper）+ 0.25m 细直方图 + 面积依据
## 修订 2：不用 height_layers±0.10（新 nav 贴真实面，如 0.02 / 2.01 / 2.63，不会落在聚类中心里）。
## ============================================================
func _c2_bands(walk: PackedVector3Array, verts: PackedVector3Array) -> Dictionary:
	var ground_n: int = 0
	var mid_n: int = 0
	var upper_n: int = 0
	var out_n: int = 0
	var hist: Dictionary = {}
	for v in verts:
		var ky: float = roundf(v.y / 0.25) * 0.25
		var ks: String = "%.2f" % ky
		hist[ks] = int(hist.get(ks, 0)) + 1
		if v.y <= GROUND_BAND_HI and v.y >= GROUND_BAND_LO:
			ground_n += 1
		elif v.y > GROUND_BAND_HI and v.y < UPPER_BAND_LO:
			mid_n += 1
		elif v.y >= UPPER_BAND_LO and v.y <= UPPER_BAND_HI:
			upper_n += 1
		else:
			out_n += 1
	var keys: Array = hist.keys()
	keys.sort()
	var hist_txt: String = ""
	for k in keys:
		hist_txt += "%s=%d " % [str(k), int(hist[k])]
	# 面积依据（仅报告，不参与断言；阈值是上面写死的保守常数）
	var ground_area: float = 0.0
	var upper_area: float = 0.0
	for ti in int(walk.size() / 3):
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		var my: float = (a.y + b.y + c.y) / 3.0
		var ar: float = 0.5 * absf((b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z))
		if my <= GROUND_BAND_HI:
			ground_area += ar
		elif my >= UPPER_BAND_LO:
			upper_area += ar
	return {"ground_n": ground_n, "mid_n": mid_n, "upper_n": upper_n, "out_n": out_n,
			"hist_txt": hist_txt, "ground_area": ground_area, "upper_area": upper_area}

## walkable 三角的 xz 网格索引（CELL 格，tri 登记到其 bbox 覆盖的每格）；c1 / c5 共用。
func _walk_index(walk: PackedVector3Array) -> Dictionary:
	var tri_n: int = int(walk.size() / 3)
	var idx: Dictionary = {}
	for ti in tri_n:
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		var x0: int = int(floorf(minf(a.x, minf(b.x, c.x)) / CELL))
		var x1: int = int(floorf(maxf(a.x, maxf(b.x, c.x)) / CELL))
		var z0: int = int(floorf(minf(a.z, minf(b.z, c.z)) / CELL))
		var z1: int = int(floorf(maxf(a.z, maxf(b.z, c.z)) / CELL))
		for gx in range(x0, x1 + 1):
			for gz in range(z0, z1 + 1):
				var k: String = "%d_%d" % [gx, gz]
				if idx.has(k):
					idx[k].append(ti)
				else:
					idx[k] = [ti]
	return idx

## 在 (x,z) 处找最近 walkable 三角平面高度（xz 距离 <= max_xz；找不到返回 -999.0）。c5 上层驻点支撑核对用。
func _support_plane_y(walk: PackedVector3Array, idx: Dictionary, x: float, z: float, max_xz: float) -> float:
	var cx: int = int(floorf(x / CELL))
	var cz: int = int(floorf(z / CELL))
	var best: float = 1e9
	var best_y: float = -999.0
	for gx in range(cx - 1, cx + 2):
		for gz in range(cz - 1, cz + 2):
			var k: String = "%d_%d" % [gx, gz]
			if not idx.has(k):
				continue
			for ti in idx[k]:
				var r: Vector2 = _tri_closest_xz(x, z, walk[ti * 3], walk[ti * 3 + 1], walk[ti * 3 + 2])
				if r.x < best:
					best = r.x
					best_y = r.y
					if best <= 0.0:
						break
	if best > max_xz:
		return -999.0
	return best_y

## ============================================================
## c3：顶点 / 边中点不得落在 OBB 墙内（在自身 y 上判断，墙顶上方不算）
## ============================================================
func _c3_walls(nm: NavigationMesh, verts: PackedVector3Array, obb_walls: Array[Dictionary]) -> Dictionary:
	var idx: Dictionary = NavObb.build_index(obb_walls)
	var vbad: int = 0
	var mbad: int = 0
	var samples: Array[String] = []
	for v in verts:
		var wi: int = _obb_hit(v, obb_walls, idx)
		if wi >= 0:
			vbad += 1
			if samples.size() < 6:
				var w: Dictionary = obb_walls[wi]
				samples.append("vert=(%.2f,%.2f,%.2f) wall a=(%.1f,%.1f,%.1f) b=(%.1f,%.1f,%.1f) y=[%.2f,%.2f]" % [
					v.x, v.y, v.z, (w["a"] as Vector3).x, (w["a"] as Vector3).y, (w["a"] as Vector3).z,
					(w["b"] as Vector3).x, (w["b"] as Vector3).y, (w["b"] as Vector3).z,
					float(w["bottom"]), float(w["top"])])
	for pi in nm.get_polygon_count():
		var poly: PackedInt32Array = nm.get_polygon(pi)
		var pn: int = poly.size()
		for i in pn:
			var ia: int = poly[i]
			var ib: int = poly[(i + 1) % pn]
			if ia < 0 or ib < 0 or ia >= verts.size() or ib >= verts.size():
				continue
			var mid: Vector3 = (verts[ia] + verts[ib]) * 0.5
			var wi2: int = _obb_hit(mid, obb_walls, idx)
			if wi2 >= 0:
				mbad += 1
				if samples.size() < 12:
					samples.append("edge_mid=(%.2f,%.2f,%.2f) poly=%d" % [mid.x, mid.y, mid.z, pi])
	return {"vbad": vbad, "mbad": mbad, "samples": samples}

static func _obb_hit(p: Vector3, obb_walls: Array[Dictionary], idx: Dictionary) -> int:
	var cand: Array = NavObb._candidates(idx, p.x, p.x, p.z, p.z)
	if cand.is_empty():
		return -1
	var seen: Dictionary = {}
	for wi in cand:
		if seen.has(wi):
			continue
		seen[wi] = true
		var w: Dictionary = obb_walls[wi]
		if not NavObb.blocks_at_y(p.y, w):
			continue
		var q: Vector2 = NavObb._to_local(p, w)
		var ln: float = NavObb._wall_len(w)
		var half: float = float(w["thickness"]) * 0.5
		if q.x > WALL_TOL and q.x < ln - WALL_TOL and q.y > -half + WALL_TOL and q.y < half - WALL_TOL:
			return wi
	return -1

## ============================================================
## 运行时：建地铁场景 -> nav map 查询（c4）+ 驻点/网格（c5）
## ============================================================
func _runtime(art: Resource, obb_walls: Array[Dictionary], _layers: Array) -> Dictionary:
	RunState.selected_map = RunState.MAP_METRO
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "RaidLevel.tscn loadable")
	if packed == null:
		return {}
	var t0: int = Time.get_ticks_msec()
	var inst: Node = packed.instantiate()
	attach(inst)
	var waited: int = 0
	while waited < 180 and inst.get("_rooms") == null:
		await get_tree().process_frame
		waited += 1
	var build_ms: int = Time.get_ticks_msec() - t0
	var mm = inst.get("_rooms")
	a.not_null(mm, "metro _rooms built (waited=%d)" % waited)
	if mm == null:
		inst.queue_free()
		return {}
	await get_tree().physics_frame
	print("[QA-NAV-LAYER] c6 build_ms=%d (threshold=%d, waited_frames=%d)" % [build_ms, BUILD_WARN_MS, waited])
	if build_ms > BUILD_WARN_MS:
		print("[QA-NAV-LAYER] c6 WARN build_ms=%d > %d (report only, not a red gate)" % [build_ms, BUILD_WARN_MS])

	var spawn: Vector3 = mm.get("spawn_pos")
	var extract: Vector3 = mm.get("extract_pos")
	var upper_target: Vector3 = _upper_target_on_walkable(art)

	# nav map 同步：region 加入树后要等 NavigationServer3D 在 physics 帧里把它并进 map
	# （实测 2026-12-16：只等固定 8 个 physics_frame 时 iteration 还停在上一次，closest_point 全 0；
	#  必须轮询到 iteration 前进且 spawn 的 closest_point 非零，否则 c4 查询会全空假红）。
	var region: NavigationRegion3D = mm.get("nav_region") as NavigationRegion3D
	var map_rid: RID = region.get_navigation_map() if region != null else RID()
	if not map_rid.is_valid() or not NavigationServer3D.map_is_active(map_rid):
		map_rid = mm.get_world_3d().navigation_map
	var iter0: int = NavigationServer3D.map_get_iteration_id(map_rid) if map_rid.is_valid() else -1
	var sync_frames: int = 0
	var cp_probe: Vector3 = Vector3.ZERO
	while sync_frames < 120:
		await get_tree().physics_frame
		sync_frames += 1
		if not map_rid.is_valid():
			break
		cp_probe = NavigationServer3D.map_get_closest_point(map_rid, spawn)
		if cp_probe.length_squared() > 0.0001 and NavigationServer3D.map_get_iteration_id(map_rid) > iter0:
			break
	if map_rid.is_valid() and NavigationServer3D.has_method("map_force_update"):
		NavigationServer3D.map_force_update(map_rid)
	var map_active: bool = map_rid.is_valid() and NavigationServer3D.map_is_active(map_rid)
	var iter_id: int = NavigationServer3D.map_get_iteration_id(map_rid) if map_rid.is_valid() else -1
	var regions_n: int = NavigationServer3D.map_get_regions(map_rid).size() if map_rid.is_valid() else 0
	print("[QA-NAV-LAYER] runtime navmap valid=%s active=%s iter=%d->%d frames=%d regions=%d closest_to_spawn=(%.2f,%.2f,%.2f) region=%s" % [
		str(map_rid.is_valid()), str(map_active), iter0, iter_id, sync_frames, regions_n,
		cp_probe.x, cp_probe.y, cp_probe.z, str(region != null)])
	a.is_true(map_active and cp_probe.length_squared() > 0.0001, "runtime nav map active & synced for METRO (active=%s iterations=%d->%d wait_frames=%d closest=%s)" % [
		str(map_active), iter0, iter_id, sync_frames, str(cp_probe)])

	print("[QA-NAV-LAYER] c4 targets spawn=(%.2f,%.2f,%.2f) extract=(%.2f,%.2f,%.2f) upper_target=(%.2f,%.3f,%.2f)" % [
		spawn.x, spawn.y, spawn.z, extract.x, extract.y, extract.z, upper_target.x, upper_target.y, upper_target.z])

	# ---------------- c4a 地面连通回归 ----------------
	var p4a: PackedVector3Array = _map_path(map_rid, spawn, extract)
	var s4a: Dictionary = _path_stats(p4a, extract)
	var ybad4a: int = _count_y_outside_band(p4a, GROUND_BAND_LO, GROUND_BAND_HI)
	var base_txt: String = "%.2f" % BASELINE_LEN if BASELINE_LEN > 0.0 else "UNSET"
	print("[QA-NAV-LAYER] c4a ground_path pts=%d len=%.2f (baseline=%s limit=%.2f) max_dy=%.3f y_outside[%.2f,%.2f]=%d y=[%.2f,%.2f] end_hdist=%.2f" % [
		p4a.size(), float(s4a["len"]), base_txt, BASELINE_LEN * LEN_SLACK, float(s4a["max_dy"]),
		GROUND_BAND_LO, GROUND_BAND_HI, ybad4a, float(s4a["y_min"]), float(s4a["y_max"]), float(s4a["end_hdist"])])
	a.ok(BASELINE_LEN > 0.0, "c4a BASELINE_LEN constant filled from old-artifact measurement (value=%s)" % base_txt)
	a.ok(p4a.size() >= 2, "c4a spawn->extract ground path exists (pts=%d)" % p4a.size())
	a.eq(ybad4a, 0, "c4a ground path all points y within ground band [%.2f,%.2f] (outside=%d/%d)" % [GROUND_BAND_LO, GROUND_BAND_HI, ybad4a, p4a.size()])
	a.ok(float(s4a["max_dy"]) <= STEP_MAX_DY, "c4a ground path adjacent |dy| <= %.2f (max_dy=%.3f)" % [STEP_MAX_DY, float(s4a["max_dy"])])
	if BASELINE_LEN > 0.0:
		a.ok(float(s4a["len"]) <= BASELINE_LEN * LEN_SLACK, "c4a ground path len %.2f <= %.2f x baseline %.2f = %.2f" % [
			float(s4a["len"]), LEN_SLACK, BASELINE_LEN, BASELINE_LEN * LEN_SLACK])

	# ---------------- c4b 禁止垂直跳层（spawn -> 上层点） ----------------
	# 修订 1：arrived_upper = 终点 y 落在 UPPER_BAND 且水平距目标 <=5m（假到达 -> FAIL）；
	#         allowed4b = 空路径 OR 终点 y 落在 GROUND_BAND（不管 hdist —— 引擎对不可达目标返回
	#         「最近可达点」，目标正下方地面就是最近可达点，本身不算违规；违规只有爬到上层）。
	var p4b: PackedVector3Array = _map_path(map_rid, spawn, upper_target)
	var s4b: Dictionary = _path_stats(p4b, upper_target)
	var end_y4b: float = float(s4b["end_y"])
	var arrived_upper: bool = p4b.size() > 0 and float(s4b["end_hdist"]) <= ARRIVE_HDIST and end_y4b >= UPPER_BAND_LO and end_y4b <= UPPER_BAND_HI
	var allowed4b: bool = p4b.size() == 0 or (end_y4b >= GROUND_BAND_LO and end_y4b <= GROUND_BAND_HI)
	print("[QA-NAV-LAYER] c4b jump_guard pts=%d len=%.2f max_dy=%.3f jumps=%d end=(%.2f,%.2f,%.2f) end_hdist=%.2f arrived_upper=%s allowed=%s" % [
		p4b.size(), float(s4b["len"]), float(s4b["max_dy"]), int(s4b["jumps"]),
		float(s4b["end_x"]), end_y4b, float(s4b["end_z"]), float(s4b["end_hdist"]),
		str(arrived_upper), str(allowed4b)])
	a.eq(int(s4b["jumps"]), 0, "c4b spawn->upper returned path has no vertical jump > %.2f (jumps=%d max_dy=%.3f)" % [
		STEP_MAX_DY, int(s4b["jumps"]), float(s4b["max_dy"])])
	a.is_true(not arrived_upper, "c4b spawn->upper must NOT arrive at upper band [%.2f,%.2f] within %.1fm (fake arrival forbidden; end_hdist=%.2f end_y=%.2f target_y=%.2f)" % [
		UPPER_BAND_LO, UPPER_BAND_HI, ARRIVE_HDIST, float(s4b["end_hdist"]), end_y4b, upper_target.y])
	a.is_true(allowed4b, "c4b spawn->upper allowed outcome only: empty path OR end y in ground band [%.2f,%.2f] (actual pts=%d end_hdist=%.2f end_y=%.2f)" % [
		GROUND_BAND_LO, GROUND_BAND_HI, p4b.size(), float(s4b["end_hdist"]), end_y4b])

	# ---------------- c4c 台阶链（连通清单 + 实测不连通记录） ----------------
	var walk_w: PackedVector3Array = art.get("walkable") as PackedVector3Array
	var widx: Dictionary = _walk_index(walk_w)
	if STAIR_CHAINS.size() > 0:
		var chain_bad: int = 0
		for ch in STAIR_CHAINS:
			var nm_ch: String = str(ch.get("name", "chain"))
			var gy: float = float(ch.get("ground_y", GROUND_Y))
			var uy: float = float(ch.get("upper_y", UPPER_TARGET_LAYER))
			var gp: Vector3 = _nearest_walkable_supported(art, ch["ground_xz"], gy, 1.5)
			var up: Vector3 = _nearest_walkable_supported(art, ch["upper_xz"], uy, 1.5)
			var pf: PackedVector3Array = _map_path(map_rid, gp, up)
			var sf: Dictionary = _path_stats(pf, up)
			var pr: PackedVector3Array = _map_path(map_rid, up, gp)
			var sr: Dictionary = _path_stats(pr, gp)
			var okf: bool = pf.size() >= 2 and float(sf["max_dy"]) <= STEP_MAX_DY and absf(float(sf["end_y"]) - up.y) <= ARRIVE_YDY and float(sf["end_hdist"]) <= 2.0
			var okr: bool = pr.size() >= 2 and float(sr["max_dy"]) <= STEP_MAX_DY and absf(float(sr["end_y"]) - gp.y) <= ARRIVE_YDY and float(sr["end_hdist"]) <= 2.0
			print("[QA-NAV-LAYER] c4c connected %s ground=(%.2f,%.2f,%.2f) upper=(%.2f,%.2f,%.2f) | fwd pts=%d len=%.2f max_dy=%.3f end_y=%.2f end_hdist=%.2f ok=%s | rev pts=%d max_dy=%.3f end_y=%.2f ok=%s" % [
				nm_ch, gp.x, gp.y, gp.z, up.x, up.y, up.z,
				pf.size(), float(sf["len"]), float(sf["max_dy"]), float(sf["end_y"]), float(sf["end_hdist"]), str(okf),
				pr.size(), float(sr["max_dy"]), float(sr["end_y"]), str(okr)])
			if not okf:
				chain_bad += 1
			if not okr:
				chain_bad += 1
		a.eq(chain_bad, 0, "c4c connected stair chains bidirectional reachable with |dy|<=%.2f and arrival dy<=%.2f (bad=%d)" % [
			STEP_MAX_DY, ARRIVE_YDY, chain_bad])
	a.ok(STAIR_CHAINS_DISCONNECTED.size() > 0, "c4c disconnected-chain record filled (%d entries)" % STAIR_CHAINS_DISCONNECTED.size())
	var disc_jump_bad: int = 0
	var disc_arrive_bad: int = 0
	for ch in STAIR_CHAINS_DISCONNECTED:
		var nm_d: String = str(ch.get("name", "chain"))
		var gy2: float = float(ch.get("ground_y", GROUND_Y))
		var uy2: float = float(ch.get("upper_y", UPPER_TARGET_LAYER))
		var gp2: Vector3 = _nearest_walkable_supported(art, ch["ground_xz"], gy2, 1.5)
		var up2: Vector3 = _nearest_walkable_supported(art, ch["upper_xz"], uy2, 1.5)
		var pf2: PackedVector3Array = _map_path(map_rid, gp2, up2)
		var sf2: Dictionary = _path_stats(pf2, up2)
		var pr2: PackedVector3Array = _map_path(map_rid, up2, gp2)
		var sr2: Dictionary = _path_stats(pr2, gp2)
		var arrive_f: bool = pf2.size() > 0 and float(sf2["end_y"]) >= UPPER_BAND_LO and float(sf2["end_hdist"]) <= STAIR_ARRIVE_HDIST
		var arrive_r: bool = pr2.size() > 0 and float(sr2["end_y"]) >= UPPER_BAND_LO and float(sr2["end_hdist"]) <= STAIR_ARRIVE_HDIST
		if int(sf2["jumps"]) > 0:
			disc_jump_bad += 1
		if int(sr2["jumps"]) > 0:
			disc_jump_bad += 1
		if arrive_f:
			disc_arrive_bad += 1
		if arrive_r:
			disc_arrive_bad += 1
		var prof: Dictionary = _stair_profile(walk_w, widx, ch["ground_xz"], ch["upper_xz"], gy2)
		print("[QA-NAV-LAYER] c4c %s ground=(%.2f,%.2f,%.2f) upper=(%.2f,%.2f,%.2f) | fwd pts=%d len=%.2f max_dy=%.3f jumps=%d end=(%.2f,%.2f,%.2f) end_hdist=%.2f arrive_upper=%s | rev pts=%d len=%.2f max_dy=%.3f jumps=%d end=(%.2f,%.2f,%.2f) end_hdist=%.2f arrive_upper=%s" % [
			nm_d, gp2.x, gp2.y, gp2.z, up2.x, up2.y, up2.z,
			pf2.size(), float(sf2["len"]), float(sf2["max_dy"]), int(sf2["jumps"]),
			float(sf2["end_x"]), float(sf2["end_y"]), float(sf2["end_z"]), float(sf2["end_hdist"]), str(arrive_f),
			pr2.size(), float(sr2["len"]), float(sr2["max_dy"]), int(sr2["jumps"]),
			float(sr2["end_x"]), float(sr2["end_y"]), float(sr2["end_z"]), float(sr2["end_hdist"]), str(arrive_r)])
		print("[QA-NAV-LAYER] c4c stair_profile %s along xz %.2fm step=%.2f: max_step=%.3f steps_gt_0.42=%d n_steps=%d profile=%s" % [
			nm_d, float(prof["seg_len"]), STAIR_PROFILE_STEP, float(prof["max_step"]), int(prof["big_steps"]), int(prof["n_steps"]), str(prof["txt"])])
	a.eq(disc_jump_bad, 0, "c4c disconnected chains: any returned path adjacent |dy| <= %.2f in both directions (bad=%d)" % [
		STEP_MAX_DY, disc_jump_bad])
	a.eq(disc_arrive_bad, 0, "c4c disconnected chains: must NOT arrive at upper (end y >= %.2f and end_hdist <= %.1f) (bad=%d)" % [
		UPPER_BAND_LO, STAIR_ARRIVE_HDIST, disc_arrive_bad])

	# ---------------- c5 敌人驻点按层（先取数据，4d 复用上层驻点） ----------------
	var spawns_raw: Array = mm.get("enemy_spawns")
	var spawns: Array[Vector3] = []
	for e in spawns_raw:
		if e is Vector3:
			spawns.append(e)
	var upper_posts: Array[Vector3] = []
	var ground_posts: Array[Vector3] = []
	var other_posts: int = 0
	var support_bad: int = 0
	var support_worst: float = 0.0
	var upper_y_min: float = 1e9
	var upper_y_max: float = -1e9
	var ground_y_min: float = 1e9
	var ground_y_max: float = -1e9
	for p in spawns:
		if p.y >= UPPER_BAND_LO and p.y <= UPPER_BAND_HI:
			upper_posts.append(p)
			upper_y_min = minf(upper_y_min, p.y)
			upper_y_max = maxf(upper_y_max, p.y)
			# 修订 1：上层驻点 y 与其 XZ 处 walkable 支撑面高差 <= 0.35（支撑面在 ±0.25m 内取最近三角）
			var sy: float = _support_plane_y(walk_w, widx, p.x, p.z, POST_SUPPORT_XZ)
			if sy < -900.0:
				support_bad += 1
				print("[QA-NAV-LAYER-S] c5 upper_support_missing at=(%.2f,%.2f,%.2f)" % [p.x, p.y, p.z])
			else:
				var sdy: float = absf(p.y - sy)
				support_worst = maxf(support_worst, sdy)
				if sdy > POST_SUPPORT_TOL:
					support_bad += 1
					print("[QA-NAV-LAYER-S] c5 upper_support_bad at=(%.2f,%.2f,%.2f) plane_y=%.3f dy=%.3f" % [p.x, p.y, p.z, sy, sdy])
		elif p.y >= GROUND_BAND_LO and p.y <= GROUND_BAND_HI:
			ground_posts.append(p)
			ground_y_min = minf(ground_y_min, p.y)
			ground_y_max = maxf(ground_y_max, p.y)
		else:
			other_posts += 1
	# 锚点网格（同 floor_anchors 口径：锚点列 ray + ±1m 9x9 0.25m 网格 miss==0）
	var adapter = MapProbeAdapter.new(mm)
	var ray_bad: int = 0
	var grid_miss: int = 0
	var grid_pts: int = 0
	var in_wall_cnt: int = 0
	var wall_idx: Dictionary = NavObb.build_index(obb_walls)
	for pi in spawns.size():
		var p: Vector3 = spawns[pi]
		var r: Dictionary = adapter.ray_down(p + Vector3(0, RAY_UP, 0), RAY_DEPTH)
		var rdev: float = absf(float(r["y"]) - p.y) if bool(r["hit"]) else 999.0
		if (not bool(r["hit"])) or rdev > MAX_ANCHOR_DROP:
			ray_bad += 1
			print("[QA-NAV-LAYER-S] c5 anchor_ray_bad i=%d at=(%.2f,%.2f,%.2f) hit=%s dev=%.2f" % [pi, p.x, p.y, p.z, str(bool(r["hit"])), rdev])
		var gn: int = int(round(GRID_HALF_ENEMY * 2.0 / GRID_STEP)) + 1
		for gx in gn:
			for gz in gn:
				var x: float = p.x - GRID_HALF_ENEMY + float(gx) * GRID_STEP
				var z: float = p.z - GRID_HALF_ENEMY + float(gz) * GRID_STEP
				grid_pts += 1
				var rr: Dictionary = adapter.ray_down(Vector3(x, p.y + RAY_UP, z), RAY_DEPTH)
				if not bool(rr["hit"]):
					grid_miss += 1
					if grid_miss <= 6:
						print("[QA-NAV-LAYER-S] c5 grid_miss i=%d at=(%.2f,%.2f,%.2f)" % [pi, x, p.y, z])
		if _obb_hit(p, obb_walls, wall_idx) >= 0:
			in_wall_cnt += 1
	if upper_posts.is_empty():
		upper_y_min = 0.0
		upper_y_max = 0.0
	if ground_posts.is_empty():
		ground_y_min = 0.0
		ground_y_max = 0.0
	# 上层驻点两两水平最小间距（防再挤成一排）
	var upper_min_sep: float = 999.0
	for i in upper_posts.size():
		for j in range(i + 1, upper_posts.size()):
			var sep_i: float = Vector2(upper_posts[i].x - upper_posts[j].x, upper_posts[i].z - upper_posts[j].z).length()
			if sep_i < upper_min_sep:
				upper_min_sep = sep_i
	if upper_posts.size() < 2:
		upper_min_sep = 0.0
	print("[QA-NAV-LAYER] c5 enemy_posts total=%d ground=%d upper=%d other=%d | ground_y=[%.2f,%.2f] upper_y=[%.2f,%.2f] | upper_support_bad=%d worst_sdy=%.3f upper_min_sep=%.2f ray_bad=%d grid_miss=%d/%d in_wall=%d" % [
		spawns.size(), ground_posts.size(), upper_posts.size(), other_posts,
		ground_y_min, ground_y_max, upper_y_min, upper_y_max, support_bad, support_worst, upper_min_sep, ray_bad, grid_miss, grid_pts, in_wall_cnt])
	a.eq(spawns.size(), POST_TOTAL_N, "c5 enemy_spawns total == %d (actual=%d)" % [POST_TOTAL_N, spawns.size()])
	a.eq(ground_posts.size(), POST_GROUND_N, "c5 ground-band enemy posts (y in [%.2f,%.2f]) == %d (actual=%d)" % [GROUND_BAND_LO, GROUND_BAND_HI, POST_GROUND_N, ground_posts.size()])
	a.eq(upper_posts.size(), POST_UPPER_N, "c5 upper-band enemy posts (y in [%.2f,%.2f]) == %d (actual=%d)" % [UPPER_BAND_LO, UPPER_BAND_HI, POST_UPPER_N, upper_posts.size()])
	a.eq(other_posts, 0, "c5 no enemy post outside ground/upper bands (other=%d)" % other_posts)
	a.eq(support_bad, 0, "c5 upper posts y within +-%.2fm of walkable support plane at their xz (bad=%d/%d worst_dy=%.3f)" % [
		POST_SUPPORT_TOL, support_bad, upper_posts.size(), support_worst])
	a.eq(ray_bad, 0, "c5 enemy anchor column ray hits within %.2fm (bad=%d/%d)" % [MAX_ANCHOR_DROP, ray_bad, spawns.size()])
	a.eq(grid_miss, 0, "c5 enemy anchor +-%.1fm/%.2fm grid miss==0 (miss=%d/%d)" % [GRID_HALF_ENEMY, GRID_STEP, grid_miss, grid_pts])
	a.eq(in_wall_cnt, 0, "c5 no enemy post inside OBB wall (bad=%d/%d)" % [in_wall_cnt, spawns.size()])
	a.ok(upper_min_sep >= UPPER_POST_MIN_SEP, "c5 upper posts pairwise horizontal spacing >= %.2fm (min=%.2f, n=%d)" % [
		UPPER_POST_MIN_SEP, upper_min_sep, upper_posts.size()])

	# ---------------- c4d 同层连通（最大上层 nav 分量内最远两点） ----------------
	# 终版口径：不依赖驻点对。y>=1.50 的 nav 多边形按共享顶点并查集聚分量，取多边形数最大分量，
	# 在其 nav 顶点里取水平最远两点 a/b；路径存在、到达、全程 y>=1.50、相邻 |dy|<=0.48。
	var nm_d: NavigationMesh = art.get("nav_mesh") as NavigationMesh
	var verts_d: PackedVector3Array = nm_d.get_vertices() if nm_d != null else PackedVector3Array()
	var c4d: Dictionary = _c4d_upper_component(nm_d, verts_d)
	var d_pts: int = 0
	var d_sep: float = 0.0
	var d_low: int = 0
	var d_arrive: bool = false
	print("[QA-NAV-LAYER] c4d upper_components=%d upper_polys=%d largest_polys=%d largest_verts=%d area=%.1fm2 a=(%.2f,%.2f,%.2f) b=(%.2f,%.2f,%.2f) sep=%.2f" % [
		int(c4d["n_comp"]), int(c4d["n_upper_polys"]), int(c4d["largest_polys"]), int(c4d["largest_verts"]), float(c4d["area"]),
		(c4d["a"] as Vector3).x, (c4d["a"] as Vector3).y, (c4d["a"] as Vector3).z,
		(c4d["b"] as Vector3).x, (c4d["b"] as Vector3).y, (c4d["b"] as Vector3).z, float(c4d["sep"])])
	a.ok(int(c4d["largest_polys"]) > 0, "c4d upper nav component exists (largest_polys=%d of %d upper polys in %d comps)" % [
		int(c4d["largest_polys"]), int(c4d["n_upper_polys"]), int(c4d["n_comp"])])
	if int(c4d["largest_polys"]) > 0:
		var pa: Vector3 = c4d["a"]
		var pb: Vector3 = c4d["b"]
		d_sep = float(c4d["sep"])
		var p4d: PackedVector3Array = _map_path(map_rid, pa, pb)
		var s4d: Dictionary = _path_stats(p4d, pb)
		d_pts = p4d.size()
		d_low = _count_y_below(p4d, UPPER_BAND_LO - 0.01)
		d_arrive = p4d.size() >= 2 and float(s4d["end_hdist"]) <= 2.0 and absf(float(s4d["end_y"]) - pb.y) <= ARRIVE_YDY
		print("[QA-NAV-LAYER] c4d upper_same_layer a=(%.2f,%.2f,%.2f) b=(%.2f,%.2f,%.2f) sep=%.2f pts=%d len=%.2f max_dy=%.3f low_pts(y<%.2f)=%d end_hdist=%.2f end_y=%.2f arrive=%s" % [
			pa.x, pa.y, pa.z, pb.x, pb.y, pb.z, d_sep, p4d.size(), float(s4d["len"]), float(s4d["max_dy"]),
			UPPER_BAND_LO, d_low, float(s4d["end_hdist"]), float(s4d["end_y"]), str(d_arrive)])
		a.ok(p4d.size() >= 2, "c4d upper same-layer path exists inside largest component (pts=%d sep=%.2f)" % [p4d.size(), d_sep])
		a.eq(d_low, 0, "c4d upper path never drops below upper band y>=%.2f (pts low = %d/%d)" % [UPPER_BAND_LO, d_low, p4d.size()])
		a.ok(float(s4d["max_dy"]) <= STEP_MAX_DY, "c4d upper path adjacent |dy| <= %.2f (max_dy=%.3f)" % [STEP_MAX_DY, float(s4d["max_dy"])])
		a.is_true(d_arrive, "c4d upper path arrives at target nav point within 2.0m (end_hdist=%.2f end_y=%.2f target_y=%.2f)" % [
			float(s4d["end_hdist"]), float(s4d["end_y"]), pb.y])

	inst.queue_free()
	await get_tree().process_frame
	return {
		"p4a_pts": p4a.size(), "p4a_len": float(s4a["len"]), "p4a_youtside": ybad4a,
		"p4b_jumps": int(s4b["jumps"]), "p4b_arrived_upper": arrived_upper, "p4b_allowed": allowed4b,
		"disc_n": STAIR_CHAINS_DISCONNECTED.size(), "disc_jump_bad": disc_jump_bad, "disc_arrive_bad": disc_arrive_bad,
		"c4d_comp": int(c4d["n_comp"]), "c4d_polys": int(c4d["largest_polys"]), "c4d_pts": d_pts,
		"c4d_sep": d_sep, "c4d_low": d_low, "c4d_arrive": d_arrive,
		"total": spawns.size(), "ground": ground_posts.size(), "upper": upper_posts.size(),
		"upper_min_sep": upper_min_sep,
		"grid_miss": grid_miss, "grid_pts": grid_pts,
		"build_ms": build_ms,
	}

## NavigationServer3D 路径查询（map 无效时返回空数组，交由断言报红）
func _map_path(map_rid: RID, from: Vector3, to: Vector3) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	if not map_rid.is_valid():
		return out
	out = NavigationServer3D.map_get_path(map_rid, from, to, true)
	return out

func _path_stats(pth: PackedVector3Array, target: Vector3) -> Dictionary:
	var n: int = pth.size()
	var length: float = 0.0
	var max_dy: float = 0.0
	var jumps: int = 0
	var y_min: float = 1e9
	var y_max: float = -1e9
	for p in pth:
		y_min = minf(y_min, p.y)
		y_max = maxf(y_max, p.y)
	if n == 0:
		y_min = 0.0
		y_max = 0.0
	for i in range(1, n):
		var a: Vector3 = pth[i - 1]
		var b: Vector3 = pth[i]
		length += a.distance_to(b)
		var dy: float = absf(b.y - a.y)
		max_dy = maxf(max_dy, dy)
		if dy > STEP_MAX_DY:
			jumps += 1
	var ex: float = 0.0
	var ey: float = 0.0
	var ez: float = 0.0
	var hdist: float = 999.0
	if n > 0:
		var e: Vector3 = pth[n - 1]
		ex = e.x
		ey = e.y
		ez = e.z
		hdist = Vector2(e.x - target.x, e.z - target.z).length()
	return {"pts": n, "len": length, "max_dy": max_dy, "jumps": jumps,
			"y_min": y_min, "y_max": y_max,
			"end_x": ex, "end_y": ey, "end_z": ez, "end_hdist": hdist}

func _count_y_outside_band(pth: PackedVector3Array, lo: float, hi: float) -> int:
	var n: int = 0
	for p in pth:
		if p.y < lo or p.y > hi:
			n += 1
	return n

func _count_y_below(pth: PackedVector3Array, y_floor: float) -> int:
	var n: int = 0
	for p in pth:
		if p.y < y_floor:
			n += 1
	return n

## 上层目标：walkable 三角中（三角各顶点平均 y 在 UPPER_TARGET_LAYER±0.15）离 UPPER_TARGET_XZ 最近的三角形重心。
func _upper_target_on_walkable(art: Resource) -> Vector3:
	var walk: PackedVector3Array = art.get("walkable") as PackedVector3Array
	var best: Vector3 = Vector3(UPPER_TARGET_XZ.x, UPPER_TARGET_LAYER, UPPER_TARGET_XZ.y)
	var bd: float = 1e18
	for ti in int(walk.size() / 3):
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		var my: float = (a.y + b.y + c.y) / 3.0
		if absf(my - UPPER_TARGET_LAYER) > UPPER_TARGET_LAYER_TOL:
			continue
		var cx: float = (a.x + b.x + c.x) / 3.0
		var cz: float = (a.z + b.z + c.z) / 3.0
		var d: float = Vector2(cx - UPPER_TARGET_XZ.x, cz - UPPER_TARGET_XZ.y).length()
		if d < bd:
			bd = d
			best = Vector3(cx, my, cz)
	return best

## walkable 上离给定 xz 最近、且三角高度在 y_hint±0.30 内有支撑的点（c4c 端点核对用）。
func _nearest_walkable_supported(art: Resource, xz: Vector2, y_hint: float, max_r: float) -> Vector3:
	var walk: PackedVector3Array = art.get("walkable") as PackedVector3Array
	var best: Vector3 = Vector3(xz.x, y_hint, xz.y)
	var bd: float = 1e18
	for ti in int(walk.size() / 3):
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		var my: float = (a.y + b.y + c.y) / 3.0
		if absf(my - y_hint) > 0.30:
			continue
		var cx: float = (a.x + b.x + c.x) / 3.0
		var cz: float = (a.z + b.z + c.z) / 3.0
		var d: float = Vector2(cx - xz.x, cz - xz.y).length()
		if d < bd and d <= max_r:
			bd = d
			best = Vector3(cx, my, cz)
	return best

## ============================================================
## c4c 诊断：台阶剖面（沿 ground_xz -> upper_xz 每 0.5m 站点，取 xz 0.15m 内 walkable 平面高度集合，
## 以「选与上一站点当前高度最接近的平面」追踪主地面线）。仅报告，不判红。
## ============================================================
func _stair_profile(walk: PackedVector3Array, idx: Dictionary, a_xz: Vector2, b_xz: Vector2, y0: float) -> Dictionary:
	var seg_len: float = (b_xz - a_xz).length()
	var n: int = int(floor(seg_len / STAIR_PROFILE_STEP)) + 1
	var cur: float = y0
	var max_step: float = 0.0
	var n_steps: int = 0
	var big_steps: int = 0
	var stations: int = 0
	var txt: String = ""
	var started: bool = false
	for i in n:
		var t: float = minf(float(i) * STAIR_PROFILE_STEP, seg_len)
		var p: Vector2 = a_xz + (b_xz - a_xz) * (t / seg_len) if seg_len > 1e-6 else a_xz
		var cx: int = int(floorf(p.x / CELL))
		var cz: int = int(floorf(p.y / CELL))
		var levels: Array[float] = []
		for gx in range(cx - 1, cx + 2):
			for gz in range(cz - 1, cz + 2):
				var k: String = "%d_%d" % [gx, gz]
				if not idx.has(k):
					continue
				for ti in idx[k]:
					var r: Vector2 = _tri_closest_xz(p.x, p.y, walk[ti * 3], walk[ti * 3 + 1], walk[ti * 3 + 2])
					if r.x <= STAIR_PROFILE_XZ_TOL:
						levels.append(r.y)
		stations += 1
		if levels.is_empty():
			continue
		var pick: float = cur
		var bd: float = 1e9
		if not started:
			for h in levels:
				if absf(h - y0) < bd:
					bd = absf(h - y0)
					pick = h
			cur = pick
			started = true
			txt = "%.3f" % cur
			continue
		for h in levels:
			if absf(h - cur) < bd:
				bd = absf(h - cur)
				pick = h
		var dh: float = pick - cur
		if absf(dh) > 0.02:
			max_step = maxf(max_step, absf(dh))
			n_steps += 1
			if absf(dh) > 0.42:
				big_steps += 1
			txt += " -> %.3f@x=%.1f(dh=%+.3f)" % [pick, p.x, dh]
			cur = pick
	return {"seg_len": seg_len, "max_step": max_step, "n_steps": n_steps, "big_steps": big_steps,
			"stations": stations, "txt": txt}

## ============================================================
## c4d：y >= UPPER_BAND_LO 的 nav 多边形按共享顶点并查集聚分量；返回最大分量（多边形数最多，
## 平手比面积）的多边形数 / 顶点数 / 面积，及该分量 nav 顶点中水平相距最远的两点（两次扫描近似）。
## ============================================================
func _c4d_upper_component(nm: NavigationMesh, verts: PackedVector3Array) -> Dictionary:
	var none: Dictionary = {"n_comp": 0, "n_upper_polys": 0, "largest_polys": 0, "largest_verts": 0,
			"area": 0.0, "a": Vector3.ZERO, "b": Vector3.ZERO, "sep": 0.0}
	if nm == null or verts.is_empty():
		return none
	var upper: Array[PackedInt32Array] = []
	var parent: Dictionary = {}
	for pi in nm.get_polygon_count():
		var poly: PackedInt32Array = nm.get_polygon(pi)
		if poly.size() < 3:
			continue
		var is_upper: bool = true
		for ia in poly:
			if ia < 0 or ia >= verts.size() or verts[ia].y < UPPER_BAND_LO:
				is_upper = false
				break
		if not is_upper:
			continue
		upper.append(poly)
		for ia in poly:
			if not parent.has(ia):
				parent[ia] = ia
		var r0: int = _uf_find(parent, poly[0])
		for i in range(1, poly.size()):
			var r1: int = _uf_find(parent, poly[i])
			if r1 != r0:
				if r0 < r1:
					parent[r1] = r0
				else:
					parent[r0] = r1
					r0 = r1
	if upper.is_empty():
		return none
	var comp_polys: Dictionary = {}
	var comp_area: Dictionary = {}
	var comp_verts: Dictionary = {}
	for poly in upper:
		var root: int = _uf_find(parent, poly[0])
		comp_polys[root] = int(comp_polys.get(root, 0)) + 1
		var s: float = 0.0
		for i in poly.size():
			var p: Vector3 = verts[poly[i]]
			var q: Vector3 = verts[poly[(i + 1) % poly.size()]]
			s += p.x * q.z - q.x * p.z
		comp_area[root] = float(comp_area.get(root, 0.0)) + absf(s) * 0.5
		if not comp_verts.has(root):
			comp_verts[root] = {}
		var vd: Dictionary = comp_verts[root]
		for ia in poly:
			vd[ia] = true
	var best_root: int = -1
	var best_cnt: int = -1
	for root in comp_polys.keys():
		var cnt: int = int(comp_polys[root])
		if best_root < 0 or cnt > best_cnt or (cnt == best_cnt and float(comp_area[root]) > float(comp_area[best_root])):
			best_cnt = cnt
			best_root = root
	if best_root < 0:
		return none
	var vset: Dictionary = comp_verts[best_root]
	var pts: Array[Vector3] = []
	for ia in vset.keys():
		pts.append(verts[int(ia)])
	var a: Vector3 = pts[0]
	var best_d: float = -1.0
	for p in pts:
		var d: float = Vector2(p.x - a.x, p.z - a.z).length_squared()
		if d > best_d:
			best_d = d
			a = p
	var b: Vector3 = pts[0]
	best_d = -1.0
	for p in pts:
		var d2: float = Vector2(p.x - a.x, p.z - a.z).length_squared()
		if d2 > best_d:
			best_d = d2
			b = p
	return {"n_comp": comp_polys.size(), "n_upper_polys": upper.size(), "largest_polys": best_cnt,
			"largest_verts": pts.size(), "area": float(comp_area[best_root]),
			"a": a, "b": b, "sep": sqrt(maxf(best_d, 0.0))}

func _uf_find(parent: Dictionary, x: int) -> int:
	var r: int = x
	while int(parent[r]) != r:
		r = int(parent[r])
	while int(parent[x]) != r:
		var nx: int = int(parent[x])
		parent[x] = r
		x = nx
	return r
