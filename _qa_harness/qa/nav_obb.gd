extends RefCounted
## Task #9b：墙体判定从 AABB（轴对齐包围盒）升级为 OBB / 有向矩形（真实墙段）。
##
## 为什么要换（问题陈述，不是"想更精确"）：
##   旧判据 collect_walls() 用 StaticBody 合成 AABB，再用"y>=1.5 且 至少一水平维<1.0"筛墙。
##   一条 45 度斜墙的长度 5m、厚 0.3m，旋转后 AABB 的两水平维都 ~3.7m >= 1.0，
##   于是**整条斜墙被筛掉**——导航边横穿它也不会被计数。这是"漏"。
##   反方向：被留下的墙，AABB 是真实脚印的外包（更胖），可能把"擦着墙走"误判成穿透。这是"虚"。
##   换成墙段(OBB)后两头都收敛：斜墙能进集合，且判据按真实厚度。
##
## 本模块只读 artifact 的墙段（契约 v2.1 wall_segments 的字段），不碰产品代码。
## 输出字符串保持 ASCII（PowerShell 5.1 GBK 解码坑）。
## 通过 preload 引用，无 class_name。

const NavWalls = preload("res://_qa_harness/qa/nav_walls.gd")

## 与 nav_walls.gd 保持同一语义的常量（同一判据、不另立阈值）
const WALL_MIN_HEIGHT: float = 1.5     # 挡人墙的高度下限（箱子/掩体约 0.89m）
const WALL_MAX_THIN: float = 1.0       # 厚度上限：薄构件才是"墙"而非体块
const WALL_TOLERANCE: float = 0.05     # 脚印内缩：贴边/擦过不算穿透，真穿过才算
const AGENT_BODY_LO: float = 0.1
const AGENT_BODY_HI: float = 1.8


## 把 artifact 的墙段（{a,b,bottom,top,thickness}）筛成"挡人墙"集合。
## 筛选改用**真实厚度**而不是 AABB 维度——这正是斜墙不再被误删的关键。
static func collect(segments: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for seg in segments:
		var d: Dictionary = seg
		var bottom: float = float(d["bottom"])
		var top: float = float(d["top"])
		var thickness: float = float(d.get("thickness", 0.3))
		var a: Vector3 = d["a"]
		var b: Vector3 = d["b"]
		var len_xz: float = Vector2(b.x - a.x, b.z - a.z).length()
		if len_xz < 0.05:
			continue                       # 退化段（烘焙侧已剔除，这里再兜一次）
		if top - bottom < WALL_MIN_HEIGHT:
			continue                       # 矮构件不当墙（与旧判据同阈值）
		if thickness >= WALL_MAX_THIN:
			continue                       # 厚体块不是薄墙
		var w: Dictionary = {"a": a, "b": b, "bottom": bottom, "top": top,
				"thickness": thickness, "len": len_xz}
		# broadphase：预存墙脚印的 xz 包围盒，避免"每条边 × 每堵墙"全量 slab 计算
		# （实测无 broadphase 时全量跑要 145s；有它回到十几秒）。
		w["bx0"] = minf(a.x, b.x) - thickness * 0.5
		w["bx1"] = maxf(a.x, b.x) + thickness * 0.5
		w["bz0"] = minf(a.z, b.z) - thickness * 0.5
		w["bz1"] = maxf(a.z, b.z) + thickness * 0.5
		out.append(w)
	return out


## 该墙是否挡住"站在 nav_y 平面上的人"（与 nav_walls.blocks_at_y 同语义）。
static func blocks_at_y(nav_y: float, w: Dictionary) -> bool:
	var lo: float = nav_y + AGENT_BODY_LO
	var hi: float = nav_y + AGENT_BODY_HI
	return float(w["top"]) > lo and float(w["bottom"]) < hi


## 墙长（沿轴 xz 长度）：优先用 collect() 预存的 len，裸墙段就地算一次。
static func _wall_len(w: Dictionary) -> float:
	var cached: float = float(w.get("len", 0.0))
	if cached > 0.0:
		return cached
	var a: Vector3 = w["a"]
	var b: Vector3 = w["b"]
	return Vector2(b.x - a.x, b.z - a.z).length()


## 世界点 -> 墙局部 2D 坐标 (沿墙轴 s, 垂直墙轴 t)。
## 轴 = a->b 的单位向量（xz），t 方向 = 轴旋转 90 度。t=0 是墙中线。
static func _to_local(p: Vector3, w: Dictionary) -> Vector2:
	var a: Vector3 = w["a"]
	var b: Vector3 = w["b"]
	var ln: float = _wall_len(w)
	var ux: float = (b.x - a.x) / ln
	var uz: float = (b.z - a.z) / ln
	var dx: float = p.x - a.x
	var dz: float = p.z - a.z
	return Vector2(dx * ux + dz * uz, -dx * uz + dz * ux)


## 线段是否"真正穿过"墙实体（OBB）。
## 语义与 AABB 版一致：两端必须在墙中线两侧（真跨越），且线段与内缩后的脚印矩形相交；
## 端点落在墙内（导航顶点天然贴墙）不算穿透。
static func seg_pierces(a: Vector3, b: Vector3, w: Dictionary, tol: float = WALL_TOLERANCE) -> bool:
	if not (blocks_at_y(a.y, w) or blocks_at_y(b.y, w)):
		return false
	var ln: float = _wall_len(w)
	var half: float = float(w["thickness"]) * 0.5
	var lo_s: float = tol
	var hi_s: float = ln - tol
	var lo_t: float = -half + tol
	var hi_t: float = half - tol
	if hi_s <= lo_s or hi_t <= lo_t:
		return false
	var pa: Vector2 = _to_local(a, w)
	var pb: Vector2 = _to_local(b, w)
	# 两端都在脚印内（如导航边贴着墙身走）不算穿透
	if _inside(pa, lo_s, hi_s, lo_t, hi_t) or _inside(pb, lo_s, hi_s, lo_t, hi_t):
		return false
	# 必须真的跨越墙体：两端分居中线两侧
	if not ((pa.y < 0.0 and pb.y > 0.0) or (pa.y > 0.0 and pb.y < 0.0)):
		return false
	return _seg_rect(pa, pb, lo_s, hi_s, lo_t, hi_t)

static func _inside(p: Vector2, lo_s: float, hi_s: float, lo_t: float, hi_t: float) -> bool:
	return p.x > lo_s and p.x < hi_s and p.y > lo_t and p.y < hi_t


## 2D 线段-矩形相交（slab 法），在墙局部坐标系里。
static func _seg_rect(pa: Vector2, pb: Vector2, lo_s: float, hi_s: float,
		lo_t: float, hi_t: float) -> bool:
	var d: Vector2 = pb - pa
	var tmin: float = 0.0
	var tmax: float = 1.0
	for axis in 2:
		var origin: float = pa[axis]
		var dir: float = d[axis]
		var lo: float = lo_s if axis == 0 else lo_t
		var hi: float = hi_s if axis == 0 else hi_t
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


## 点到墙脚印的 xz 真实距离（局部坐标 clamp 后回算欧氏距离）。不挡人返回 -1。
static func min_gap(p: Vector3, walls: Array[Dictionary]) -> float:
	var best: float = 1e18
	for w in walls:
		if not blocks_at_y(p.y, w):
			continue
		var q: Vector2 = _to_local(p, w)
		var half: float = float(w["thickness"]) * 0.5
		var cs: float = clampf(q.x, 0.0, _wall_len(w))
		var ct: float = clampf(q.y, -half, half)
		var d: float = (q - Vector2(cs, ct)).length()
		if d < best:
			best = d
	return best if best < 1e17 else -1.0


## 网格索引：把"每条边 x 每堵墙"的 4600 万次比较降到按格取候选。
## 实测必要性：无索引时单轮 OBB 判定 >5 分钟（GDScript 字典访问成本高），
## 有索引后回到十几秒级——门必须跑得够快，否则没人会在提交前跑它。
const CELL: float = 8.0

static func build_index(walls: Array[Dictionary]) -> Dictionary:
	var idx: Dictionary = {}
	for i in walls.size():
		var w: Dictionary = walls[i]
		var gx0: int = int(floorf(float(w["bx0"]) / CELL))
		var gx1: int = int(floorf(float(w["bx1"]) / CELL))
		var gz0: int = int(floorf(float(w["bz0"]) / CELL))
		var gz1: int = int(floorf(float(w["bz1"]) / CELL))
		for gx in range(gx0, gx1 + 1):
			for gz in range(gz0, gz1 + 1):
				var k: String = "%d_%d" % [gx, gz]
				if idx.has(k):
					idx[k].append(i)
				else:
					idx[k] = [i]
	return idx

## 取与给定 xz 包围盒相交的格子的墙候选（可能重复，调用方自行去重）。
static func _candidates(idx: Dictionary, x0: float, x1: float, z0: float, z1: float) -> Array:
	var out: Array = []
	var gx0: int = int(floorf(x0 / CELL))
	var gx1: int = int(floorf(x1 / CELL))
	var gz0: int = int(floorf(z0 / CELL))
	var gz1: int = int(floorf(z1 / CELL))
	for gx in range(gx0, gx1 + 1):
		for gz in range(gz0, gz1 + 1):
			var k: String = "%d_%d" % [gx, gz]
			if idx.has(k):
				out.append_array(idx[k])
	return out


## 统计 navmesh 的边穿墙数。返回 {count, samples, y_min, y_max, gap_min, mids, edges}。
## edges 只在 debug_edges=true 时收集（供"AABB 抓到的边，OBB 必须也抓到"的包含性检查）。
static func count_nav_edges(nm: NavigationMesh, walls: Array[Dictionary],
		debug_limit: int = 0, collect_edges: bool = false) -> Dictionary:
	if nm == null:
		return {"count": -1, "samples": [], "y_min": 0.0, "y_max": 0.0,
				"gap_min": -1.0, "mids": PackedVector3Array(), "edges": []}
	var verts: PackedVector3Array = nm.get_vertices()
	var n: int = 0
	var y_min: float = 1e18
	var y_max: float = -1e18
	var gap_min: float = 1e18
	var mids: PackedVector3Array = PackedVector3Array()
	var samples: Array[String] = []
	var edges: Array = []
	var idx: Dictionary = build_index(walls)
	var seen_w: Dictionary = {}
	for pi in nm.get_polygon_count():
		var poly: PackedInt32Array = nm.get_polygon(pi)
		for i in poly.size():
			var a: Vector3 = verts[poly[i]]
			var b: Vector3 = verts[poly[(i + 1) % poly.size()]]
			var ex0: float = minf(a.x, b.x)
			var ex1: float = maxf(a.x, b.x)
			var ez0: float = minf(a.z, b.z)
			var ez1: float = maxf(a.z, b.z)
			seen_w.clear()
			for wi in _candidates(idx, ex0, ex1, ez0, ez1):
				if seen_w.has(wi):
					continue
				seen_w[wi] = true
				var w: Dictionary = walls[wi]
				if ex1 < float(w["bx0"]) or ex0 > float(w["bx1"]):
					continue
				if ez1 < float(w["bz0"]) or ez0 > float(w["bz1"]):
					continue
				if seg_pierces(a, b, w):
					n += 1
					mids.append((a + b) * 0.5)
					y_min = minf(y_min, minf(a.y, b.y))
					y_max = maxf(y_max, maxf(a.y, b.y))
					var ga: float = min_gap(a, walls)
					var gb: float = min_gap(b, walls)
					if ga >= 0.0:
						gap_min = minf(gap_min, ga)
					if gb >= 0.0:
						gap_min = minf(gap_min, gb)
					if collect_edges:
						edges.append({"a": a, "b": b, "wall": wi})
					if samples.size() < debug_limit:
						samples.append("edge_len=%.2f a=(%.1f,%.1f,%.1f) b=(%.1f,%.1f,%.1f) wall_len=%.2f th=%.2f y=[%.2f,%.2f]" % [
							a.distance_to(b), a.x, a.y, a.z, b.x, b.y, b.z,
							float(w["len"]), float(w["thickness"]), float(w["bottom"]), float(w["top"])])
					break
	if n == 0:
		y_min = 0.0
		y_max = 0.0
		gap_min = -1.0
	return {"count": n, "samples": samples, "y_min": y_min if n > 0 else 0.0,
			"y_max": y_max, "gap_min": gap_min, "mids": mids, "edges": edges}


## 路径线段穿墙数（BFS 路径已插值），语义同 nav_walls.count_path_segments_crossing_wall。
static func count_path_segments(pts: Array[Vector3], walls: Array[Dictionary]) -> int:
	var n: int = 0
	var idx: Dictionary = build_index(walls)
	var seen_w: Dictionary = {}
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		var ex0: float = minf(a.x, b.x)
		var ex1: float = maxf(a.x, b.x)
		var ez0: float = minf(a.z, b.z)
		var ez1: float = maxf(a.z, b.z)
		seen_w.clear()
		for wi in _candidates(idx, ex0, ex1, ez0, ez1):
			if seen_w.has(wi):
				continue
			seen_w[wi] = true
			var w: Dictionary = walls[wi]
			if ex1 < float(w["bx0"]) or ex0 > float(w["bx1"]):
				continue
			if ez1 < float(w["bz0"]) or ez0 > float(w["bz1"]):
				continue
			if seg_pierces(a, b, w):
				n += 1
				break
	return n


## 用旧 AABB 判据列出穿透边（供包含性检查：AABB 抓到的边，OBB 必须也抓到）。
## 同样必须带索引：1558 墙 x 29874 边 = 4600 万次 slab，实测会把整轮跑到超时。
static func aabb_piercing_edges(nm: NavigationMesh, aabb_walls: Array[AABB]) -> Array:
	var out: Array = []
	if nm == null:
		return out
	var idx: Dictionary = {}
	for i in aabb_walls.size():
		var box: AABB = aabb_walls[i]
		var gx0: int = int(floorf(box.position.x / CELL))
		var gx1: int = int(floorf((box.position.x + box.size.x) / CELL))
		var gz0: int = int(floorf(box.position.z / CELL))
		var gz1: int = int(floorf((box.position.z + box.size.z) / CELL))
		for gx in range(gx0, gx1 + 1):
			for gz in range(gz0, gz1 + 1):
				var k: String = "%d_%d" % [gx, gz]
				if idx.has(k):
					idx[k].append(i)
				else:
					idx[k] = [i]
	var verts: PackedVector3Array = nm.get_vertices()
	var seen_b: Dictionary = {}
	for pi in nm.get_polygon_count():
		var poly: PackedInt32Array = nm.get_polygon(pi)
		for i in poly.size():
			var a: Vector3 = verts[poly[i]]
			var b: Vector3 = verts[poly[(i + 1) % poly.size()]]
			var ex0: float = minf(a.x, b.x)
			var ex1: float = maxf(a.x, b.x)
			var ez0: float = minf(a.z, b.z)
			var ez1: float = maxf(a.z, b.z)
			seen_b.clear()
			for bi in _candidates(idx, ex0, ex1, ez0, ez1):
				if seen_b.has(bi):
					continue
				seen_b[bi] = true
				var box: AABB = aabb_walls[bi]
				if NavWalls.seg_pierces_wall(a, b, box):
					out.append({"a": a, "b": b})
					break
	return out
