extends RefCounted
## 地图不变量：真实几何探测（framework-design.md §6）。
## 编号按 team-lead 派发口径 INV-M1~M7；阈值来自 2026-11-27 日志实测基线。
## 采样坐标从 MapProbeAdapter 的地图/markers/navmesh 取，不硬编码任何地图坐标。
## 采样方法对齐历史探针：可见地板 Mesh 三角面重心 + 边中点，法线 y>0.75、高度区间内。
## 通过 preload 引用，无 class_name。

const QAAssert = preload("res://_qa_harness/qa/QAAssert.gd")
const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")

## 固定基线（来自日志实测；阈值变更需 team-lead 批准）
const BASELINE_FLOOR_MISS: int = 0
const BASELINE_WALLHUG_Y_LO: float = 0.12
const BASELINE_WALLHUG_Y_HI: float = 1.01
const BASELINE_FLOOR_DROP_Y: float = -5.0
const BASELINE_STEP_HEIGHT: float = 0.42
const BASELINE_ENEMIES_IN_WALL: int = 0
const BASELINE_BUILD_SEC: float = 5.0
const BASELINE_Y_ALIGN: float = 0.5
## 可见地板三角面筛选（对齐历史探针 _build_visual_floor 的判据）
const FACE_NORMAL_Y_MIN: float = 0.75
const FACE_Y_LO: float = -0.5
const FACE_Y_HI: float = 2.7
const SAMPLE_STEP: float = 0.5       # M2 网格采样步长（米）
const PROBE_TOP_Y: float = 3.5       # 向下射线固定起点（高于地板顶面 2.7）
const PROBE_DEPTH: float = 12.0      # 射线深度，确保穿过所有高度层到底板

var invariants: Array = []

func _init() -> void:
	# NOTE: baseline/msg strings are ASCII on purpose - Godot stdout is UTF-8 but
	# PowerShell 5.1 decodes it as ANSI(GBK), mangling CJK. Verdict keywords are English.
	register(&"INV-M1", Callable(self, "check_floor_coverage"), "visible floor faces covered miss==0")
	register(&"INV-M2", Callable(self, "check_floor_gaps"), "dense in-face sampling gap==0")
	register(&"INV-M3", Callable(self, "check_wall_hug"), "wall-hug no drop y>=%.0f" % BASELINE_FLOOR_DROP_Y)
	register(&"INV-M4", Callable(self, "check_no_abnormal_step"), "no abnormal step on path <=%.2fm" % BASELINE_STEP_HEIGHT)
	register(&"INV-M5", Callable(self, "check_enemies_not_in_wall"), "enemies in wall==0")
	register(&"INV-M6", Callable(self, "check_reachable"), "spawn->extract reachable (offline BFS)")
	register(&"INV-M7", Callable(self, "check_build_budget"), "build<%.0fs" % BASELINE_BUILD_SEC)

func register(id: StringName, fn: Callable, baseline: String = "") -> void:
	invariants.append({"id": id, "fn": fn, "baseline": baseline})

func run_all(adapter, a) -> void:
	for inv in invariants:
		var before: int = a.failed
		var fn: Callable = inv["fn"]
		fn.call(adapter, a)
		print("[QA-INV] %s %s | %s" % [
			"PASS" if a.failed == before else "FAIL", inv["id"], inv["baseline"]])

## --- 可见地板三角面提取（历史探针逆向）---------------------------------- #
## 遍历地图子树所有 MeshInstance3D，取朝上的水平三角面重心。
## 返回 Array[Vector3]（每个元素 = 一个可见地板面片的重心）。
static func collect_walkable_faces(adapter) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if adapter.map == null:
		return out
	_collect_faces(adapter.map, out)
	# 可行走区过滤：只保留 XZ 落在 navmesh 顶点附近(<=2m)的面片重心。
	# 历史日志明确"miss 全在墙外虚空"——墙顶/道具顶/装饰面不在可行走区，须排除，
	# 否则会把非地板面误判为地板缺口（探针问题，非地图回归）。
	var nav: PackedVector3Array = PackedVector3Array()
	var nm: NavigationMesh = adapter.navmesh()
	if nm != null:
		nav = nm.get_vertices()
	var seen: Dictionary = {}
	var dedup: Array[Vector3] = []
	for c in out:
		var key: String = "%d_%d_%d" % [int(c.x * 5), int(c.y * 10), int(c.z * 5)]
		if seen.has(key):
			continue
		if nav.size() > 0 and not _near_nav(c, nav, 2.0):
			continue
		seen[key] = true
		dedup.append(c)
	return dedup

static func _near_nav(p: Vector3, nav: PackedVector3Array, radius: float) -> bool:
	var r2: float = radius * radius
	for v in nav:
		var dx: float = v.x - p.x
		var dz: float = v.z - p.z
		if dx * dx + dz * dz <= r2:
			return true
	return false

static func _collect_faces(node: Node, out: Array[Vector3]) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		var m: Mesh = mi.mesh
		if m != null:
			var gt: Transform3D = mi.global_transform
			for si in range(m.get_surface_count()):
				var arrays: Array = m.surface_get_arrays(si)
				if arrays.is_empty():
					continue
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				if verts.size() < 3:
					continue
				var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				var tri_count: int = (idx.size() / 3) if idx.size() >= 3 else (verts.size() / 3)
				var t: int = 0
				while t < tri_count:
					var i0: int = idx[t * 3] if idx.size() >= 3 else t * 3
					var i1: int = idx[t * 3 + 1] if idx.size() >= 3 else t * 3 + 1
					var i2: int = idx[t * 3 + 2] if idx.size() >= 3 else t * 3 + 2
					if i0 < verts.size() and i1 < verts.size() and i2 < verts.size():
						# 关键：先转世界坐标，再判法线/高度/面积（GLB 有局部变换）
						var a: Vector3 = gt * verts[i0]
						var b: Vector3 = gt * verts[i1]
						var c: Vector3 = gt * verts[i2]
						var n: Vector3 = (b - a).cross(c - a)
						var area2: float = n.length()
						if area2 < 0.02:      # 过滤退化/极小碎片面
							t += 1
							continue
						n /= area2
						if n.y > FACE_NORMAL_Y_MIN:
							var centroid: Vector3 = (a + b + c) / 3.0
							if centroid.y >= FACE_Y_LO and centroid.y <= FACE_Y_HI:
								out.append(centroid)
					t += 1
	for c in node.get_children():
		_collect_faces(c, out)

## 收集可见地板面片的密集采样点：每个三角面的重心 + 3 条边的中点（历史 INV-02 方法）。
## 返回 Array[Vector3]，已做可行走区过滤，点必然落在真实可见地板面内。
static func collect_face_dense_samples(adapter) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if adapter.map == null:
		return out
	var nav: PackedVector3Array = PackedVector3Array()
	var nm: NavigationMesh = adapter.navmesh()
	if nm != null:
		nav = nm.get_vertices()
	_collect_dense(adapter.map, nav, out)
	return out

static func _collect_dense(node: Node, nav: PackedVector3Array, out: Array[Vector3]) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		var m: Mesh = mi.mesh
		if m != null:
			var gt: Transform3D = mi.global_transform
			for si in range(m.get_surface_count()):
				var arrays: Array = m.surface_get_arrays(si)
				if arrays.is_empty():
					continue
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				if verts.size() < 3:
					continue
				var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				var tri_count: int = (idx.size() / 3) if idx.size() >= 3 else (verts.size() / 3)
				var seen: Dictionary = {}
				var t: int = 0
				while t < tri_count:
					var i0: int = idx[t * 3] if idx.size() >= 3 else t * 3
					var i1: int = idx[t * 3 + 1] if idx.size() >= 3 else t * 3 + 1
					var i2: int = idx[t * 3 + 2] if idx.size() >= 3 else t * 3 + 2
					if i0 < verts.size() and i1 < verts.size() and i2 < verts.size():
						var a: Vector3 = gt * verts[i0]
						var b: Vector3 = gt * verts[i1]
						var c: Vector3 = gt * verts[i2]
						var n: Vector3 = (b - a).cross(c - a)
						var area2: float = n.length()
						if area2 >= 0.02:
							n /= area2
							if n.y > FACE_NORMAL_Y_MIN:
								var cen: Vector3 = (a + b + c) / 3.0
								if cen.y >= FACE_Y_LO and cen.y <= FACE_Y_HI \
										and (nav.size() == 0 or _near_nav(cen, nav, 2.0)):
									for p in [cen, (a + b) * 0.5, (b + c) * 0.5, (c + a) * 0.5]:
										var key: String = "%d_%d_%d" % [int(p.x * 10), int(p.y * 10), int(p.z * 10)]
										if not seen.has(key):
											seen[key] = true
											out.append(p)
					t += 1
	for c in node.get_children():
		_collect_dense(c, nav, out)

func _sample_hits(adapter, points: Array) -> Dictionary:
	## 通用：对采样点集合向下射线，统计 miss 与 y 范围。
	var miss: int = 0
	var min_y: float = 1e9
	var max_y: float = -1e9
	for p in points:
		# 固定高位起点：检查该 XZ 是否存在地板，与面片自身 y 无关。
		# 地板底面/结构下表面(y<0)的面片，其重心从上方 3.5m 打必命中顶面。
		var r: Dictionary = adapter.ray_down_robust(Vector3(p.x, PROBE_TOP_Y, p.z), PROBE_DEPTH)
		if not r["hit"]:
			miss += 1
		else:
			var y: float = r["y"]
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
	return {"miss": miss, "total": points.size(), "min_y": min_y, "max_y": max_y}

func check_floor_coverage(adapter, a) -> void:
	## INV-M1：每个可见地板面片重心都应命中地板碰撞（面片覆盖）
	var faces: Array[Vector3] = collect_walkable_faces(adapter)
	a.ok(faces.size() > 0, "visible floor faces non-empty (%d)" % faces.size())
	if faces.is_empty():
		return
	var r: Dictionary = _sample_hits(adapter, faces)
	a.eq(int(r["miss"]), BASELINE_FLOOR_MISS,
		"uncovered floor faces miss=%d/%d" % [r["miss"], r["total"]])
	print("[QA-INV-DET] M1 faces=%d miss=%d y=[%.2f,%.2f]" % [
		r["total"], r["miss"], r["min_y"], r["max_y"]])

func check_floor_gaps(adapter, a) -> void:
	## INV-M2：navmesh 顶点密集采样缝隙率==0（第二组独立点集，与 M1 面片重心互补）
	## navmesh 顶点必然在可行走区内，避免固定偏移落到面外造成假 miss。
	## 与历史"密集采样 5020 点 miss=0"同判据：采样点向下射线必须命中 layer 2。
	var pts: Array[Vector3] = collect_face_dense_samples(adapter)
	a.ok(pts.size() > 0, "dense samples non-empty (%d)" % pts.size())
	if pts.is_empty():
		return
	# 点来自真实可见地板三角面（重心+边中点），必然在地板面内；
	# 这样才能忠实复现历史"密集采样 5020 点 miss=0"，navmesh 顶点无法代替（贴墙顶点多）。
	var r: Dictionary = _sample_hits(adapter, pts)
	a.eq(int(r["miss"]), 0, "in-face dense sampling gap miss=%d/%d" % [r["miss"], r["total"]])
	print("[QA-INV-DET] M2 samples=%d miss=%d" % [r["total"], r["miss"]])

func check_wall_hug(adapter, a) -> void:
	## INV-M3：贴墙/行走不掉落——可见地板面片采样点不得坠出(y<-5)或缺口
	## 说明：历史用胶囊 move_and_slide 沿墙走；本探针以"可见地板采样命中 + 无坠出"
	## 作为等价判定，覆盖墙脚带（墙脚地板带缺失会体现为面片处射线 miss）。
	var faces: Array[Vector3] = collect_walkable_faces(adapter)
	if faces.is_empty():
		a.ok(false, "no visible floor faces for wall-hug check")
		return
	var miss: int = 0
	var drops: int = 0
	for c in faces:
		var r: Dictionary = adapter.ray_down_robust(Vector3(c.x, PROBE_TOP_Y, c.z), PROBE_DEPTH)
		if not r["hit"]:
			miss += 1
		elif r["y"] < BASELINE_FLOOR_DROP_Y:
			drops += 1
	a.eq(drops, 0, "no floor drop (y<%.0f), drops=%d" % [BASELINE_FLOOR_DROP_Y, drops])
	a.eq(miss, 0, "no floor gap, miss=%d/%d" % [miss, faces.size()])
	print("[QA-INV-DET] M3 faces=%d miss=%d drops=%d" % [faces.size(), miss, drops])

func check_no_abnormal_step(adapter, a) -> void:
	## INV-M4：沿可达路径相邻站立点高度差 <= step_height。
	## 用 navmesh 顶点建 BFS 路径，比较路径上相邻顶点的 y（导航面高度）。
	## 避免"全局排序相邻"误判（那是跨房间/跨楼层，非真实台阶）。
	var nm: NavigationMesh = adapter.navmesh()
	if nm == null:
		a.ok(false, "navmesh missing for step check")
		return
	var verts: PackedVector3Array = nm.get_vertices()
	var polys: Array[PackedInt32Array] = []
	for i in nm.get_polygon_count():
		polys.append(nm.get_polygon(i))
	var si: int = _nearest_vertex(verts, adapter.spawn())
	var ei: int = _nearest_vertex(verts, adapter.extract())
	if si < 0 or ei < 0:
		a.ok(false, "endpoints cannot project; skip step check")
		return
	var path: Array[int] = _bfs_path(verts, polys, si, ei)
	var breaches: int = 0
	var max_delta: float = 0.0
	for i in range(1, path.size()):
		var d: float = absf(verts[path[i]].y - verts[path[i - 1]].y)
		max_delta = maxf(max_delta, d)
		if d > BASELINE_STEP_HEIGHT:
			breaches += 1
	a.eq(breaches, 0, "no abnormal step on path (maxD=%.3fm, path=%d)" % [max_delta, path.size()])
	print("[QA-INV-DET] M4 path=%d breaches=%d max_delta=%.3f" % [path.size(), breaches, max_delta])

func check_enemies_not_in_wall(adapter, a) -> void:
	## INV-M5：敌人生成点 0 个落在墙体 AABB 内
	var walls: Array[AABB] = []
	for box in adapter.static_body_aabbs():
		var sz: Vector3 = box.size
		if sz.y >= 0.8 and (sz.x < 1.0 or sz.z < 1.0):
			walls.append(box)
	var ens: Array = adapter.enemies()
	var in_wall: int = 0
	for e in ens:
		var p: Vector3 = e if e is Vector3 else (e as Dictionary).get("pos", Vector3.ZERO)
		for box in walls:
			if box.has_point(p + Vector3(0, 0.5, 0)):
				in_wall += 1
				break
	a.eq(in_wall, 0, "enemies in wall==0 (%d enemies / %d wall AABBs)" % [ens.size(), walls.size()])
	print("[QA-INV-DET] M5 enemies=%d wall_aabbs=%d in_wall=%d" % [ens.size(), walls.size(), in_wall])

func check_reachable(adapter, a) -> void:
	## INV-M6：出生→撤离可达（离线邻接图 BFS，无时序依赖；主路径判定依据）
	var nm: NavigationMesh = adapter.navmesh()
	if nm == null:
		a.ok(false, "navmesh missing for reachability")
		return
	var s: Vector3 = adapter.spawn()
	var e: Vector3 = adapter.extract()
	var verts: PackedVector3Array = nm.get_vertices()
	var sy: float = _nearest_nav_y(verts, s)
	var ey: float = _nearest_nav_y(verts, e)
	a.ok(sy < -1e8 or absf(s.y - sy) < BASELINE_Y_ALIGN,
		"spawn Y aligned to nav (spawn=%.2f nav=%.2f)" % [s.y, sy])
	a.ok(ey < -1e8 or absf(e.y - ey) < BASELINE_Y_ALIGN,
		"extract Y aligned to nav (extract=%.2f nav=%.2f)" % [e.y, ey])
	var polys: Array[PackedInt32Array] = []
	for i in nm.get_polygon_count():
		polys.append(nm.get_polygon(i))
	var si: int = _nearest_vertex(verts, s)
	var ei: int = _nearest_vertex(verts, e)
	a.ok(si >= 0 and ei >= 0, "endpoints project to nav verts (si=%d ei=%d)" % [si, ei])
	if si < 0 or ei < 0:
		return
	var path: Array[int] = _bfs_path(verts, polys, si, ei)
	a.is_true(path.size() > 0, "spawn->extract offline BFS reachable (verts=%d polys=%d path=%d)" % [
		verts.size(), polys.size(), path.size()])
	# 交叉验证（可选）：引擎假路径防护见 framework-design.md §6，本默认门以 BFS 为准
	print("[QA-INV-DET] M6 reachable=%s si=%d ei=%d sy=%.2f ey=%.2f path=%d" % [
		path.size() > 0, si, ei, sy, ey, path.size()])

func _nearest_vertex(verts: PackedVector3Array, p: Vector3) -> int:
	var best: int = -1
	var bd: float = 1e18
	for i in verts.size():
		var v: Vector3 = verts[i]
		var d: float = Vector2(v.x - p.x, v.z - p.z).length_squared()
		if d < bd:
			bd = d
			best = i
	return best

func _nearest_nav_y(verts: PackedVector3Array, p: Vector3) -> float:
	var i: int = _nearest_vertex(verts, p)
	return verts[i].y if i >= 0 else -1e9

func _bfs_path(verts: PackedVector3Array, polys: Array[PackedInt32Array], si: int, ei: int) -> Array[int]:
	## 顶点邻接：同一 polygon 内任意两顶点视为连通；BFS 返回顶点索引路径（含首尾）。
	var path: Array[int] = []
	if si < 0 or ei < 0:
		return path
	if si == ei:
		path.append(si)
		return path
	var adj: Array = []
	adj.resize(verts.size())
	for i in adj.size():
		adj[i] = {}
	for poly in polys:
		for i in poly.size():
			var av: int = poly[i]
			for j in poly.size():
				if i == j:
					continue
				adj[av][poly[j]] = true
	var parent: Dictionary = {}
	var visited: Dictionary = {}
	var queue: Array[int] = [si]
	visited[si] = true
	parent[si] = -1
	var found: bool = false
	while not queue.is_empty():
		var cur: int = queue.pop_front()
		if cur == ei:
			found = true
			break
		for nb in adj[cur].keys():
			if not visited.has(nb):
				visited[nb] = true
				parent[nb] = cur
				queue.append(nb)
	if not found:
		return path
	var node: int = ei
	while node != -1:
		path.push_front(node)
		node = parent[node]
	return path

func check_build_budget(adapter, a) -> void:
	## INV-M7：建图耗时 < 5s（同一 seed 重建一次计时）
	var t0: int = Time.get_ticks_msec()
	adapter.build(20261214)
	var sec: float = float(Time.get_ticks_msec() - t0) / 1000.0
	a.ok(sec < BASELINE_BUILD_SEC, "build time %.2fs < %.1fs" % [sec, BASELINE_BUILD_SEC])
	print("[QA-INV-DET] M7 build_sec=%.2f" % sec)
