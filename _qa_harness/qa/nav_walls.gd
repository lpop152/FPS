extends RefCounted
## 导航层不变量：INV-06 路径不穿墙 / INV-08 导航与墙一致（framework-design.md §6）。
## 复用 MapProbeAdapter 的 StaticBody AABB 与 navmesh；BFS 自包含、无时序依赖。
## 输出字符串保持 ASCII（PowerShell 5.1 GBK 解码坑）。
## 通过 preload 引用，无 class_name。

const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")

## 墙 body 的固定容器名（契约 v2.1 §1.4）：artifact 来源时墙只从这里收，
## 不再全图扫 "layer2 + BoxShape3D"——否则 ArtifactFloor 与将来的箱子碰撞会把判据污染。
const WALLS_CONTAINER: String = "ArtifactWalls"

## yaw 最短弧比较：atan2 值域 (-pi, pi]，引擎 rotation.y 读回也会归一化，
## 直接 is_equal_approx 可能因差 2*pi 假失败（契约 v2.1 §1.4）。
static func yaw_equal(a: float, b: float, eps: float = 1e-4) -> bool:
	var d: float = fposmod(a - b + PI, TAU) - PI
	return absf(d) < eps

## 墙 AABB 定义：竖直阻挡结构（真实墙/隔断/高柱），排除箱子/掩体/地板/天花板/大壳件。
##   判据：y 高度 >= 1.5m 且 至少一个水平维度 < 1.0m。
## 高度下限 1.5m 的依据：RoomGenerator 真实墙 AABB 高 4.2m，而箱子/掩体高约 0.8~0.9m
## （诊断实测 sz.y=0.89 的箱子被旧阈值 0.8 误判为墙，导致程序图 24 条"跨掩体"边假阳性）；
## 1.5m 是"阻挡通行/视线的墙"的合理下限，且高于玩家掩体蹲伏高度。
## 粗大壳件(70x70x29 隧道壳)因两水平维都 >=1m 被排除——AABB 近似下的已知局限。
const WALL_MIN_HEIGHT: float = 1.5
const WALL_MAX_THIN: float = 1.0
## 穿墙判定容差：线段须"真正穿过墙实体"才算穿墙，贴边/端点接触不计。
## 关键背景（2026-12-14 诊断）：程序图 RoomGenerator 的墙 AABB 从 y=-2.1 起（含地基）、
## 高 4.2m，且导航网格未 carved，nav 顶点天然落在墙中心线/贴边——用"点是否在 AABB 内"
## 会把贴边顶点全误判为穿墙（实测 120/373）。故改用"线段-AABB 相交"判据：
## 只有路径线段真正横穿墙实体（AABB 内缩 0.05m 后仍相交）才算穿墙，语义正确、阈值不放大。
const WALL_TOLERANCE: float = 0.05
const PATH_INTERP_STEP: float = 0.5
## 墙体对"站在导航面上的人"的阻挡判定，不能只看导航平面那一个 y 点。
## 关键背景（2026-12-14 实测）：地铁 artifact 墙 AABB 为 y=[-0.000, 29.03]，
## 而 artifact 导航面在 y=-0.25（地板顶面低墙脚 25cm）。若要求"墙 AABB 的 y 段覆盖
## 导航点 y"，METRO 上覆盖数为 0/1558 —— 所有 3D slab 相交恒 false，INV-06/INV-08
## 变成**空过假 PASS**（同批 PROC 墙跨 -2.1~4.2 才掩盖了这个漏洞）。
## 正确语义：墙是否挡住一个站在该导航面上的人形占位体（0.1m~1.8m 高）。
## 墙的 y 段与人形占位体 y 段相交即视为阻挡；这既不放大阈值（仍是实体相交），
## 也不会因 25cm 建模缝隙而漏判。
const AGENT_BODY_LO: float = 0.1
const AGENT_BODY_HI: float = 1.8

## 该墙在"站在 nav_y 平面上的人"的占位高度范围内是否构成阻挡。
static func blocks_at_y(nav_y: float, box: AABB) -> bool:
	var lo: float = nav_y + AGENT_BODY_LO
	var hi: float = nav_y + AGENT_BODY_HI
	return box.position.y + box.size.y > lo and box.position.y < hi

## 墙选择器：artifact 来源优先只读 WALLS_CONTAINER（契约 v2.1 §1.4），
## 容器不存在（程序图 / 旧代码）时回退全图 layer2 收集。返回实际用的选择器名，供输出留痕。
static func wall_selector(adapter) -> String:
	if adapter == null or adapter.map == null:
		return "none"
	if adapter.map.get_node_or_null(WALLS_CONTAINER) != null:
		return WALLS_CONTAINER
	return "legacy_global"

static func collect_walls(adapter) -> Array[AABB]:
	var walls: Array[AABB] = []
	var raw: Array[AABB] = []
	var c: Node = adapter.map.get_node_or_null(WALLS_CONTAINER) if adapter.map != null else null
	if c != null:
		# artifact 来源：墙体系只存在于该容器，不扫全图（避免 ArtifactFloor / 箱子碰撞污染）。
		raw = adapter.static_body_aabbs_in(c, MapProbeAdapter.FLOOR_LAYER)
	else:
		raw = adapter.static_body_aabbs(MapProbeAdapter.FLOOR_LAYER)
	# 只取物理上真的挡人的 body（layer 2）。被停用的 layer 0 原始 GLB 碰撞体不算墙，
	# 详见 MapProbeAdapter.static_body_aabbs() 的注释（2026-12-14 归因证据）。
	for box in raw:
		var sz: Vector3 = box.size
		if sz.y >= WALL_MIN_HEIGHT and (sz.x < WALL_MAX_THIN or sz.z < WALL_MAX_THIN):
			walls.append(box)
	return walls

## L3 对拍输入：从容器读每个墙 body 的实际几何。
## 结构（MetroMap._build_artifact_walls）：StaticBody3D(Wall<i>) > CollisionShape3D，
## 位置/朝向/尺寸都挂在 CollisionShape3D 上（body 本身在原点），所以读 col 而不是 body。
static func wall_body_specs_from_scene(map) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if map == null:
		return out
	var c: Node = map.get_node_or_null(WALLS_CONTAINER)
	if c == null:
		return out
	for child in c.get_children():
		if not (child is StaticBody3D):
			continue
		var body: StaticBody3D = child
		var col: CollisionShape3D = null
		for cc in body.get_children():
			if cc is CollisionShape3D:
				col = cc as CollisionShape3D
				break
		if col == null or not (col.shape is BoxShape3D):
			continue
		out.append({
			"name": String(body.name),
			"pos": col.position,
			"yaw": col.rotation.y,
			"size": (col.shape as BoxShape3D).size,
		})
	return out

## 点是否"深入"墙体内：xz 落在墙脚印内缩 tol 的范围内，且该墙挡住站在该点高度的人。
static func point_deep_in_wall(p: Vector3, walls: Array[AABB], tol: float = WALL_TOLERANCE) -> bool:
	for box in walls:
		var mn: Vector3 = box.position + Vector3(tol, 0.0, tol)
		var mx: Vector3 = box.position + box.size - Vector3(tol, 0.0, tol)
		if mn.x >= mx.x or mn.z >= mx.z:
			continue
		if not blocks_at_y(p.y, box):
			continue
		if p.x > mn.x and p.x < mx.x and p.z > mn.z and p.z < mx.z:
			return true
	return false

## 线段"真正横穿"墙实体：xz 上穿过墙脚印、且两端分居墙体两侧；y 上按人形占位体判阻挡。
static func seg_pierces_wall(a: Vector3, b: Vector3, box: AABB, tol: float = WALL_TOLERANCE) -> bool:
	if not (blocks_at_y(a.y, box) or blocks_at_y(b.y, box)):
		return false
	var mn: Vector3 = box.position + Vector3(tol, 0.0, tol)
	var mx: Vector3 = box.position + box.size - Vector3(tol, 0.0, tol)
	if mn.x >= mx.x or mn.z >= mx.z:
		return false
	# 两端都在墙脚印内（如导航边在墙身内部）不算穿透
	var a_in: bool = _point_in_box_xz(a, mn, mx)
	var b_in: bool = _point_in_box_xz(b, mn, mx)
	if a_in or b_in:
		return false
	# 两端必须分居墙的某一条 xz 中心带两侧（真正跨越墙体）
	var cx: float = (mn.x + mx.x) * 0.5
	var cz: float = (mn.z + mx.z) * 0.5
	var crosses_x: bool = (a.x < cx and b.x > cx) or (a.x > cx and b.x < cx)
	var crosses_z: bool = (a.z < cz and b.z > cz) or (a.z > cz and b.z < cz)
	if not (crosses_x or crosses_z):
		return false
	# 真正的线段-墙脚印相交（xz slab）
	return seg_intersects_wall_xz(a, b, box, tol)

static func _point_in_box_xz(p: Vector3, mn: Vector3, mx: Vector3) -> bool:
	return p.x > mn.x and p.x < mx.x and p.z > mn.z and p.z < mx.z

## 线段是否穿过墙脚印内部（xz slab 法）。脚印先内缩 tol，贴边/端点接触不算穿。
static func seg_intersects_wall_xz(a: Vector3, b: Vector3, box: AABB, tol: float = WALL_TOLERANCE) -> bool:
	var mn: Vector3 = box.position + Vector3(tol, 0.0, tol)
	var mx: Vector3 = box.position + box.size - Vector3(tol, 0.0, tol)
	if mn.x >= mx.x or mn.z >= mx.z:
		return false
	var d: Vector3 = b - a
	var tmin: float = 0.0
	var tmax: float = 1.0
	for axis in [0, 2]:
		var origin: float = a[axis]
		var dir: float = d[axis]
		var lo: float = mn[axis]
		var hi: float = mx[axis]
		if absf(dir) < 1e-6:
			if origin < lo or origin > hi:
				return false
		else:
			var t1: float = (lo - origin) / dir
			var t2: float = (hi - origin) / dir
			if t1 > t2:
				var tmp: float = t1
				t1 = t2
				t2 = tmp
			tmin = maxf(tmin, t1)
			tmax = minf(tmax, t2)
			if tmin > tmax:
				return false
	return true

## 路径线段穿墙计数：对插值后的路径相邻点连线段，检测是否穿墙。
## 用子段（非原始长边）以保证覆盖；返回穿过墙的线段数。
static func count_path_segments_crossing_wall(pts: Array[Vector3], walls: Array[AABB]) -> int:
	## 复用已算好的路径点，避免重复 BFS。用线段 XZ 包围盒预筛墙，再做 slab 相交。
	var n: int = 0
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		var seg_min_x: float = minf(a.x, b.x)
		var seg_max_x: float = maxf(a.x, b.x)
		var seg_min_z: float = minf(a.z, b.z)
		var seg_max_z: float = maxf(a.z, b.z)
		for box in walls:
			# broadphase：线段 XZ 包围盒须与墙 XZ 包围盒重叠
			if seg_max_x < box.position.x or seg_min_x > box.position.x + box.size.x:
				continue
			if seg_max_z < box.position.z or seg_min_z > box.position.z + box.size.z:
				continue
			if seg_pierces_wall(a, b, box):
				n += 1
				break
	return n

## 导航多边形边穿墙计数：navmesh 每个 polygon 的边若横穿墙实体则计数（INV-08）。
## 返回 Dictionary：{"count", "samples", "y_min", "y_max", "gap_min"}
## y_min/y_max = 穿透边 y 取值范围（确认是否集中在某一层）。
## gap_min = 穿透边两端的"到最近墙 xz 间隙"的最小值——用于判定机制：
##   若 gap_min 明显 >= 烘焙 clearance（0.5m），说明烘焙是"按 cell 角点距离裁 cell"，
##   cell 四角离墙都够远，但墙从 cell 内部斜穿/中线穿过 -> 边跨墙；
##   若 gap_min 很小，说明导航顶点本身贴墙，是另一类问题。
static func count_nav_edges_crossing_wall(adapter, walls: Array[AABB], debug_limit: int = 0) -> Dictionary:
	return count_mesh_edges_crossing_wall(adapter.navmesh(), walls, debug_limit)

## 对任意 NavigationMesh 做同样的边穿墙统计（供 artifact vs 旧 carved 导航 A/B 对照）。
static func count_mesh_edges_crossing_wall(nm: NavigationMesh, walls: Array[AABB], debug_limit: int = 0) -> Dictionary:
	if nm == null:
		return {"count": -1, "samples": [], "y_min": 0.0, "y_max": 0.0, "gap_min": -1.0}
	var verts: PackedVector3Array = nm.get_vertices()
	var n: int = 0
	var y_min: float = 1e18
	var y_max: float = -1e18
	var gap_min: float = 1e18
	var mids: PackedVector3Array = PackedVector3Array()
	var samples: Array[String] = []
	for pi in nm.get_polygon_count():
		var poly: PackedInt32Array = nm.get_polygon(pi)
		for i in poly.size():
			var a: Vector3 = verts[poly[i]]
			var b: Vector3 = verts[poly[(i + 1) % poly.size()]]
			var seg_min_x: float = minf(a.x, b.x)
			var seg_max_x: float = maxf(a.x, b.x)
			var seg_min_z: float = minf(a.z, b.z)
			var seg_max_z: float = maxf(a.z, b.z)
			for box in walls:
				if seg_max_x < box.position.x or seg_min_x > box.position.x + box.size.x:
					continue
				if seg_max_z < box.position.z or seg_min_z > box.position.z + box.size.z:
					continue
				if seg_pierces_wall(a, b, box):
					n += 1
					mids.append((a + b) * 0.5)
					y_min = minf(y_min, minf(a.y, b.y))
					y_max = maxf(y_max, maxf(a.y, b.y))
					var ga: float = min_gap_xz(a, walls)
					var gb: float = min_gap_xz(b, walls)
					if ga >= 0.0:
						gap_min = minf(gap_min, ga)
					if gb >= 0.0:
						gap_min = minf(gap_min, gb)
					var slen: float = a.distance_to(b)
					if samples.size() < debug_limit:
						samples.append("edge_len=%.2f a=(%.1f,%.1f,%.1f) b=(%.1f,%.1f,%.1f) wall_sz=(%.2f,%.2f,%.2f) wall_y=[%.2f,%.2f]" % [
							slen, a.x, a.y, a.z, b.x, b.y, b.z,
							box.size.x, box.size.y, box.size.z,
							box.position.y, box.position.y + box.size.y])
					break
	if n == 0:
		y_min = 0.0
		y_max = 0.0
		gap_min = -1.0
	return {"count": n, "samples": samples, "y_min": y_min, "y_max": y_max,
			"gap_min": gap_min, "mids": mids}

## 点到最近墙 AABB 的 xz 水平间隙（只算"挡住站在该点高度的人"的墙）。无墙覆盖返回 -1。
static func min_gap_xz(p: Vector3, walls: Array[AABB]) -> float:
	var best: float = 1e18
	for box in walls:
		# broadphase：xz 包围盒 10m 内才细算
		var bx0: float = box.position.x
		var bx1: float = box.position.x + box.size.x
		var bz0: float = box.position.z
		var bz1: float = box.position.z + box.size.z
		var dx: float = maxf(maxf(bx0 - p.x, p.x - bx1), 0.0)
		var dz: float = maxf(maxf(bz0 - p.z, p.z - bz1), 0.0)
		if dx * dx + dz * dz > 100.0:
			continue
		if not blocks_at_y(p.y, box):
			continue
		var nx: float = clampf(p.x, bx0, bx1)
		var nz: float = clampf(p.z, bz0, bz1)
		var d: float = Vector2(p.x - nx, p.z - nz).length()
		best = minf(best, d)
	return best if best < 1e17 else -1.0

## BFS 路径点（世界坐标）：从 spawn 最近顶点到 extract 最近顶点，沿途按 PATH_INTERP_STEP 插值。
static func bfs_path_points(adapter) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var nm: NavigationMesh = adapter.navmesh()
	if nm == null:
		return out
	var verts: PackedVector3Array = nm.get_vertices()
	var polys: Array[PackedInt32Array] = []
	for i in nm.get_polygon_count():
		polys.append(nm.get_polygon(i))
	var si: int = _nearest_vertex(verts, adapter.spawn())
	var ei: int = _nearest_vertex(verts, adapter.extract())
	if si < 0 or ei < 0:
		return out
	var idx_path: Array[int] = _bfs(verts, polys, si, ei)
	if idx_path.is_empty():
		return out
	# 先在顶点路径上直接取点
	for idx in idx_path:
		out.append(verts[idx])
	# 再对相邻顶点插值，捕捉长边跨墙
	var dense: Array[Vector3] = []
	for i in range(1, idx_path.size()):
		var a: Vector3 = verts[idx_path[i - 1]]
		var b: Vector3 = verts[idx_path[i]]
		var seg: float = a.distance_to(b)
		var steps: int = maxi(1, int(ceil(seg / PATH_INTERP_STEP)))
		for s in range(steps):
			dense.append(a.lerp(b, float(s) / float(steps)))
	dense.append(verts[idx_path[idx_path.size() - 1]])
	return dense

static func _nearest_vertex(verts: PackedVector3Array, p: Vector3) -> int:
	var best: int = -1
	var bd: float = 1e18
	for i in verts.size():
		var v: Vector3 = verts[i]
		var d: float = Vector2(v.x - p.x, v.z - p.z).length_squared()
		if d < bd:
			bd = d
			best = i
	return best

static func _bfs(verts: PackedVector3Array, polys: Array[PackedInt32Array], si: int, ei: int) -> Array[int]:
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

## INV-06：路径点穿墙数（应 == 0）
static func count_path_points_in_wall(adapter, walls: Array[AABB]) -> int:
	var pts: Array[Vector3] = bfs_path_points(adapter)
	var n: int = 0
	for p in pts:
		if point_deep_in_wall(p, walls):
			n += 1
	return n

## INV-08：导航顶点穿墙数（应 == 0）
static func count_nav_vertices_in_wall(adapter, walls: Array[AABB]) -> int:
	var nm: NavigationMesh = adapter.navmesh()
	if nm == null:
		return -1
	var n: int = 0
	for v in nm.get_vertices():
		if point_deep_in_wall(v, walls):
			n += 1
	return n
