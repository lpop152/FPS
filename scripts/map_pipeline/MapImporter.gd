extends RefCounted
## 统一地图导入器（Stage 1 影子阶段：只生成产物，不接运行时）。
## 从任意场景的 MeshInstance3D 三角面，按几何属性分类并派生单一权威产物 MapArtifact：
##   FLOOR 面 + 墙脚投影带 -> walkable（顶面向上三角网，共享顶点，无外扩）
##   WALL 面 -> walls（墙段，供出生点过滤 / 射线）
##   walkable -> nav_mesh（正向烘焙，墙从未进入，无需挖空）
## 这样把旧 MetroMap 的 R3/R4/R5 三类地板补丁内建为一条算法（ADR-001/002/003）。
##
## 注意：--script 模式不初始化 autoload，也不保证 class_name 缓存已刷新，
## 故内部一律用 load() 拿脚本引用，类型标注用基类，不依赖 class_name 解析。

const FLOOR: int = 0
const WALL: int = 1
const TRIM: int = 2
## 反向地板修补的候选高度带（P0，team-lead 批准的最小口径）：只收地面层 cy∈[-0.5,0.5]，
## 不收 y≈2.0 的平台缝等（那属于玩法语义改动，不是回归修复）。
const INVERTED_FLOOR_BAND: Vector2 = Vector2(-0.5, 0.5)

var _cfg: Resource
var _cfg_script: Script


func import_scene(scene_path: String, cfg: Resource) -> Resource:
	_cfg = cfg
	_cfg_script = cfg.get_script() as Script
	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		push_error("MapImporter: cannot load scene %s" % scene_path)
		return null
	var root: Node = packed.instantiate()
	# 必须入树，global_transform 才反映真实世界坐标（沿用旧代码经验）
	var holder: Node3D = Node3D.new()
	var mainloop: MainLoop = Engine.get_main_loop()
	(mainloop as SceneTree).root.add_child(holder)
	holder.add_child(root)
	# add_child 后 global_transform 立即反映世界坐标（同 metro_bake_nav.gd）

	var cfgd: Dictionary = _cfg_dict()
	var floor_normal_min: float = float(cfgd.get("floor_normal_min", 0.75))
	var wall_normal_max: float = float(cfgd.get("wall_normal_max", 0.45))
	var wall_min_height: float = float(cfgd.get("wall_min_height", 0.80))
	var min_tri_area: float = float(cfgd.get("min_tri_area", 0.02))
	var band: Vector2 = cfgd.get("height_band", Vector2(-0.5, 2.7))
	var snap_eps: float = float(cfgd.get("layer_snap_epsilon", 0.15))

	# 1) 提取 + 分类世界空间三角面（朝下水平面单独收进 inverted_candidates，交 3c 反向地板修补）
	var inverted_candidates: Array[Dictionary] = []
	var tris: Array[Dictionary] = _extract_triangles(root, floor_normal_min,
			wall_normal_max, wall_min_height, min_tri_area, band, inverted_candidates)

	# 2) 高度聚类（FLOOR 面的 y 吸附成层）
	var height_layers: Array[float] = _cluster_heights(tris, snap_eps)

	# 3) walkable = FLOOR 面三角网 + 墙脚投影带（内建 R3/R4/R5）
	var foot_width: float = float(cfgd.get("wall_foot_width", 1.8))
	var foot_min_run: float = float(cfgd.get("wall_foot_min_run", 0.5))
	var floor_y: float = _base_floor_y(height_layers, tris)
	var walkable: PackedVector3Array = PackedVector3Array()
	var floor_count: int = 0
	for t in tris:
		if int(t["tag"]) == FLOOR:
			walkable.append(t["a"])
			walkable.append(t["b"])
			walkable.append(t["c"])
			floor_count += 1
	var foot_info: Dictionary = _project_wall_foot(tris, height_layers, floor_y,
			foot_width, foot_min_run)
	var foot_count: int = int(foot_info.get("tri_count", 0))
	var foot_faces: PackedVector3Array = foot_info.get("faces", PackedVector3Array())
	walkable.append_array(foot_faces)
	# 3c) 反向地板修补（P0 出生点掉图根因）：绕序朝下（法线 y<0）但露空的地面层水平面，
	#     翻正绕序后并入 walkable。不参与 FLOOR 聚类 / wall 脚投影 / 墙段派生（那些只看
	#     FLOOR/WALL 标签，口径不变）。
	var inv_faces: PackedVector3Array = _repair_inverted_floors(tris, inverted_candidates,
			float(cfgd.get("agent_height", 2.0)))
	var inv_count: int = inv_faces.size() / 3
	walkable.append_array(inv_faces)
	# 共享顶点焊接（坐标量化到 1e-3），保证相邻三角共享边无缝、无外扩
	walkable = _weld_vertices(walkable)

	# 4) 墙段（同源 WALL 面）。min_body_h 在此下沉：产物里的 top/bottom 就是碰撞生效值，
	#    运行时不再做任何 clamp（v2.1 契约 §1.1）。
	var min_body_h: float = float(cfgd.get("wall_min_body_height", 0.8))
	var walls: Array[Dictionary] = _build_walls(tris, height_layers, foot_min_run, min_body_h)

	# 5) 正向烘焙导航（walkable XZ 覆盖域栅格化，墙从未进入）。
	#    Phase 2（algo 1.2.0）：多层导航网 —— 每个 nav 顶点 y 贴该节点脚下 walkable 三角
	#    平面真实高度；按 0.42 聚类共享顶点；不同高度层互不连通（同 XZ 各层独立顶点）。
	#    旧单层 _bake_navigation（y 压 min(height_layers)）原样保留作回退参考，不再调用。
	var nav_y: float = height_layers[0] if not height_layers.is_empty() else 0.0
	for h in height_layers:
		nav_y = minf(nav_y, h)
	var nav: NavigationMesh = _bake_navigation_multi(walkable, cfgd, walls)

	# 6) 组装产物 + 签名 + 统计
	var artifact_script: Script = load("res://scripts/map_pipeline/MapArtifact.gd") as Script
	var artifact: Resource = artifact_script.new() as Resource
	artifact.set("version", 1)
	artifact.set("source_scene", scene_path)
	artifact.set("source_sha256", _sha256_file(scene_path))
	artifact.set("importer_signature", _signature(cfgd, scene_path))
	artifact.set("height_layers", height_layers)
	artifact.set("walkable", walkable)
	artifact.set("walls", walls)
	artifact.set("nav_mesh", nav)
	artifact.set("gameplay_layer", int(cfgd.get("gameplay_layer", 2)))
	# 接口 A 批（契约 v2.1）：厚度与算法版本随产物下发，运行时/探针都不再自己持有常量。
	artifact.set("wall_thickness", float(cfgd.get("wall_thickness", 0.3)))
	artifact.set("bake_algo_version", str(cfgd.get("algo_version", "")))
	var components: Dictionary = _connected_components(walkable)
	artifact.set("stats", {
		"scene_mesh_instances": _count_meshes(root),
		"total_triangles": tris.size(),
		"floor_triangles": floor_count,
		"wall_triangles": _count_tag(tris, WALL),
		"wall_foot_triangles": foot_count,
		"floor_inverted_candidates": inverted_candidates.size(),
		"floor_inverted_triangles": inv_count,
		"walkable_triangles": walkable.size() / 3,
		"height_layers": height_layers.duplicate(),
		"floor_y": floor_y,
		"connectivity_components": int(components.get("components", 0)),
		"largest_component_tris": int(components.get("largest", 0)),
		"wall_segments": walls.size(),
		"nav_polygons": nav.get_polygon_count() if nav != null else 0,
		# v2.1 硬要求：三个生效参数进 stats，供基线归因（signature 只说"变了"，这三项说"哪项变了"）。
		"wall_thickness": float(cfgd.get("wall_thickness", 0.3)),
		"wall_min_body_height": min_body_h,
		"wall_min_run": foot_min_run,
	})

	holder.queue_free()
	return artifact


## 从场景所有 MeshInstance3D 提取世界空间三角面，按三角形自身属性分类。
## inverted_floor 为输出参数：收集绕序朝下（法线 y<0）的地面层水平面候选，供 3c 步做覆盖排除。
func _extract_triangles(root: Node, floor_n: float, wall_n: float,
		wall_h: float, min_area: float, band: Vector2,
		inverted_floor: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for n: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = n as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf: Transform3D = mi.global_transform
		for si: int in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(si)
			if arr.size() <= Mesh.ARRAY_VERTEX:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var tcount: int = idx.size() / 3 if idx.size() > 0 else verts.size() / 3
			for t: int in tcount:
				var i0: int = idx[t * 3] if idx.size() > 0 else t * 3
				var i1: int = idx[t * 3 + 1] if idx.size() > 0 else t * 3 + 1
				var i2: int = idx[t * 3 + 2] if idx.size() > 0 else t * 3 + 2
				if i0 >= verts.size() or i1 >= verts.size() or i2 >= verts.size():
					continue
				var a: Vector3 = xf * verts[i0]
				var b: Vector3 = xf * verts[i1]
				var c: Vector3 = xf * verts[i2]
				var nrm: Vector3 = (b - a).cross(c - a)
				var area: float = nrm.length() * 0.5
				if area < min_area:
					continue
				var nny: float = nrm.normalized().y
				var ny: float = absf(nny)
				var lo: float = minf(a.y, minf(b.y, c.y))
				var hi: float = maxf(a.y, maxf(b.y, c.y))
				var cy: float = (a.y + b.y + c.y) / 3.0
				var tag: int = TRIM
				# 与旧 _build_visual_floor 同口径：重心 y 落在带内 + 法线"朝上"(正 y)。
				# 不能用 absf(ny)——那会把倒挂屋顶底面也算作可站立地板（实测 5208 vs 3763）。
				if nny >= floor_n and cy >= band.x and cy <= band.y:
					tag = FLOOR
				elif ny <= wall_n and (hi - lo) >= wall_h:
					tag = WALL
				elif nny <= -floor_n and cy >= INVERTED_FLOOR_BAND.x and cy <= INVERTED_FLOOR_BAND.y:
					# 绕序朝下的地面层水平面：不能直接当 FLOOR（abs 会收进倒挂屋顶/道具底面），
					# 也不能直接丢（单面外壳的隧道地面就在这里，曾致出生点无地板）。
					# 交 _repair_inverted_floors 做"覆盖排除"后决定是否翻正并入 walkable。
					inverted_floor.append({"a": a, "b": b, "c": c, "normal": nrm.normalized(),
							"tag": TRIM, "min_y": lo, "max_y": hi})
				if tag == TRIM:
					continue
				result.append({"a": a, "b": b, "c": c, "normal": nrm.normalized(),
						"tag": tag, "min_y": lo, "max_y": hi})
	return result


## FLOOR 面的重心 y 聚类成高度层（简单一维聚类，按 epsilon 合并相邻）。
func _cluster_heights(tris: Array[Dictionary], eps: float) -> Array[float]:
	var ys: Array[float] = []
	for t in tris:
		if int(t["tag"]) == FLOOR:
			ys.append((t["a"].y + t["b"].y + t["c"].y) / 3.0)
	ys.sort()
	var layers: Array[float] = []
	var cur_sum: float = 0.0
	var cur_n: int = 0
	for y in ys:
		if cur_n == 0:
			cur_sum = y
			cur_n = 1
		elif absf(y - (cur_sum / float(cur_n))) <= eps:
			cur_sum += y
			cur_n += 1
		else:
			layers.append(cur_sum / float(cur_n))
			cur_sum = y
			cur_n = 1
	if cur_n > 0:
		layers.append(cur_sum / float(cur_n))
	return layers


## 基准地面高度：取三角数最多的高度层所在高度（众数层），避免最低层噪声。
func _base_floor_y(layers: Array[float], tris: Array[Dictionary]) -> float:
	if layers.is_empty():
		return 0.0
	var counts: Array[int] = []
	counts.resize(layers.size())
	for i in counts.size():
		counts[i] = 0
	for t in tris:
		if int(t["tag"]) != FLOOR:
			continue
		var cy: float = (t["a"].y + t["b"].y + t["c"].y) / 3.0
		var best: int = 0
		var best_d: float = 1e9
		for i in layers.size():
			var d: float = absf(cy - layers[i])
			if d < best_d:
				best_d = d
				best = i
		counts[best] += 1
	var best_idx: int = 0
	for i in counts.size():
		if counts[i] > counts[best_idx]:
			best_idx = i
	return layers[best_idx]


## 墙脚投影（内建 R5 补丁）：对 WALL 面，在接近地面层的高度沿其最长水平边
## 生成一条向内/外延伸的地板带，补上"墙脚没有朝上三角面"的空洞。
func _project_wall_foot(tris: Array[Dictionary], layers: Array[float],
		floor_y: float, width: float, min_run: float) -> Dictionary:
	var faces: PackedVector3Array = PackedVector3Array()
	var seen: Dictionary = {}
	var count: int = 0
	for t in tris:
		if int(t["tag"]) != WALL:
			continue
		var a: Vector3 = t["a"]
		var b: Vector3 = t["b"]
		var c: Vector3 = t["c"]
		# 墙面要接近某个高度层的地面（底边在该层附近）
		var base: float = _nearest_layer(float(t["min_y"]), layers, 0.5)
		if is_nan(base):
			continue
		# 最长水平边
		var pa: Vector3 = a
		var pb: Vector3 = b
		var best: float = -1.0
		var tri: Array = [a, b, c]
		for e: int in range(3):
			var p: Vector3 = tri[e]
			var q: Vector3 = tri[(e + 1) % 3]
			var len: float = Vector2(p.x - q.x, p.z - q.z).length()
			if len > best:
				best = len
				pa = p
				pb = q
		if best < min_run:
			continue
		var mid: Vector3 = (pa + pb) * 0.5
		# 中点网格键去重，避免同一墙脚被上百个墙面重复投影
		var key: String = "%d_%d" % [roundi(mid.x / maxf(min_run, 0.5)),
				roundi(mid.z / maxf(min_run, 0.5))]
		if seen.has(key):
			continue
		seen[key] = true
		# 带的横向（垂直墙边，XZ 平面）
		var run: Vector3 = pb - pa
		var dir: Vector2 = Vector2(run.x, run.z).normalized()
		var side: Vector2 = Vector2(-dir.y, dir.x) * width
		var s: Vector3 = Vector3(side.x, 0.0, side.y)
		var top: float = base + 0.02
		var p1: Vector3 = pa + s
		var p2: Vector3 = pb + s
		var p3: Vector3 = pb - s
		var p4: Vector3 = pa - s
		p1.y = top; p2.y = top; p3.y = top; p4.y = top
		# 三角化四边形（顶面朝上：绕序按法线 +Y 校验后决定）
		faces.append_array(_quad_up(p1, p2, p3, p4))
		count += 1
	return {"faces": faces, "tri_count": count}


## 四边形按顶面向上（法线 +Y）三角化。
func _quad_up(p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	var n: Vector3 = (p2 - p1).cross(p3 - p1)
	if n.y >= 0.0:
		out.append_array(PackedVector3Array([p1, p2, p3, p1, p3, p4]))
	else:
		out.append_array(PackedVector3Array([p1, p3, p2, p1, p4, p3]))
	return out


func _nearest_layer(y: float, layers: Array[float], tol: float) -> float:
	var best: float = y
	var best_d: float = tol
	for h in layers:
		var d: float = absf(y - h)
		if d < best_d:
			best_d = d
			best = h
	return NAN if best_d >= tol else best


## 反向地板修补（P0 出生点掉图根因）：从候选（绕序朝下 nny≤-floor_n、cy∈[-0.5,0.5]）
## 中只收"露空"的那些，翻正绕序后返回给 walkable 追加。
## 覆盖排除三条件（候选重心 XZ 点）：
##   ① 上方 agent_height 内不得有朝上 FLOOR 面覆盖（否则是倒挂物的底面/遮挡）；
##   ② 同高 ±0.1 不得有朝上 FLOOR 面覆盖（重复面，如平台缝叠在平台面上）；
##   ③ 下方不得有朝上 FLOOR 面覆盖（否则是平台/道具的底面，不是地面）。
## 实现上三者合一：任意朝上 FLOOR 三角只要 ucy <= cy + agent_height 且重心点落入其 XZ 投影即算覆盖。
## 实测：现场 5524 枚朝下水平面 → 地面层候选 → 覆盖排除后命中一小撮（含出生点 77.9 m² 三角）。
func _repair_inverted_floors(tris: Array[Dictionary], candidates: Array[Dictionary],
		agent_height: float) -> PackedVector3Array:
	var faces: PackedVector3Array = PackedVector3Array()
	if candidates.is_empty():
		return faces
	var ups: Array[Dictionary] = []
	for t in tris:
		if int(t["tag"]) == FLOOR:
			ups.append(t)
	if ups.is_empty():
		return faces
	# 朝上 FLOOR 面 XZ 分桶（4m），避免候选 × 全量的点内测试退化
	var bucket: float = 4.0
	var buckets: Dictionary = {}
	for i: int in ups.size():
		var u: Dictionary = ups[i]
		var ua: Vector3 = u["a"]
		var ub: Vector3 = u["b"]
		var uc: Vector3 = u["c"]
		var x0: int = floori(minf(ua.x, minf(ub.x, uc.x)) / bucket)
		var x1: int = floori(maxf(ua.x, maxf(ub.x, uc.x)) / bucket)
		var z0: int = floori(minf(ua.z, minf(ub.z, uc.z)) / bucket)
		var z1: int = floori(maxf(ua.z, maxf(ub.z, uc.z)) / bucket)
		for gx: int in range(x0, x1 + 1):
			for gz: int in range(z0, z1 + 1):
				var k: String = "%d_%d" % [gx, gz]
				var arr: PackedInt32Array = buckets.get(k, PackedInt32Array())
				arr.append(i)
				buckets[k] = arr
	for t in candidates:
		var a: Vector3 = t["a"]
		var b: Vector3 = t["b"]
		var c: Vector3 = t["c"]
		var cy: float = (a.y + b.y + c.y) / 3.0
		var px: float = (a.x + b.x + c.x) / 3.0
		var pz: float = (a.z + b.z + c.z) / 3.0
		var gx: int = floori(px / bucket)
		var gz: int = floori(pz / bucket)
		var covered: bool = false
		for dx: int in [-1, 0, 1]:
			for dz: int in [-1, 0, 1]:
				if covered:
					break
				var lst: PackedInt32Array = buckets.get("%d_%d" % [gx + dx, gz + dz],
						PackedInt32Array())
				for ui: int in lst:
					var u: Dictionary = ups[ui]
					var ucy: float = (u["a"].y + u["b"].y + u["c"].y) / 3.0
					if ucy > cy + agent_height:
						continue
					if _point_in_tri_xz(Vector2(px, pz), u["a"], u["b"], u["c"]):
						covered = true
						break
			if covered:
				break
		if covered:
			continue
		# 翻正绕序（swap b/c）：(c-a)×(b-a) 的 y > 0，下游 _build_artifact_floor /
		# _bake_navigation 均按 n.y > 0 判朝向。
		faces.append(a)
		faces.append(c)
		faces.append(b)
	return faces


## 墙段：WALL 面最长水平边，记录 top/bottom 供出生点过滤与射线。
func _build_walls(tris: Array[Dictionary], layers: Array[float], min_run: float,
		min_body_h: float = 0.8) -> Array[Dictionary]:
	var walls: Array[Dictionary] = []
	var seen: Dictionary = {}
	for t in tris:
		if int(t["tag"]) != WALL:
			continue
		var a: Vector3 = t["a"]
		var b: Vector3 = t["b"]
		var c: Vector3 = t["c"]
		var pa: Vector3 = a
		var pb: Vector3 = b
		var best: float = -1.0
		var tri: Array = [a, b, c]
		for e: int in range(3):
			var p: Vector3 = tri[e]
			var q: Vector3 = tri[(e + 1) % 3]
			var len: float = Vector2(p.x - q.x, p.z - q.z).length()
			if len > best:
				best = len
				pa = p
				pb = q
		if best < min_run:
			continue
		var mid: Vector3 = (pa + pb) * 0.5
		var key: String = "%d_%d" % [roundi(mid.x / maxf(min_run, 0.5)),
				roundi(mid.z / maxf(min_run, 0.5))]
		if seen.has(key):
			continue
		seen[key] = true
		# 墙高下限在此生效（原 MetroMap._build_artifact_walls 的 maxf(top-bottom,0.8)）。
		# 只在不足时改写：满足下限的段保持原值逐位不变，保证"下沉 clamp"对既有产物是纯重构。
		var bottom_y: float = float(t["min_y"])
		var top_y: float = float(t["max_y"])
		if top_y - bottom_y < min_body_h:
			var mid_y: float = (bottom_y + top_y) * 0.5
			bottom_y = mid_y - min_body_h * 0.5
			top_y = mid_y + min_body_h * 0.5
		walls.append({"a": pa, "b": pb, "top": top_y, "bottom": bottom_y})
	return walls


## 正向烘焙导航：把 walkable 的 XZ 覆盖域栅格化为规则四边形网格。
## 墙从未进入 walkable，故无需 carving（ADR-002）。
## 关键工程约束（Stage 1 实测）：逐三角顶点直连会因 R4 修过的地板缝隙碎成
## 481 个连通分量、spawn 到不了 goal；故采用栅格覆盖法——相邻 cell 共享顶点
## 天然连通，与旧 metro_nav.tres 的构造同构。Y 压到主地面层，敌人可吸附。
func _bake_navigation(walkable: PackedVector3Array, cfgd: Dictionary, floor_y: float,
		walls: Array[Dictionary]) -> NavigationMesh:
	var nav: NavigationMesh = NavigationMesh.new()
	var cell: float = float(cfgd.get("nav_cell_size", 1.5))  # 栅格边长
	var clearance: float = float(cfgd.get("nav_wall_clearance", 0.5))
	# 1) 标记被 walkable 三角覆盖的栅格 cell（重心落点 + 采样三角形内点）
	var covered: Dictionary = {}
	var n: int = walkable.size()
	var t: int = 0
	while t + 2 < n:
		var a: Vector3 = walkable[t]
		var b: Vector3 = walkable[t + 1]
		var c: Vector3 = walkable[t + 2]
		t += 3
		var nrm: Vector3 = (b - a).cross(c - a)
		if nrm.y <= 0.0:
			continue
		# 用三角形包围盒内的栅格中心点做覆盖测试（重心采样即可覆盖绝大多数 cell）
		var lo_x: float = minf(a.x, minf(b.x, c.x))
		var hi_x: float = maxf(a.x, maxf(b.x, c.x))
		var lo_z: float = minf(a.z, minf(b.z, c.z))
		var hi_z: float = maxf(a.z, maxf(b.z, c.z))
		var cx0: int = floorf(lo_x / cell) as int
		var cx1: int = floorf(hi_x / cell) as int
		var cz0: int = floorf(lo_z / cell) as int
		var cz1: int = floorf(hi_z / cell) as int
		for gx: int in range(cx0, cx1 + 1):
			for gz: int in range(cz0, cz1 + 1):
				var px: float = (float(gx) + 0.5) * cell
				var pz: float = (float(gz) + 0.5) * cell
				if _point_in_tri_xz(Vector2(px, pz), a, b, c):
					covered["%d_%d" % [gx, gz]] = true
	# 1b) 形态学膨胀 1 格：连接视觉地板间的小缝隙（旧人工网格隐含做了这件事）。
	#     膨胀后 agent_radius 会把边缘内缩，不至于走进墙里。
	var dilated: Dictionary = {}
	for key: String in covered.keys():
		var parts0: PackedStringArray = key.split("_")
		var gx0: int = int(parts0[0])
		var gz0: int = int(parts0[1])
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				dilated["%d_%d" % [gx0+dx, gz0+dz]] = true
	covered = dilated
	# 1c) 烘焙期裁掉与"挡人墙"在 XZ 上有交叠的 cell（防导航贴墙/穿墙）。
	#     墙集合取"竖直跨度与 agent 身体相交的墙"，而不是"贴地墙(bottom<0.6)"：
	#     离地 0.6~1.7m 的栏板/窗台同样挡住 2m 高的 agent（实测这类墙上有 15 个 nav
	#     顶点贴到 0.00005m，是 INV-08 残留的真实来源）。
	#     判据取"cell 矩形（外扩 clearance）与墙段线段相交"，而不是 4 角点判距：
	#     长墙横穿 cell 时四角可以都 >= clearance 而 cell 边仍穿墙——角点判据只是必要条件。
	#     ADR-002 的"挖空"在此收敛为一次离线裁剪，非运行时逐次挖空。
	var head_clear: float = float(cfgd.get("nav_block_head_clearance", 0.0))
	var block_bottom: float = floor_y + float(cfgd.get("agent_height", 2.0)) - head_clear
	var block_top: float = floor_y + float(cfgd.get("step_height", 0.42))
	var blocking: Array[Dictionary] = []
	for w in walls:
		if float(w["bottom"]) < block_bottom and float(w["top"]) > block_top:
			blocking.append(w)
	# 墙段分桶（4m），避免 cell × 全量墙段的笛卡尔积
	var bucket: float = 4.0
	var wall_buckets: Dictionary = {}
	for i: int in blocking.size():
		var wa: Vector3 = blocking[i]["a"]
		var wb: Vector3 = blocking[i]["b"]
		var bx0: int = floori((minf(wa.x, wb.x) - clearance) / bucket)
		var bx1: int = floori((maxf(wa.x, wb.x) + clearance) / bucket)
		var bz0: int = floori((minf(wa.z, wb.z) - clearance) / bucket)
		var bz1: int = floori((maxf(wa.z, wb.z) + clearance) / bucket)
		for bx: int in range(bx0, bx1 + 1):
			for bz: int in range(bz0, bz1 + 1):
				var bk: String = "%d_%d" % [bx, bz]
				var arr: PackedInt32Array = wall_buckets.get(bk, PackedInt32Array())
				arr.append(i)
				wall_buckets[bk] = arr
	var pruned: Dictionary = {}
	for key: String in covered.keys():
		var pp: PackedStringArray = key.split("_")
		var gx: int = int(pp[0])
		var gz: int = int(pp[1])
		var x0: float = float(gx) * cell
		var z0: float = float(gz) * cell
		var rect: Rect2 = Rect2(x0 - clearance, z0 - clearance,
			cell + clearance * 2.0, cell + clearance * 2.0)
		if not _cell_hits_blocking_wall(rect, blocking, wall_buckets, bucket):
			pruned[key] = true
	covered = pruned
	# 2) 每个 covered cell 生成 4 个角点（共享）+ 2 个三角，Y 压到 floor_y
	var verts: PackedVector3Array = PackedVector3Array()
	var index: Dictionary = {}
	var polys: Array[PackedInt32Array] = []
	for key: String in covered.keys():
		var parts: PackedStringArray = key.split("_")
		var gx: int = int(parts[0])
		var gz: int = int(parts[1])
		var x0: float = float(gx) * cell
		var z0: float = float(gz) * cell
		var v00: int = _nav_vert(index, verts, x0, floor_y, z0)
		var v10: int = _nav_vert(index, verts, x0 + cell, floor_y, z0)
		var v11: int = _nav_vert(index, verts, x0 + cell, floor_y, z0 + cell)
		var v01: int = _nav_vert(index, verts, x0, floor_y, z0 + cell)
		# 绕序朝上（+Y）：从上方看逆时针
		polys.append(PackedInt32Array([v00, v10, v11]))
		polys.append(PackedInt32Array([v00, v11, v01]))
	nav.vertices = verts
	for p in polys:
		nav.add_polygon(p)
	nav.agent_radius = float(cfgd.get("agent_radius", 0.4))
	nav.agent_height = float(cfgd.get("agent_height", 2.0))
	nav.agent_max_climb = float(cfgd.get("agent_max_climb", 0.42))
	nav.cell_size = 0.25
	# 3) 记录栅格覆盖 cell 数供验证
	cfgd["_nav_cells"] = covered.size()
	nav.emit_changed()
	return nav


## ============================================================================
## Phase 2 多层导航烘焙（algo 1.2.0）：替代单层压平。
##   1) 0.5m 节点高度格架：对 walkable 每个朝上三角，在其包围盒附近节点插值平面高
##      （节点在三角内取重心插值；离边 <= 0.09m 取边线投影），每节点存去重后的高度集。
##   2) 每节点按 GAP=0.42m 单链聚类成"同层簇"（台阶链 <= 0.42 才归一层），
##      不同层的簇各自持有一个 nav 顶点（同 XZ 不同 y、不同顶点索引 -> 永不互连）。
##   3) 叶格 0.5m / 根格 2m 四叉树按高度带（ground/mid/deck/top）独立细分：
##      某带簇高差 > 0.35 或四角支撑不足 -> 只细分该带；叶格 >=3 角有支撑才出多边形。
##   4) 挡人墙裁剪：与"竖直跨度 [h+0.10, h+1.80] 相交"的墙段（本层自身高度）外扩后
##      与格相交即裁掉该带格；不跨层裁（上层墙不裁地面格，反之亦然）。
##   5) 顶点 y 最终对齐其 XZ(<=0.10m) 处 walkable 支撑三角的平面高（min |dy| 口径），
##      保证每个 nav 顶点"贴着脚下真实楼面"（误差 <= 0.10m）。
##   6) 共边 conform：长边插入同一格架节点上的中间顶点，避免 T 形接头断连。
## ============================================================================
const NAV_G: float = 0.5
const NAV_TOL_XZ: float = 0.09
const NAV_GAP: float = 0.42
## 任何 nav 多边形相邻顶点的 |Δy| 硬上限：agent_max_climb=0.42；留 0.02 余量。
## 超出此值的多边形整条丢弃（切断跨层连接，而不是保留一条 AI 爬不上的边）。
const NAV_EDGE_MAX: float = 0.40
const NAV_FLAT_SPREAD: float = 0.35
const NAV_CORNER_TOL: float = 0.15
const NAV_BLO: Array = [-0.6, 0.6, 1.8, 2.36]
const NAV_BHI: Array = [0.6, 1.8, 2.36, 3.2]
const NAV_WBUCKET: float = 4.0
const NAV_SUPPORT_XZ: float = 0.10

var _mb_lath: Dictionary = {}
var _mb_node_cl: Dictionary = {}
var _mb_vlist: PackedVector3Array = PackedVector3Array()
var _mb_lat_vids: Dictionary = {}
var _mb_quads: Array = []
var _mb_layer: Dictionary = {}
var _mb_walls: Array = []
var _mb_wb: Dictionary = {}
var _mb_walk: PackedVector3Array = PackedVector3Array()
var _mb_sidx: Dictionary = {}
var _mb_dropped: int = 0
var _mb_dropped_area: float = 0.0
var _mb_blocked_n: int = 0
var _mb_blocked_area: float = 0.0
var _mb_splits: int = 0
var _mb_cluster_calls: int = 0
var _mb_cut: int = 0
var _mb_cut_area: float = 0.0
var _mb_qtag: Array = []   # 与 _mb_quads 平行：每条 quad 的层带标签（prune 时回扣 _mb_layer）


func _bake_navigation_multi(walkable: PackedVector3Array, cfgd: Dictionary,
		walls: Array[Dictionary]) -> NavigationMesh:
	_mb_lath = {}
	_mb_node_cl = {}
	_mb_vlist = PackedVector3Array()
	_mb_lat_vids = {}
	_mb_quads = []
	_mb_layer = {}
	_mb_walls = walls
	_mb_wb = {}
	_mb_walk = walkable
	_mb_sidx = {}
	_mb_dropped = 0
	_mb_dropped_area = 0.0
	_mb_blocked_n = 0
	_mb_blocked_area = 0.0
	_mb_splits = 0
	_mb_cluster_calls = 0
	_mb_cut = 0
	_mb_cut_area = 0.0
	_mb_qtag = []
	var clearance: float = float(cfgd.get("nav_wall_clearance", 0.5))
	_mb_sample(walkable)
	_mb_build_node_clusters()
	_mb_bucket_walls(clearance)
	var min_i: int = 999999
	var max_i: int = -999999
	var min_k: int = 999999
	var max_k: int = -999999
	for key: String in _mb_lath.keys():
		var pp: PackedStringArray = key.split("_")
		min_i = mini(min_i, int(pp[0]))
		max_i = maxi(max_i, int(pp[0]))
		min_k = mini(min_k, int(pp[1]))
		max_k = maxi(max_k, int(pp[1]))
	for gi: int in range(floori(float(min_i) / 4.0), floori(float(max_i) / 4.0) + 1):
		for gk: int in range(floori(float(min_k) / 4.0), floori(float(max_k) / 4.0) + 1):
			var cls: Array = _mb_clusters(gi * 4, gk * 4, 4)
			if cls.is_empty():
				continue
			var per: Array = [[], [], [], []]
			for cl: Dictionary in cls:
				var b: int = _mb_band(float(cl["mean"]))
				if b >= 0:
					per[b].append(cl)
			for b2: int in 4:
				if not (per[b2] as Array).is_empty():
					_mb_decide(gi * 4, gk * 4, 4, b2, per[b2])
	# 顶点 y 对齐脚下 walkable 支撑面（min |dy| 口径）
	_mb_build_support_index(walkable)
	for vi: int in _mb_vlist.size():
		var pv: Vector3 = _mb_vlist[vi]
		var sy: float = _mb_support_y(pv.x, pv.z, pv.y)
		if sy > -900.0 and absf(sy - pv.y) > 0.001:
			_mb_vlist[vi] = Vector3(pv.x, sy, pv.z)
	# 切断超台阶预算的跨层边：对齐后的任何多边形边 |Δy| > NAV_EDGE_MAX 即整条丢弃
	#（AI agent_max_climb=0.42 爬不上这种边；实测链式聚类会漏出 0.65~0.79 的跳变边）。
	var kept_q: Array = []
	var kept_t: Array = []
	for qi: int in _mb_quads.size():
		var poly0: PackedInt32Array = _mb_quads[qi]
		if _mb_poly_edge_ok(poly0):
			kept_q.append(poly0)
			kept_t.append(_mb_qtag[qi])
		else:
			_mb_cut_one(poly0, str(_mb_qtag[qi]))
	_mb_quads = kept_q
	_mb_qtag = kept_t
	# 共边 conform（T 形接头插点）；插点后再验一次边高差
	var conformed: int = 0
	var polys: Array = []
	for qi2: int in _mb_quads.size():
		var poly: PackedInt32Array = _mb_quads[qi2]
		var qtag: String = str(_mb_qtag[qi2])
		var np: PackedInt32Array = PackedInt32Array()
		for e: int in poly.size():
			var a: int = poly[e]
			var b: int = poly[(e + 1) % poly.size()]
			np.append(a)
			var va: Vector3 = _mb_vlist[a]
			var vb: Vector3 = _mb_vlist[b]
			var ia: int = floori(va.x / NAV_G)
			var ka: int = floori(va.z / NAV_G)
			var ib: int = floori(vb.x / NAV_G)
			var kb: int = floori(vb.z / NAV_G)
			if ia == ib and absi(kb - ka) > 1:
				var st: int = 1 if kb > ka else -1
				for kk: int in range(ka + st, kb, st):
					var vi2: int = _mb_pick_lat(ia, kk, lerpf(va.y, vb.y, float(kk - ka) / float(kb - ka)))
					if vi2 >= 0:
						np.append(vi2)
						conformed += 1
			elif ka == kb and absi(ib - ia) > 1:
				var st2: int = 1 if ib > ia else -1
				for ii: int in range(ia + st2, ib, st2):
					var vi3: int = _mb_pick_lat(ii, ka, lerpf(va.y, vb.y, float(ii - ia) / float(ib - ia)))
					if vi3 >= 0:
						np.append(vi3)
						conformed += 1
		if _mb_poly_edge_ok(np):
			polys.append(np)
		else:
			_mb_cut_one(np, qtag)
	var nav: NavigationMesh = NavigationMesh.new()
	nav.vertices = _mb_vlist
	for p: PackedInt32Array in polys:
		nav.add_polygon(p)
	nav.agent_radius = float(cfgd.get("agent_radius", 0.4))
	nav.agent_height = float(cfgd.get("agent_height", 2.0))
	nav.agent_max_climb = float(cfgd.get("agent_max_climb", 0.42))
	nav.cell_size = 0.25
	cfgd["_nav_cells"] = polys.size()
	nav.emit_changed()
	var lg: String = ""
	for tag: String in ["ground", "mid", "deck", "top"]:
		var rec: Dictionary = _mb_layer.get(tag, {"n": 0, "tri": 0, "area": 0.0})
		lg += "%s=%d/%.1fm2 " % [tag, int(rec["n"]), float(rec["area"])]
	print("[MapImporter] nav_multi(algo 1.2.0): verts=%d polys=%d conform_ins=%d %s| dropped=%d blocked=%d(%.1fm2) cut=%d(%.1fm2) splits=%d clusters=%d" % [
		_mb_vlist.size(), polys.size(), conformed, lg, _mb_dropped, _mb_blocked_n, _mb_blocked_area,
		_mb_cut, _mb_cut_area, _mb_splits, _mb_cluster_calls])
	return nav


func _mb_band(h: float) -> int:
	for b: int in 4:
		if h >= float(NAV_BLO[b]) and h < float(NAV_BHI[b]):
			return b
	return -1


## 0.5m 节点高度格架：每节点收集所有覆盖它的 walkable 三角平面高（去重 0.03）。
func _mb_sample(walk: PackedVector3Array) -> void:
	var n: int = walk.size()
	var t: int = 0
	while t + 2 < n:
		var a: Vector3 = walk[t]
		var b: Vector3 = walk[t + 1]
		var c: Vector3 = walk[t + 2]
		t += 3
		var area2: float = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
		if absf(area2) < 1e-6:
			continue
		var i0: int = floori((minf(a.x, minf(b.x, c.x)) - NAV_TOL_XZ) / NAV_G)
		var i1: int = ceili((maxf(a.x, maxf(b.x, c.x)) + NAV_TOL_XZ) / NAV_G)
		var k0: int = floori((minf(a.z, minf(b.z, c.z)) - NAV_TOL_XZ) / NAV_G)
		var k1: int = ceili((maxf(a.z, maxf(b.z, c.z)) + NAV_TOL_XZ) / NAV_G)
		for i: int in range(i0, i1 + 1):
			for k: int in range(k0, k1 + 1):
				var px: float = (float(i) + 0.5) * NAV_G
				var pz: float = (float(k) + 0.5) * NAV_G
				var w0: float = ((b.x - px) * (c.z - pz) - (c.x - px) * (b.z - pz)) / area2
				var w1: float = ((c.x - px) * (a.z - pz) - (a.x - px) * (c.z - pz)) / area2
				var w2: float = 1.0 - w0 - w1
				var py: float = 0.0
				var ok: bool = false
				if w0 >= -0.001 and w1 >= -0.001 and w2 >= -0.001:
					py = w0 * a.y + w1 * b.y + w2 * c.y
					ok = true
				else:
					var bd: float = NAV_TOL_XZ
					for e: int in 3:
						var p0: Vector3 = a if e == 0 else (b if e == 1 else c)
						var p1: Vector3 = b if e == 0 else (c if e == 1 else a)
						var ex: float = p1.x - p0.x
						var ez: float = p1.z - p0.z
						var l2: float = ex * ex + ez * ez
						var tt: float = 0.0
						if l2 > 1e-12:
							tt = clampf(((px - p0.x) * ex + (pz - p0.z) * ez) / l2, 0.0, 1.0)
						var dd: float = sqrt((px - p0.x - ex * tt) * (px - p0.x - ex * tt) + (pz - p0.z - ez * tt) * (pz - p0.z - ez * tt))
						if dd <= bd:
							bd = dd
							py = p0.y + (p1.y - p0.y) * tt
							ok = true
				if ok:
					var py2: float = snappedf(py, 0.02)
					var key: String = "%d_%d" % [i, k]
					if not _mb_lath.has(key):
						_mb_lath[key] = []
					var arr: Array = _mb_lath[key]
					var dup: bool = false
					for v: float in arr:
						if absf(v - py2) <= 0.03:
							dup = true
							break
					if not dup:
						arr.append(py2)
	for key2: String in _mb_lath.keys():
		(_mb_lath[key2] as Array).sort()


func _mb_bucket_walls(clearance: float) -> void:
	for wi: int in _mb_walls.size():
		var w: Dictionary = _mb_walls[wi]
		var wa: Vector3 = w["a"]
		var wb: Vector3 = w["b"]
		var lo: float = minf(float(w["bottom"]), float(w["top"]))
		var hi: float = maxf(float(w["bottom"]), float(w["top"]))
		if hi - lo < 1.5:
			continue
		for bx: int in range(floori((minf(wa.x, wb.x) - clearance) / NAV_WBUCKET), floori((maxf(wa.x, wb.x) + clearance) / NAV_WBUCKET) + 1):
			for bz: int in range(floori((minf(wa.z, wb.z) - clearance) / NAV_WBUCKET), floori((maxf(wa.z, wb.z) + clearance) / NAV_WBUCKET) + 1):
				var bk: String = "%d_%d" % [bx, bz]
				var arr: PackedInt32Array = _mb_wb.get(bk, PackedInt32Array())
				arr.append(wi)
				_mb_wb[bk] = arr


## 本层高度 h 的格是否被"挡人墙"命中：只看竖直跨度与本层 [h+0.10, h+1.80] 相交的墙。
func _mb_blocked(x0: float, z0: float, size: float, h: float) -> bool:
	var bb: float = h + 1.80
	var bt: float = h + 0.10
	# 外扩 >= QA OBB 有效半厚 0.20 (thickness/2 0.15 + WALL_TOL 0.05)：顶点/边中点永不落墙内
	var cl: float = minf(0.5, maxf(size * 0.125, 0.22))
	var rect: Rect2 = Rect2(x0 - cl, z0 - cl, size + cl * 2.0, size + cl * 2.0)
	var r0: Vector2 = rect.position
	var r1: Vector2 = Vector2(rect.position.x + rect.size.x, rect.position.y)
	var r2: Vector2 = rect.position + rect.size
	var r3: Vector2 = Vector2(rect.position.x, rect.position.y + rect.size.y)
	for bx: int in range(floori(rect.position.x / NAV_WBUCKET), floori((rect.position.x + rect.size.x) / NAV_WBUCKET) + 1):
		for bz: int in range(floori(rect.position.y / NAV_WBUCKET), floori((rect.position.y + rect.size.y) / NAV_WBUCKET) + 1):
			var bk: String = "%d_%d" % [bx, bz]
			if not _mb_wb.has(bk):
				continue
			for wi: int in _mb_wb[bk]:
				var w: Dictionary = _mb_walls[wi]
				if float(w["bottom"]) >= bb or float(w["top"]) <= bt:
					continue
				var wa: Vector3 = w["a"]
				var wb2: Vector3 = w["b"]
				var p0: Vector2 = Vector2(wa.x, wa.z)
				var p1: Vector2 = Vector2(wb2.x, wb2.z)
				if rect.has_point(p0) or rect.has_point(p1):
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r0, r1) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r1, r2) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r2, r3) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r3, r0) != null:
					return true
	return false


func _mb_clusters(i0: int, k0: int, n: int) -> Array:
	_mb_cluster_calls += 1
	var hs: Array = []
	for i: int in range(i0, i0 + n + 1):
		for k: int in range(k0, k0 + n + 1):
			var key: String = "%d_%d" % [i, k]
			if _mb_lath.has(key):
				hs.append_array(_mb_lath[key])
	if hs.is_empty():
		return []
	hs.sort()
	var out: Array = []
	var cmin: float = float(hs[0])
	var cmax: float = float(hs[0])
	var csum: float = float(hs[0])
	var ccnt: int = 1
	for idx: int in range(1, hs.size()):
		var y: float = float(hs[idx])
		# 有界聚类（不再是单链）：簇内最大-最小 <= NAV_GAP。链式聚类会把
		# 0.0->0.4->0.8 串成一簇、rep 单值把多层顶点压到同高，产生 >0.42 的跳变边。
		if y - cmin > NAV_GAP:
			out.append({"min": cmin, "max": cmax, "mean": csum / float(ccnt)})
			cmin = y
			cmax = y
			csum = y
			ccnt = 1
		else:
			cmax = maxf(cmax, y)
			csum += y
			ccnt += 1
	out.append({"min": cmin, "max": cmax, "mean": csum / float(ccnt)})
	return out


func _mb_corner_y(i: int, k: int, hint: float, cmin: float, cmax: float) -> float:
	var key: String = "%d_%d" % [i, k]
	if not _mb_lath.has(key):
		return 1e9
	var best: float = 1e9
	var bd: float = 1e9
	for v: float in (_mb_lath[key] as Array):
		if v < cmin - NAV_CORNER_TOL or v > cmax + NAV_CORNER_TOL:
			continue
		var d: float = absf(v - hint)
		if d < bd:
			bd = d
			best = v
	return best


func _mb_decide(i0: int, k0: int, n: int, band: int, cs: Array) -> void:
	if n > 1:
		for cl: Dictionary in cs:
			var cmin: float = float(cl["min"])
			var cmax: float = float(cl["max"])
			if cmax - cmin > NAV_FLAT_SPREAD:
				_mb_splits += 1
				_mb_split_band(i0, k0, n, band)
				return
			var sup: int = 0
			for cxy: Array in [[i0, k0], [i0 + n, k0], [i0 + n, k0 + n], [i0, k0 + n]]:
				if _mb_corner_y(int(cxy[0]), int(cxy[1]), float(cl["mean"]), cmin, cmax) < 1e8:
					sup += 1
			if sup < 4:
				_mb_splits += 1
				_mb_split_band(i0, k0, n, band)
				return
	_mb_emit(i0, k0, n, cs)


func _mb_split_band(i0: int, k0: int, n: int, band: int) -> void:
	var hn: int = n >> 1
	for ch: Array in [[i0, k0], [i0 + hn, k0], [i0, k0 + hn], [i0 + hn, k0 + hn]]:
		var cls: Array = _mb_clusters(int(ch[0]), int(ch[1]), hn)
		var cs: Array = []
		for cl: Dictionary in cls:
			if _mb_band(float(cl["mean"])) == band:
				cs.append(cl)
		if not cs.is_empty():
			_mb_decide(int(ch[0]), int(ch[1]), hn, band, cs)


func _mb_emit(i0: int, k0: int, n: int, cs: Array) -> void:
	var size: float = float(n) * NAV_G
	# 顶点落在节点中心 (i+0.5)*G；格覆盖范围为 [ (i0+0.5)*G, (i0+0.5)*G + size ]（旧 v6 误用 i0*G，偏移 0.25m）
	var x0: float = (float(i0) + 0.5) * NAV_G
	var z0: float = (float(k0) + 0.5) * NAV_G
	var ix: Array = [[i0, k0], [i0 + n, k0], [i0 + n, k0 + n], [i0, k0 + n]]
	for cl: Dictionary in cs:
		var cmin: float = float(cl["min"])
		var cmax: float = float(cl["max"])
		var hint: float = float(cl["mean"])
		var ys: Array = []
		var sup: int = 0
		for c: int in 4:
			var y: float = _mb_corner_y(int(ix[c][0]), int(ix[c][1]), hint, cmin, cmax)
			ys.append(y)
			if y < 1e8:
				sup += 1
		if sup < 3:
			_mb_dropped += 1
			_mb_dropped_area += size * size * 0.5
			continue
		if _mb_blocked(x0, z0, size, hint):
			_mb_blocked_n += 1
			_mb_blocked_area += size * size
			continue
		var vids: Array = []
		for c2: int in 4:
			if float(ys[c2]) < 1e8:
				var vid: int = _mb_vert(int(ix[c2][0]), int(ix[c2][1]), float(ys[c2]))
				if vid >= 0:
					vids.append(vid)
		if vids.size() < 3:
			_mb_dropped += 1
			_mb_dropped_area += size * size * 0.5
			continue
		_mb_quads.append(PackedInt32Array(vids))
		var tag: String = "ground" if hint < 0.6 else ("mid" if hint < 1.8 else ("deck" if hint < 2.36 else "top"))
		_mb_qtag.append(tag)
		if not _mb_layer.has(tag):
			_mb_layer[tag] = {"n": 0, "tri": 0, "area": 0.0}
		var rec: Dictionary = _mb_layer[tag]
		rec["n"] = int(rec["n"]) + 1
		var full: int = 1 if vids.size() == 4 else 0
		rec["tri"] = int(rec["tri"]) + (1 - full)
		rec["area"] = float(rec["area"]) + size * size * (1.0 if full == 1 else 0.5)


## 多边形每条边（含首尾闭合边）的 |Δy| <= NAV_EDGE_MAX 才算合法。
func _mb_poly_edge_ok(poly: PackedInt32Array) -> bool:
	var m: int = poly.size()
	for i: int in m:
		var a: Vector3 = _mb_vlist[poly[i]]
		var b: Vector3 = _mb_vlist[poly[(i + 1) % m]]
		if absf(a.y - b.y) > NAV_EDGE_MAX:
			return false
	return true


## 多边形 XZ 投影面积（fan 三角，m²）。
func _mb_poly_area_xz(poly: PackedInt32Array) -> float:
	var m: int = poly.size()
	if m < 3:
		return 0.0
	var v0: Vector3 = _mb_vlist[poly[0]]
	var area: float = 0.0
	for i: int in range(1, m - 1):
		var v1: Vector3 = _mb_vlist[poly[i]]
		var v2: Vector3 = _mb_vlist[poly[i + 1]]
		area += 0.5 * absf((v1.x - v0.x) * (v2.z - v0.z) - (v2.x - v0.x) * (v1.z - v0.z))
	return area


## 丢弃一条超限多边形：计数 + 从对应层带统计回扣。
func _mb_cut_one(poly: PackedInt32Array, tag: String) -> void:
	_mb_cut += 1
	var a: float = _mb_poly_area_xz(poly)
	_mb_cut_area += a
	if _mb_layer.has(tag):
		var rec: Dictionary = _mb_layer[tag]
		rec["n"] = maxi(0, int(rec["n"]) - 1)
		rec["area"] = maxf(0.0, float(rec["area"]) - a)


func _mb_build_node_clusters() -> void:
	_mb_node_cl = {}
	for lk: String in _mb_lath.keys():
		var arr: Array = _mb_lath[lk]
		var cls: Array = []
		var cmin: float = float(arr[0])
		var cmax: float = float(arr[0])
		var vals: Array = [float(arr[0])]
		for j: int in range(1, arr.size()):
			var y: float = float(arr[j])
			# 有界聚类：节点内一簇的最大-最小 <= NAV_GAP（同 _mb_clusters，防链式合并）
			if y - cmin > NAV_GAP:
				cls.append(_mb_mk_cl(cmin, cmax, vals))
				cmin = y
				cmax = y
				vals = [y]
			else:
				cmax = maxf(cmax, y)
				vals.append(y)
		cls.append(_mb_mk_cl(cmin, cmax, vals))
		_mb_node_cl[lk] = cls


func _mb_mk_cl(cmin: float, cmax: float, vals: Array) -> Dictionary:
	var mean: float = 0.0
	for v: float in vals:
		mean += v
	mean /= float(vals.size())
	var rep: float = float(vals[0])
	var bd: float = 1e9
	for v2: float in vals:
		var d: float = absf(v2 - mean)
		if d < bd:
			bd = d
			rep = v2
	return {"min": cmin, "max": cmax, "mean": mean, "rep": rep, "vid": -1}


## 同节点同层簇共享一个顶点（0.42 聚类共享顶点）；不同簇 -> 不同顶点（永不跨层互连）。
func _mb_vert(i: int, k: int, y_req: float) -> int:
	var lk: String = "%d_%d" % [i, k]
	if not _mb_node_cl.has(lk):
		return -1
	var cls: Array = _mb_node_cl[lk]
	var best: int = -1
	var bd: float = 1e9
	for ci: int in cls.size():
		var c: Dictionary = cls[ci]
		var d: float = 0.0
		if y_req < float(c["min"]):
			d = float(c["min"]) - y_req
		elif y_req > float(c["max"]):
			d = y_req - float(c["max"])
		if d < bd:
			bd = d
			best = ci
	if best < 0 or bd > 0.45:
		return -1
	var rec: Dictionary = cls[best]
	if int(rec["vid"]) < 0:
		var vid: int = _mb_vlist.size()
		_mb_vlist.append(Vector3((float(i) + 0.5) * NAV_G, float(rec["rep"]), (float(k) + 0.5) * NAV_G))
		rec["vid"] = vid
		if not _mb_lat_vids.has(lk):
			_mb_lat_vids[lk] = []
		(_mb_lat_vids[lk] as Array).append(vid)
	return int(rec["vid"])


func _mb_pick_lat(i: int, k: int, y_hint: float) -> int:
	var lk: String = "%d_%d" % [i, k]
	if not _mb_lat_vids.has(lk):
		return -1
	var best: int = -1
	var bd: float = 0.45
	for vid: int in (_mb_lat_vids[lk] as Array):
		var d: float = absf(_mb_vlist[vid].y - y_hint)
		if d <= bd:
			bd = d
			best = vid
	return best


## walkable 三角 4m 桶索引（支撑查询用）。
func _mb_build_support_index(walk: PackedVector3Array) -> void:
	_mb_sidx = {}
	var cell: float = 4.0
	for ti: int in int(walk.size() / 3):
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		for gx: int in range(floori(minf(a.x, minf(b.x, c.x)) / cell), floori(maxf(a.x, maxf(b.x, c.x)) / cell) + 1):
			for gz: int in range(floori(minf(a.z, minf(b.z, c.z)) / cell), floori(maxf(a.z, maxf(b.z, c.z)) / cell) + 1):
				var key: String = "%d_%d" % [gx, gz]
				var arr: PackedInt32Array = _mb_sidx.get(key, PackedInt32Array())
				arr.append(ti)
				_mb_sidx[key] = arr


## 顶点 xz(<=0.10m) 处 walkable 支撑三角的平面高，取与 pref_y 最接近的一层（min |dy| 口径）。
func _mb_support_y(px: float, pz: float, pref_y: float) -> float:
	var gx: int = floori(px / 4.0)
	var gz: int = floori(pz / 4.0)
	var bd: float = 1e9
	var by: float = -999.0
	for ax: int in range(gx - 1, gx + 2):
		for az: int in range(gz - 1, gz + 2):
			var key: String = "%d_%d" % [ax, az]
			if not _mb_sidx.has(key):
				continue
			for ti: int in (_mb_sidx[key] as PackedInt32Array):
				var r: Vector2 = _mb_tri_closest_xz(px, pz, _mb_walk[ti * 3], _mb_walk[ti * 3 + 1], _mb_walk[ti * 3 + 2])
				if r.x <= NAV_SUPPORT_XZ:
					var d: float = absf(r.y - pref_y)
					if d < bd:
						bd = d
						by = r.y
	return by


static func _mb_tri_closest_xz(px: float, pz: float, a: Vector3, b: Vector3, c: Vector3) -> Vector2:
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
	for e: int in 3:
		var p0: Vector3 = a if e == 0 else (b if e == 1 else c)
		var p1: Vector3 = b if e == 0 else (c if e == 1 else a)
		var dx: float = p1.x - p0.x
		var dz: float = p1.z - p0.z
		var l2: float = dx * dx + dz * dz
		var tt: float = 0.0
		if l2 > 1e-12:
			tt = clampf(((px - p0.x) * dx + (pz - p0.z) * dz) / l2, 0.0, 1.0)
		var dd: float = sqrt((px - p0.x - dx * tt) * (px - p0.x - dx * tt) + (pz - p0.z - dz * tt) * (pz - p0.z - dz * tt))
		if dd < bd:
			bd = dd
			by = p0.y + (p1.y - p0.y) * tt
	return Vector2(bd, by)


func _nav_vert(index: Dictionary, verts: PackedVector3Array,
		x: float, y: float, z: float) -> int:
	var key: String = "%d_%d_%d" % [roundi(x*100.0), roundi(y*100.0), roundi(z*100.0)]
	if not index.has(key):
		index[key] = verts.size()
		verts.append(Vector3(x, y, z))
	return int(index[key])


## cell 矩形（已外扩 clearance）是否与任一分桶内墙段相交。
## 相交判据：墙段任一端点在矩形内，或与矩形四条边相交。
func _cell_hits_blocking_wall(rect: Rect2, blocking: Array[Dictionary],
		wall_buckets: Dictionary, bucket: float) -> bool:
	var qx0: int = floori(rect.position.x / bucket)
	var qx1: int = floori((rect.position.x + rect.size.x) / bucket)
	var qz0: int = floori(rect.position.y / bucket)
	var qz1: int = floori((rect.position.y + rect.size.y) / bucket)
	var r0: Vector2 = rect.position
	var r1: Vector2 = rect.position + Vector2(rect.size.x, 0.0)
	var r2: Vector2 = rect.position + rect.size
	var r3: Vector2 = rect.position + Vector2(0.0, rect.size.y)
	for bx: int in range(qx0, qx1 + 1):
		for bz: int in range(qz0, qz1 + 1):
			var bk: String = "%d_%d" % [bx, bz]
			if not wall_buckets.has(bk):
				continue
			var arr: PackedInt32Array = wall_buckets[bk]
			for wi: int in arr:
				var w: Dictionary = blocking[wi]
				var wa: Vector3 = w["a"]
				var wb: Vector3 = w["b"]
				var p0: Vector2 = Vector2(wa.x, wa.z)
				var p1: Vector2 = Vector2(wb.x, wb.z)
				if rect.has_point(p0) or rect.has_point(p1):
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r0, r1) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r1, r2) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r2, r3) != null:
					return true
				if Geometry2D.segment_intersects_segment(p0, p1, r3, r0) != null:
					return true
	return false


## 2D 点在三角形内（XZ 平面，重心法）。
func _point_in_tri_xz(p: Vector2, a: Vector3, b: Vector3, c: Vector3) -> bool:
	var a2: Vector2 = Vector2(a.x, a.z)
	var b2: Vector2 = Vector2(b.x, b.z)
	var c2: Vector2 = Vector2(c.x, c.z)
	var d1: float = (p.x-b2.x)*(a2.y-b2.y) - (a2.x-b2.x)*(p.y-b2.y)
	var d2: float = (p.x-c2.x)*(b2.y-c2.y) - (b2.x-c2.x)*(p.y-c2.y)
	var d3: float = (p.x-a2.x)*(c2.y-a2.y) - (c2.x-a2.x)*(p.y-a2.y)
	var has_neg: bool = (d1<0) or (d2<0) or (d3<0)
	var has_pos: bool = (d1>0) or (d2>0) or (d3>0)
	return not (has_neg and has_pos)


## 坐标量化键（1e-3），用于顶点焊接与导航顶点去重。
func _vkey(v: Vector3) -> String:
	return "%d_%d_%d" % [roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0)]


## 焊接 walkable 顶点：把每个顶点坐标量化回同一代表值，使共享边精确重合。
func _weld_vertices(faces: PackedVector3Array) -> PackedVector3Array:
	var rep: Dictionary = {}
	var out: PackedVector3Array = PackedVector3Array()
	for v: Vector3 in faces:
		var key: String = _vkey(v)
		if not rep.has(key):
			rep[key] = v
		out.append(rep[key])
	return out


## walkable 三角网的连通分量数（统计用，验证碎片化 / 洞口）。
func _connected_components(faces: PackedVector3Array) -> Dictionary:
	var edge_owner: Dictionary = {}
	var parent: Dictionary = {}
	var n: int = faces.size() / 3
	for t: int in range(n):
		parent[t] = t
		var tri: Array = [faces[t * 3], faces[t * 3 + 1], faces[t * 3 + 2]]
		for e: int in range(3):
			var k: String = _edge_key(tri[e], tri[(e + 1) % 3])
			if edge_owner.has(k):
				_union(parent, t, int(edge_owner[k]))
			else:
				edge_owner[k] = t
	var sizes: Dictionary = {}
	for t: int in range(n):
		var r: int = _find(parent, t)
		sizes[r] = int(sizes.get(r, 0)) + 1
	var largest: int = 0
	for k in sizes.keys():
		largest = maxi(largest, int(sizes[k]))
	return {"components": sizes.size(), "largest": largest}


func _edge_key(a: Vector3, b: Vector3) -> String:
	var ka: String = _vkey(a)
	var kb: String = _vkey(b)
	return "%s|%s" % [ka, kb] if ka < kb else "%s|%s" % [kb, ka]


func _find(parent: Dictionary, x: int) -> int:
	while int(parent[x]) != x:
		parent[x] = parent[int(parent[x])]
		x = int(parent[x])
	return x


func _union(parent: Dictionary, x: int, y: int) -> void:
	var rx: int = _find(parent, x)
	var ry: int = _find(parent, y)
	if rx != ry:
		parent[rx] = ry


func _cfg_dict() -> Dictionary:
	if _cfg_script == null:
		return {}
	# 通过脚本常量/属性名取默认值，避免依赖具体类名
	var d: Dictionary = {}
	for prop: Dictionary in _cfg_script.get_script_property_list():
		var name: String = String(prop.get("name", ""))
		if name == "" or name.begins_with("_"):
			continue
		d[name] = _cfg.get(name)
	return d


func _count_meshes(root: Node) -> int:
	return root.find_children("*", "MeshInstance3D", true, false).size()


func _count_tag(tris: Array[Dictionary], tag: int) -> int:
	var c: int = 0
	for t in tris:
		if int(t["tag"]) == tag:
			c += 1
	return c


## 源场景文件 SHA-256。
func _sha256_file(path: String) -> String:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var data: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()


## 产物签名 = hash(配置序列化 + 场景路径 + 算法版本)。
func _signature(cfgd: Dictionary, scene_path: String) -> String:
	var keys: Array = cfgd.keys()
	keys.sort()
	var sb: String = ""
	for k in keys:
		sb += "%s=%s;" % [String(k), str(cfgd[k])]
	sb += "scene=%s;" % scene_path
	var ctx: HashingContext = HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(sb.to_utf8_buffer())
	return ctx.finish().hex_encode().substr(0, 16)
