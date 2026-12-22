extends RefCounted
## 地图不变量通用探针接口（framework-design.md §6）。
## RoomGenerator / MetroMap / P0 重构后的新地图只要保持标记 API 即可零改动复用。
## 通过 preload 引用，无 class_name。

const FLOOR_LAYER: int = 2          # 玩法碰撞层（日志：墙/地/子弹/玩家均 layer 2）

var map: Node   # 被测地图实例（已 build 并入树）

func _init(map_node: Node = null) -> void:
	map = map_node

func build(seed_value: int) -> void:
	map.call("build", seed_value)

func spawn() -> Vector3:
	return map.get("spawn_pos")

func extract() -> Vector3:
	return map.get("extract_pos")

func enemies() -> Array:
	var v = map.get("enemy_spawns")
	return v.duplicate() if v != null else []

func loot() -> Array:
	var v = map.get("loot_spawns")
	return v.duplicate() if v != null else []

func navmesh() -> NavigationMesh:
	var region: NavigationRegion3D = map.get("nav_region")
	return region.navigation_mesh if region != null else null

func nav_region() -> NavigationRegion3D:
	return map.get("nav_region") as NavigationRegion3D

func world() -> World3D:
	return map.get_world_3d() if map != null and is_instance_valid(map) else null

## 从 from 向下射线 depth 米，返回 layer FLOOR_LAYER 首个命中。
## 用 dict 的 hit 字段区分"命中 y=0 地板"与"未命中"（避免 Vector3.ZERO 二义性）。
func ray_down(from: Vector3, depth: float = 8.0) -> Dictionary:
	var w: World3D = world()
	if w == null or w.direct_space_state == null:
		return {"hit": false, "y": 0.0, "pos": Vector3.ZERO}
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0, -depth, 0))
	q.collision_mask = FLOOR_LAYER
	var hit: Dictionary = w.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return {"hit": false, "y": 0.0, "pos": Vector3.ZERO}
	var p: Vector3 = hit.get("position", Vector3.ZERO)
	return {"hit": true, "y": p.y, "pos": p}

## 稳健地板探测：中心射线 miss 时，在 ±0.3m 四邻域重试（消除采样点落在面边界/
## 门洞投影造成的假阳性）。语义="该位置附近存在可行走地板"，阈值 miss==0 不变。
func ray_down_robust(from: Vector3, depth: float = 10.0) -> Dictionary:
	var r: Dictionary = ray_down(from, depth)
	if r["hit"]:
		return r
	var probe: float = 0.3
	for off in [Vector3(probe, 0, 0), Vector3(-probe, 0, 0),
			Vector3(0, 0, probe), Vector3(0, 0, -probe)]:
		var rr: Dictionary = ray_down(from + off, depth)
		if rr["hit"]:
			return rr
	return r

## 收集地图子树下所有 StaticBody3D 的全局 AABB（供"点是否在墙内"检测，只读）。
## layer_mask == 0（默认）：不限层，凡有碰撞体的 body 都收——M5 等既有门沿用此严格全集，不放松。
## layer_mask > 0：只收 collision_layer 含该位的 body。
##   用途：导航层判据（INV-06/08）的"墙"必须是"物理上真的挡人"的墙。
##   依据（2026-12-14 归因）：MetroMap._disable_source_collision() 把 GLB 原始碰撞体置
##   collision_layer=0 / mask=0（视觉网格保留，物理不再参与）。这些 body 不算墙，
##   否则会把"artifact 导航按真实墙雕刻后、与已停用旧碰撞体的 0.1~0.2m 偏移"
##   误判为导航穿墙（实测 METRO 33/9953 条穿透边 100% 命中 layer 0 body，
##   命中 layer 2 真实墙的 = 0）。这是判据归位，不是放宽阈值。
func static_body_aabbs(layer_mask: int = 0) -> Array[AABB]:
	var out: Array[AABB] = []
	if map == null:
		return out
	_collect(map, out, layer_mask)
	return out

## 只收指定子树下的 StaticBody AABB（供"墙只在 ArtifactWalls 容器里"的选择器用）。
func static_body_aabbs_in(root: Node, layer_mask: int = 0) -> Array[AABB]:
	var out: Array[AABB] = []
	if root == null:
		return out
	_collect(root, out, layer_mask)
	return out

func _collect(node: Node, out: Array[AABB], layer_mask: int = 0) -> void:
	if node is StaticBody3D:
		var body: StaticBody3D = node
		if layer_mask > 0 and (body.collision_layer & layer_mask) == 0:
			for c in body.get_children():
				_collect(c, out, layer_mask)
			return
		var body_aabb: AABB = AABB()
		var has: bool = false
		for c in body.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).shape != null:
				var cs: CollisionShape3D = c
				var g: AABB = cs.global_transform * _shape_aabb(cs.shape)
				if not has:
					body_aabb = g
					has = true
				else:
					body_aabb = body_aabb.merge(g)
		if has:
			out.append(body_aabb)
	for c in node.get_children():
		_collect(c, out, layer_mask)

func _shape_aabb(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		var s: Vector3 = (shape as BoxShape3D).size
		return AABB(-s * 0.5, s)
	if shape is SphereShape3D:
		var r: float = (shape as SphereShape3D).radius
		return AABB(Vector3(-r, -r, -r), Vector3(r * 2, r * 2, r * 2))
	if shape is CapsuleShape3D:
		var cap: CapsuleShape3D = shape
		var r: float = cap.radius
		var h: float = cap.height
		return AABB(Vector3(-r, -h * 0.5, -r), Vector3(r * 2, h, r * 2))
	if shape is ConcavePolygonShape3D:
		var faces: PackedVector3Array = (shape as ConcavePolygonShape3D).get_faces()
		return _points_aabb(faces)
	if shape is ConvexPolygonShape3D:
		var pts: PackedVector3Array = (shape as ConvexPolygonShape3D).points
		return _points_aabb(pts)
	return AABB()

func _points_aabb(pts: PackedVector3Array) -> AABB:
	if pts.is_empty():
		return AABB()
	var mn: Vector3 = pts[0]
	var mx: Vector3 = pts[0]
	for v in pts:
		mn = mn.min(v)
		mx = mx.max(v)
	return AABB(mn, mx - mn)
