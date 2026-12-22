## Raid layout backed by the PixelDrift Metro station kit (EmacEArt, see
## res://maps/PixelDriftMetro/LICENSE.txt). It exposes the same marker API as
## RoomGenerator so RaidLevel can swap layouts without changing raid rules.
##
## The station is a real, hand-placed scene: we instance it, move its world
## colliders onto gameplay layer 2, drop its showcase camera/vignette and reuse
## a precomputed navigation mesh for the hall component. Marker positions were
## sampled from the station's walkable surface, so every crate/hostile stands
## on actual geometry instead of a guessed grid.
class_name MetroMap
extends Node3D

## Stage 2 地板切换开关。true = 从统一产物 metro_artifact.tres 生成地板（新路径）；
## false = 回退到旧三套地板（GameplayFloor + VisualFloor + WallBaseFloor）。
## 一处切换，Stage 4 收敛时删除旧分支。
const USE_ARTIFACT_FLOOR: bool = true
## Stage 3 墙+导航切换开关。true = 导航用 artifact.nav_mesh、墙用 artifact.walls；
## false = 回退旧 carved 导航 + _prepare_world_collision 墙。与地板 flag 独立。
const USE_ARTIFACT_NAV: bool = true
const ARTIFACT_PATH: String = "res://maps/PixelDriftMetro/metro_artifact.tres"

const STATION_SCENE: String = "res://maps/PixelDriftMetro/Scenes/Demo.tscn"
## Baked offline from metro_nav.tres with every solid wall footprint removed.
## See metro_bake_nav.gd for the reproducible bake step.
const NAV_MESH: String = "res://maps/PixelDriftMetro/metro_nav_carved.tres"
const SOURCE_NAV_MESH: String = "res://maps/PixelDriftMetro/metro_nav.tres"

## Real station walls must stay solid for bullets, sight lines and AI bodies.
## The nav grid is only 2.5 m per cell, so a solid AABB carves out any cell
## whose centre (or corner) falls within this margin of it.
const NAV_CARVE_MARGIN: float = 0.45
const NAV_CARVE_CENTRE_MARGIN: float = 1.00

## Tunnel shells are one huge concave collider each (walls + arch + roof).
## Disabling the whole body made every tunnel wall walk-through, and the player
## then fell off the nav-mesh floor. Only their floor-level vertical faces are
## real walls: thin 0.2 m lips snag the capsule and the arch shoulders seal the
## concourse, so both are rejected. The surviving footprints are also carved
## out of the baked nav mesh so AI paths do not run through them.
const WALL_FACE_MIN_HEIGHT: float = 0.80
const WALL_FACE_TOP: float = 3.20
## Diagonal wall triangles have huge AABBs, so nav carving uses their longest
## edge as a line segment instead. Only cells whose centre is this close to the
## wall are removed, leaving doorways and narrow lanes intact.
const WALL_NAV_CARVE_DIST: float = 0.85

## The hall run: spawn at the west entrance, extraction on the reachable ground
## lane just in front of the east platform (the 2.1 m deck is above the nav mesh).
const SPAWN: Vector3 = Vector3(-220.0, 0.12, 35.0)
const EXTRACT: Vector3 = Vector3(57.5, 0.10, -8.75)

## Container slots: {pos, yaw, kind, tier}. Kinds follow Lootable.Kind.
const LOOT_SLOTS: Array[Dictionary] = [
	{"pos": Vector3(-197.5, 0.0, -7.5), "yaw": 0.6, "kind": 0, "tier": 0},
	{"pos": Vector3(-180.0, 0.0, -7.5), "yaw": -0.5, "kind": 1, "tier": 1},
	{"pos": Vector3(-160.0, 0.0, -7.5), "yaw": 1.2, "kind": 3, "tier": 1},
	{"pos": Vector3(-140.0, 0.0, -7.5), "yaw": -1.0, "kind": 2, "tier": 1},
	{"pos": Vector3(-192.5, 0.0, 0.0), "yaw": 0.2, "kind": 1, "tier": 0},
	{"pos": Vector3(-77.5, 2.27, -20.0), "yaw": -0.8, "kind": 4, "tier": 2},
	{"pos": Vector3(-45.83, 2.392, -21.22), "yaw": 0.9, "kind": 5, "tier": 2},
	{"pos": Vector3(-25.0, 2.0, -17.5), "yaw": -0.4, "kind": 6, "tier": 2},
	{"pos": Vector3(-12.5, 2.026, -18.85), "yaw": 0.7, "kind": 2, "tier": 1},
	{"pos": Vector3(7.5, 2.392, -18.7), "yaw": -1.1, "kind": 0, "tier": 2},
	{"pos": Vector3(17.5, 2.392, -17.6), "yaw": 0.3, "kind": 3, "tier": 1},
]

## The station is several times larger than the procedural warehouse, so it
## gets a real garrison: pairs down the west concourse, overlapping fields of
## fire on the platform, and a squad watching the extraction approach. Posts
## are snapped to the nav surface at build time, never placed inside geometry.
const ENEMY_POSTS: Array[Vector3] = [
	Vector3(-204.0, 0.12, 6.0),
	Vector3(-180.0, 0.12, 0.0),
	Vector3(-165.0, 0.12, -7.5),
	Vector3(-150.0, 0.12, -7.5),
	Vector3(-135.0, 0.12, 0.0),
	Vector3(-120.0, 0.12, -7.5),
	Vector3(-100.0, 0.12, -4.0),
	Vector3(-82.0, 0.12, 4.0),
	Vector3(-68.0, 0.12, -6.0),
	Vector3(-50.0, 0.12, 4.0),
	Vector3(-30.0, 0.12, -4.0),
	Vector3(-14.0, 0.12, 4.0),
	Vector3(-2.0, 0.12, -2.0),
	Vector3(12.0, 0.12, 4.0),
	Vector3(28.0, 0.12, -4.0),
	Vector3(40.0, 0.12, 4.0),
	Vector3(50.0, 0.12, -4.0),
	# 二层驻点（多层导航 1.2.0 重选，team-lead 2026-12-16 修订：跨平台铺开 + 间距 >=1.8m）：
	# 11 条取自 11 个不同的上层 nav 连通分量（按面积从大到小每分量 1 条），均为 nav 顶点；
	# 约束实测：精确 XZ walkable 支撑 ±0.05、in_wall 0、离墙/栏杆 >=0.45、同层边沿 >=0.45、
	# QA first-hit 支撑差 <=0.35、±1m 9x9 0.25m 锚点网格 0 miss 且射线命中本层地面
	# （|hit.y-y|<=0.45）、驻点两两间距 >=1.8m（实际最小 10.05m）；详见本轮回报。
	# 坐标顺序 = 分量面积降序（#1..#11）；y 为 nav 顶点真实楼面高（2.006 / 2.629）。
	Vector3(64.25, 2.01, -10.75),
	Vector3(-214.75, 2.01, 30.25),
	Vector3(66.25, 2.01, 20.25),
	Vector3(-241.75, 2.01, 19.25),
	Vector3(65.25, 2.01, 10.25),
	Vector3(-185.75, 2.01, -10.75),
	Vector3(124.25, 2.01, -90.75),
	Vector3(135.25, 2.01, -119.75),
	Vector3(-55.75, 2.01, -145.75),
	Vector3(53.25, 2.63, -131.75),
	Vector3(-34.75, 2.01, -39.75),
]

var spawn_pos: Vector3 = Vector3.ZERO
var enemy_pos: Vector3 = Vector3.ZERO
var loot_pos: Vector3 = Vector3.ZERO
var extract_pos: Vector3 = Vector3.ZERO
var enemy_spawns: Array[Vector3] = []
var loot_spawns: Array[Dictionary] = []
var cover_spots: Array[Dictionary] = []
var nav_region: NavigationRegion3D

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _solid_boxes: Array[Dictionary] = []
## 接口 A 批（契约 v2.1）：建图时缓存一次墙段/墙 spec，供探针零副作用读取。
## 缓存必须在 build() 入口清空——queue_free 是帧末生效，靠"清子节点"之后清缓存
## 会让同帧连续两次 build() 读到上一张图的 stale 引用。
var _artifact_wall_segments: Array = []
var _artifact_wall_spec: Array = []
var _wall_source: String = "none"   # "artifact" | "legacy" | "none"
var _baseline_key: String = ""


## 墙是否来自 artifact（探针用它决定"跑门"还是"显式 SKIP"，避免把 0 堵墙读成 0 穿透）。
func using_artifact_nav() -> bool:
	return _wall_source == "artifact"


## 墙来源显式标记："artifact" / "legacy" / "none"。flag=false 时为 "legacy" 且下面两个访问器返空。
func wall_source() -> String:
	return _wall_source


## 语义视图（缓存引用，只读）：与 artifact.wall_segments() 逐字段相等；非 artifact 来源时为空。
func artifact_walls() -> Array:
	return _artifact_wall_segments


## 权威几何视图（缓存引用，只读）：与 artifact.wall_bodies_spec() 相等；非 artifact 来源时为空。
func wall_bodies_spec() -> Array:
	return _artifact_wall_spec


## 基线标识透传（重烘/改算法即变）。建图时缓存，不在访问时再 load 资源。
func baseline_key() -> String:
	return _baseline_key


func build(seed_value: int) -> void:
	# 缓存在入口清空，不依赖 queue_free 时序（契约 v2.1 §1.3）。
	_artifact_wall_segments = []
	_artifact_wall_spec = []
	_wall_source = "none"
	_baseline_key = ""
	for child: Node in get_children():
		child.queue_free()
	enemy_spawns.clear()
	loot_spawns.clear()
	cover_spots.clear()
	_rng.seed = seed_value if seed_value != 0 else randi()

	var packed: PackedScene = load(STATION_SCENE) as PackedScene
	if packed == null:
		push_error("MetroMap: cannot load %s" % STATION_SCENE)
		_fallback_markers()
		return
	# Stage 3: 导航/墙来源二选一。地板 flag 独立，产物按需加载一次。
	var artifact: Resource = null
	if USE_ARTIFACT_FLOOR or USE_ARTIFACT_NAV:
		artifact = load(ARTIFACT_PATH) as Resource
	var mesh: NavigationMesh
	if USE_ARTIFACT_NAV and artifact != null:
		mesh = artifact.get("nav_mesh") as NavigationMesh
	else:
		mesh = load(NAV_MESH) as NavigationMesh
	var station: Node = packed.instantiate()
	# Add first: the collider filter reads each shape's world transform.
	add_child(station)
	_strip_showcase(station)
	if USE_ARTIFACT_NAV and artifact != null:
		# 新路径：停用 GLB 原始碰撞体（避免与 artifact 地板/墙双重碰撞），
		# 墙碰撞改由 artifact.wall_bodies_spec() 生成；_solid_boxes 从同一份墙段构造供敌人吸附。
		_disable_source_collision(station)
		_solid_boxes = _build_artifact_walls(artifact)
		_wall_source = "artifact"
	else:
		# 回退路径：原 _prepare_world_collision（保留墙恢复与 AABB）。
		# 此时墙不来自 artifact：两个访问器保持空数组（不编造、不返回 stale），
		# 探针靠 using_artifact_nav()==false 显式 SKIP。
		var source_mesh: NavigationMesh = load(SOURCE_NAV_MESH) as NavigationMesh
		_solid_boxes = _prepare_world_collision(station, source_mesh)
		_wall_source = "legacy"

	spawn_pos = SPAWN
	enemy_pos = ENEMY_POSTS[0]
	loot_pos = LOOT_SLOTS[0]["pos"]
	extract_pos = EXTRACT

	for slot: Dictionary in LOOT_SLOTS:
		var base: Vector3 = slot["pos"]
		var pos: Vector3 = base + Vector3(_rng.randf_range(-0.6, 0.6), 0.0,
				_rng.randf_range(-0.6, 0.6))
		var yaw: float = float(slot["yaw"]) + _rng.randf_range(-0.25, 0.25)
		loot_spawns.append({"pos": pos, "yaw": yaw,
				"kind": int(slot["kind"]), "tier": int(slot["tier"])})
		# A crate is usable cover from the side it faces: stand just in front,
		# peek around its right edge.
		var forward: Vector3 = Vector3(sin(yaw), 0.0, cos(yaw))
		var right: Vector3 = Vector3(cos(yaw), 0.0, -sin(yaw))
		cover_spots.append({
			"pos": pos + forward * 0.72,
			"out": forward,
			"peek": pos + right * 0.95,
			"top": 0.85,
			"tall": false,
		})
	for post: Vector3 in ENEMY_POSTS:
		# 二层驻点（y>=1.5）本身就是满足全部锚点约束的 nav 顶点：抖动 0.0（仍调用两次 randf_range
		# 保持 RNG 流不变），_snap_enemies_to_nav 按层吸附后原样落回该顶点；地面 17 条照旧 ±0.7。
		var jit: float = 0.0 if post.y >= 1.5 else 0.7
		enemy_spawns.append(post + Vector3(_rng.randf_range(-jit, jit), 0.0,
				_rng.randf_range(-jit, jit)))

	nav_region = NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	nav_region.navigation_mesh = mesh
	add_child(nav_region)
	# Stage 2: 地板来源二选一。导航/墙/标记/敌人/灯光都不受此开关影响。
	if USE_ARTIFACT_FLOOR:
		# 新路径：单一产物派生地板碰撞；旧三套地板不生成。
		# 若产物缺失则 push_error 并回退旧三套，保证不出现"无地板"致命态。
		if not _build_artifact_floor(artifact):
			_build_legacy_floors(station, mesh)
	else:
		# 回退路径：原样保留旧三套地板，一行 flag 即可切换。
		_build_legacy_floors(station, mesh)
	_snap_enemies_to_nav()
	_add_station_lighting(mesh)


## The demo scenes ship with a framed camera and a vignette overlay for the
## store shots; neither belongs in a first-person raid.
func _strip_showcase(station: Node) -> void:
	for node_name: String in ["DemoCamera", "Vignette"]:
		var node: Node = station.get_node_or_null(node_name)
		if node != null:
			station.remove_child(node)
			node.queue_free()
	# Keep a handful of shadow casters for atmosphere, disable the rest so the
	# station's 261 lights do not turn a raid into a slideshow.
	var shadow_budget: int = 32
	for node: Node in station.find_children("*", "Light3D", true, false):
		var enabled: Variant = node.get("shadow_enabled")
		if enabled is bool and enabled:
			shadow_budget -= 1
			if shadow_budget < 0:
				node.set("shadow_enabled", false)


## Imported GLB bodies default to layer 1; gameplay uses layer 2. Floor tiles,
## roof arches and tiny trim stay decorative (they caused the "sticky feet"),
## while anything tall that reaches the walking plane becomes a real obstacle.
## The returned AABBs also drive the nav-mesh carving below.
func _prepare_world_collision(station: Node, mesh: NavigationMesh,
		collect_wall_boxes: bool = false) -> Array[Dictionary]:
	var obstacles: Array[Dictionary] = []
	var floor_y: float = 0.0
	if mesh != null and mesh.get_vertices().size() > 0:
		floor_y = mesh.get_vertices()[0].y
	for node: Node in station.find_children("*", "CollisionShape3D", true, false):
		var shape_node: CollisionShape3D = node as CollisionShape3D
		var body: StaticBody3D = shape_node.get_parent() as StaticBody3D
		if body == null:
			continue
		var shape: ConcavePolygonShape3D = shape_node.shape as ConcavePolygonShape3D
		if shape == null:
			body.collision_layer = 2
			body.collision_mask = 0
			continue
		var box: AABB = _world_aabb(shape_node, shape)
		# Real walkable floor slabs (ground and raised platform) are thin
		# concave shapes. The nav mesh covers only part of the station, so
		# dropping these left large stretches of visible floor with no
		# collision and the player fell through. Keep them solid; they do not
		# become nav obstacles because they are walkable surface, not walls.
		if _is_walkable_floor(box, floor_y):
			body.collision_layer = 2
			body.collision_mask = 0
			continue
		# Composite arch shoulders and platform skirts have AABBs that begin
		# above the walking plane but stretch across the only ground route.
		# Their faces are not floor-level walls, so keep them decorative.
		if _is_trim_collision(box) or box.position.y > floor_y + 0.5:
			# Giant tunnel shells were previously discarded wholesale, taking
			# every wall with them. Rebuild from standing wall faces only.
			if _is_trim_collision(box) and shape != null and box.size.y > 12.0:
				if _recover_shell_walls(shape_node, body, shape, floor_y,
						obstacles, collect_wall_boxes):
					continue
			body.collision_layer = 0
			body.collision_mask = 0
			continue
		body.collision_layer = 2
		body.collision_mask = 0
		if not _is_solid_obstacle(box, floor_y):
			continue
		var lo: Vector3 = box.position
		var hi: Vector3 = box.position + box.size
		var entry: Dictionary = {"lo": lo, "hi": hi}
		if not obstacles.has(entry):
			obstacles.append(entry)
	return obstacles


## Convert a tunnel shell into a wall-only collision shape. Returns false when
## the shell has no floor-level standing wall, in which case it stays cosmetic.
func _recover_shell_walls(shape_node: CollisionShape3D, body: StaticBody3D,
		shape: ConcavePolygonShape3D, floor_y: float,
		obstacles: Array[Dictionary], collect_boxes: bool) -> bool:
	var walls: Array[Dictionary] = _collect_wall_faces(shape_node, shape, floor_y)
	if walls.is_empty():
		return false
	var faces: PackedVector3Array = PackedVector3Array()
	for wall: Dictionary in walls:
		for v: Vector3 in wall["local"]:
			faces.append(v)
	var trimmed: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	trimmed.set_faces(faces)
	shape_node.shape = trimmed
	body.collision_layer = 2
	body.collision_mask = 0
	if collect_boxes:
		for wall: Dictionary in walls:
			var tri: Array = wall["world"]
			var best_a: Vector3 = tri[0]
			var best_b: Vector3 = tri[1]
			var best_len: float = -1.0
			for e: int in range(3):
				var p: Vector3 = tri[e]
				var q: Vector3 = tri[(e + 1) % 3]
				var len: float = Vector2(p.x - q.x, p.z - q.z).length_squared()
				if len > best_len:
					best_len = len
					best_a = p
					best_b = q
			var entry: Dictionary = {
				"a": Vector3(best_a.x, floor_y, best_a.z),
				"b": Vector3(best_b.x, floor_y, best_b.z),
			}
			if not obstacles.has(entry):
				obstacles.append(entry)
	return true


## Standing wall faces: near-vertical triangles that rise at least 0.8 m from
## the walking plane. Thin trim strips (0.2 m) and roof shoulders are excluded,
## which is what used to make the recovered shells snag or seal the concourse.
func _collect_wall_faces(shape_node: CollisionShape3D,
		shape: ConcavePolygonShape3D, floor_y: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var faces: PackedVector3Array = shape.get_faces()
	var xf: Transform3D = shape_node.global_transform
	for i: int in range(0, faces.size() - 2, 3):
		var la: Vector3 = faces[i]
		var lb: Vector3 = faces[i + 1]
		var lc: Vector3 = faces[i + 2]
		var a: Vector3 = xf * la
		var b: Vector3 = xf * lb
		var c: Vector3 = xf * lc
		var min_y: float = minf(a.y, minf(b.y, c.y))
		var max_y: float = maxf(a.y, maxf(b.y, c.y))
		if min_y < floor_y - 0.45 or max_y > floor_y + WALL_FACE_TOP:
			continue
		if max_y - min_y < WALL_FACE_MIN_HEIGHT:
			continue
		var normal: Vector3 = (b - a).cross(c - a)
		if normal.length_squared() < 0.000001:
			continue
		if absf(normal.normalized().y) > 0.45:
			continue
		result.append({"local": [la, lb, lc], "world": [a, b, c]})
	return result


## True for the station's real walkable slabs: thin, wide, horizontal faces
## at the ground plane or the 2 m platform deck. Everything else that is thin
## (pipes, signs, rails) stays decorative. Keeping these solid is essential —
## the baked nav mesh only spans ~30% of the visible station floor.
func _is_walkable_floor(box: AABB, floor_y: float) -> bool:
	var s: Vector3 = box.size
	if s.y < 0.02 or s.y > 0.55:
		return false
	if s.x * s.z < 4.0:
		return false
	var top: float = box.position.y + s.y
	# Station floor slabs top out at ~0.22 m (the render surface sits above the
	# 0.08 m nav plane); platform decks at ~2.0 m. Accept both, but reject the
	# 0.3 m ledges that are only rail trim, not a walkable surface.
	if top > floor_y - 0.05 and top < floor_y + 0.30:
		return true
	if top > floor_y + 1.85 and top < floor_y + 2.10:
		return true
	return false


## A collider belongs to the physical world if it rises into a standing body's
## space. Thin floor seams and things entirely overhead are excluded.
func _is_solid_obstacle(box: AABB, floor_y: float) -> bool:
	var s: Vector3 = box.size
	if s.y < 0.45:
		return false
	var top: float = box.position.y + s.y
	if top < floor_y + 0.35 or box.position.y > floor_y + 2.75:
		return false
	if s.x * s.z < 0.25 and s.y < 1.2:
		return false
	return true


## NavigationMesh in Godot 4 cannot remove polygons in place, so rebuild it
## from the same vertices while skipping cells claimed by solid geometry.
func _carve_navmesh(source: NavigationMesh, obstacles: Array[Dictionary]) -> NavigationMesh:
	var carved: NavigationMesh = NavigationMesh.new()
	for prop: String in ["agent_radius", "agent_height", "agent_max_climb",
			"agent_max_slope", "cell_size", "cell_height", "border_size"]:
		var value: Variant = source.get(prop)
		if value != null:
			carved.set(prop, value)
	carved.vertices = source.vertices
	var verts: PackedVector3Array = source.get_vertices()
	var floor_y: float = verts[0].y if verts.size() > 0 else 0.0
	# A rail or platform skirt starts above head height at a few corridors. It
	# is a real collider for bullets, but its AABB is much wider than the thin
	# geometry and must not seal the only ground route. Expand only colliders
	# that actually start at floor level.
	var centre_carve: Array[Dictionary] = []
	var vertex_carve: Array[Dictionary] = []
	var wall_segments: Array[Dictionary] = []
	for ob: Dictionary in obstacles:
		if ob.has("a") and ob.has("b"):
			wall_segments.append(ob)
			continue
		var lo: Vector3 = ob["lo"]
		var hi: Vector3 = ob["hi"]
		var raised: bool = lo.y > floor_y + 0.5
		if raised:
			continue
		var cm: float = NAV_CARVE_CENTRE_MARGIN
		var vm: float = NAV_CARVE_MARGIN
		centre_carve.append({"lo": lo - Vector3(cm, 0.0, cm),
				"hi": hi + Vector3(cm, 0.0, cm)})
		vertex_carve.append({"lo": lo - Vector3(vm, 0.0, vm),
				"hi": hi + Vector3(vm, 0.0, vm)})
	var seen_cells: Dictionary = {}
	for pi: int in source.get_polygon_count():
		var poly: PackedInt32Array = source.get_polygon(pi)
		if poly.size() < 3:
			continue
		var centre: Vector3 = Vector3.ZERO
		var blocked: bool = false
		for vi: int in poly:
			if vi >= verts.size():
				continue
			var v: Vector3 = verts[vi]
			centre += v
			if _point_in_obstacle(v, vertex_carve):
				blocked = true
		centre /= float(poly.size())
		# The exported grid stores every cell twice with two triangulations.
		# Overlapping faces make Godot's rasterizer seal the seam between
		# neighbouring cells, so keep only one representative per 2.5 m cell.
		var cell_key: String = "%d_%d" % [roundi(centre.x * 4.0), roundi(centre.z * 4.0)]
		if seen_cells.has(cell_key):
			continue
		seen_cells[cell_key] = true
		if blocked or _point_in_obstacle(centre, centre_carve) \
				or _near_wall(centre, wall_segments):
			continue
		# The exported grid winds its quads clockwise (normals point down),
		# which Godot's edge connection pass treats as unreachable at several
		# junctions. Repack the poly facing up so the whole hall is navigable.
		var facing_up: PackedInt32Array = PackedInt32Array()
		for i: int in range(poly.size() - 1, -1, -1):
			facing_up.append(poly[i])
		carved.add_polygon(facing_up)
	carved.emit_changed()
	return carved


func _point_in_obstacle(p: Vector3, obstacles: Array[Dictionary], margin: float = 0.0) -> bool:
	for ob: Dictionary in obstacles:
		var lo: Vector3 = ob["lo"]
		var hi: Vector3 = ob["hi"]
		if p.x >= lo.x - margin and p.x <= hi.x + margin \
				and p.z >= lo.z - margin and p.z <= hi.z + margin:
			return true
	return false


## Distance from a nav-cell centre to the nearest standing wall segment. A
## narrow band keeps AI out of walls without removing the lane beside them.
func _near_wall(p: Vector3, segments: Array[Dictionary]) -> bool:
	for seg: Dictionary in segments:
		var a: Vector3 = seg["a"]
		var b: Vector3 = seg["b"]
		var ab: Vector2 = Vector2(b.x - a.x, b.z - a.z)
		var len2: float = ab.length_squared()
		var t: float = 0.0
		if len2 > 0.000001:
			t = clampf((Vector2(p.x - a.x, p.z - a.z)).dot(ab) / len2, 0.0, 1.0)
		var q: Vector2 = Vector2(a.x, a.z) + ab * t
		if Vector2(p.x, p.z).distance_to(q) < WALL_NAV_CARVE_DIST:
			return true
	return false


func _world_aabb(shape_node: CollisionShape3D, shape: ConcavePolygonShape3D) -> AABB:
	var faces: PackedVector3Array = shape.get_faces()
	if faces.is_empty():
		return AABB()
	var xf: Transform3D = shape_node.global_transform
	var lo: Vector3 = xf * faces[0]
	var hi: Vector3 = lo
	for v: Vector3 in faces:
		var p: Vector3 = xf * v
		lo = Vector3(minf(lo.x, p.x), minf(lo.y, p.y), minf(lo.z, p.z))
		hi = Vector3(maxf(hi.x, p.x), maxf(hi.y, p.y), maxf(hi.z, p.z))
	return AABB(lo, hi - lo)


## Floors are replaced by the smooth nav-mesh slab below; arch tops sit above
## the player's reach; tiny trim (bolts, rails, signs) only snags the capsule.
func _is_trim_collision(box: AABB) -> bool:
	var size: Vector3 = box.size
	var footprint: float = size.x * size.z
	if box.position.y > 2.75:
		return true
	# The giant arch/tunnel shells span 70 x 70 x 29 m. Their mesh includes the
	# curved roof shoulders down to the floor, so their colliders form solid
	# curtains straight across the concourse the nav mesh says is walkable.
	# Keep the visuals; the nav mesh is the authority on where a raid can go.
	if footprint > 250.0 and size.y > 12.0:
		return true
	if size.y < 0.45 and footprint > 0.6:
		return true
	if footprint < 0.30 and size.y < 1.2:
		return true
	return false


## Stage 3：停用 GLB 原始碰撞体（layer 0），避免与 artifact 地板/墙双重碰撞。
## 视觉网格保留；玩家/子弹/敌人只与 artifact 派生的碰撞交互。
func _disable_source_collision(station: Node) -> void:
	for n: Node in station.find_children("*", "StaticBody3D", true, false):
		var body: StaticBody3D = n as StaticBody3D
		body.collision_layer = 0
		body.collision_mask = 0


## Stage 3：从 artifact.walls 生成墙体碰撞（layer 2），每段独立 StaticBody + BoxShape3D。
## 独立 body 是关键：测试门 static_body_aabbs() 把每个 body 的子 shape 合成一个 AABB，
## 若把 3621 段塞进一个 body 会合成覆盖全图的大 AABB，导致 M5 "高窄墙" 判据失效。
## 返回同格式 _solid_boxes（lo/hi AABB），供 _snap_enemies_to_nav 过滤贴墙吸附点。
func _build_artifact_walls(artifact: Resource) -> Array[Dictionary]:
	var boxes: Array[Dictionary] = []
	if artifact == null:
		return boxes
	# 墙 body 的唯一来源：artifact.wall_bodies_spec()（契约 v2.1）。厚度与 yaw 都不在此另算。
	var spec: Array = artifact.call("wall_bodies_spec")
	_artifact_wall_spec = spec
	_artifact_wall_segments = artifact.call("wall_segments")
	_baseline_key = str(artifact.call("baseline_key"))
	var thickness: float = float(artifact.get("wall_thickness"))
	if thickness <= 0.0:
		push_warning("MetroMap: artifact.wall_thickness 缺失/非法，回退 0.3（旧产物兼容）")
		thickness = 0.3
	# 固定容器：探针按 map/ArtifactWalls 收墙，不会把 ArtifactFloor 或其它 layer2 碰撞卷进来。
	var container: Node3D = Node3D.new()
	container.name = "ArtifactWalls"
	add_child(container)
	for i: int in spec.size():
		var s: Dictionary = spec[i]
		var body: StaticBody3D = StaticBody3D.new()
		body.name = "Wall%d" % i
		body.collision_layer = 2
		body.collision_mask = 0
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = s["size"]
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		col.position = s["pos"]
		col.rotation.y = float(s["yaw"])
		body.add_child(col)
		container.add_child(body)
	# _solid_boxes：敌人吸附的粗筛，不是墙碰撞几何源（契约 §2.3 明确保留）。
	# 只收地面层墙（bottom<0.6），全量 3621 会让 _snap_enemies_to_nav 的
	# _point_in_obstacle 循环退化到数十秒。
	for w in _artifact_wall_segments:
		var a: Vector3 = w["a"]
		var b: Vector3 = w["b"]
		var bottom: float = float(w["bottom"])
		var top: float = float(w["top"])
		if bottom < 0.6:
			var lo: Vector3 = Vector3(minf(a.x, b.x) - thickness, bottom, minf(a.z, b.z) - thickness)
			var hi: Vector3 = Vector3(maxf(a.x, b.x) + thickness, top, maxf(a.z, b.z) + thickness)
			boxes.append({"lo": lo, "hi": hi})
	return boxes


## Stage 2 新地板路径：从统一产物 metro_artifact.tres 的 walkable 三角网生成碰撞。
## 采用 Stage 1 实测验证的逐三角凸棱柱（外扩 0.09 / 顶 +0.02 / 底 -0.35），
## 不用单个 ConcavePolygonShape3D（真实多层重叠面覆盖率仅 74%）。
## 返回值：true=产物地板已生成；false=产物缺失/损坏，调用方回退旧三套。
func _build_artifact_floor(artifact: Resource) -> bool:
	if artifact == null:
		push_warning("MetroMap: artifact missing (%s), falling back to legacy floors" % ARTIFACT_PATH)
		return false
	var walk: PackedVector3Array = artifact.get("walkable") as PackedVector3Array
	if walk == null or walk.size() < 3:
		push_warning("MetroMap: artifact walkable empty, falling back to legacy floors")
		return false
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "ArtifactFloor"
	body.collision_layer = int(artifact.get("gameplay_layer")) if artifact.get("gameplay_layer") != null else 2
	body.collision_mask = 0
	var count: int = walk.size() / 3
	for t: int in range(count):
		var a: Vector3 = walk[t * 3]
		var b: Vector3 = walk[t * 3 + 1]
		var c: Vector3 = walk[t * 3 + 2]
		var n: Vector3 = (b - a).cross(c - a)
		if n.y <= 0.0:
			continue
		var centre: Vector3 = (a + b + c) / 3.0
		var points: PackedVector3Array = PackedVector3Array()
		for v: Vector3 in [a, b, c]:
			var out: Vector3 = Vector3(v.x - centre.x, 0.0, v.z - centre.z)
			if out.length_squared() > 0.000001:
				out = out.normalized() * 0.09
			var p: Vector3 = v + out
			points.append(Vector3(p.x, p.y + 0.02, p.z))
			points.append(Vector3(p.x, p.y - 0.35, p.z))
		var shape: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		shape.set_points(points)
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
	add_child(body)
	return true


## Stage 2 回退路径：原旧三套地板，原样保留供 flag=false 与产物缺失时使用。
func _build_legacy_floors(station: Node, mesh: NavigationMesh) -> void:
	_build_gameplay_floor(mesh)
	_build_visual_floor(station)
	var wall_floor_y: float = 0.0
	var nav_verts: PackedVector3Array = mesh.get_vertices() if mesh != null else PackedVector3Array()
	if nav_verts.size() > 0:
		wall_floor_y = nav_verts[0].y
	_seal_shell_wall_base(station, wall_floor_y)


## The baked nav mesh only spans the central concourse (~30% of the visible
## station), so nav-only floors leave most side rooms and track halls with no
## collision at all. Scan the real station meshes for upward-facing horizontal
## faces and give EACH triangle its own thin convex slab, expanded slightly in
## XZ so neighbours overlap. A previous 1 m cell/convex-hull pass left 4.6% of
## edge samples in a gap because a triangle was keyed by only its first vertex.
func _build_visual_floor(station: Node) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "VisualFloor"
	body.collision_layer = 2
	body.collision_mask = 0
	for n: Node in station.find_children("*", "MeshInstance3D", true, false):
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
				var normal: Vector3 = (b - a).cross(c - a)
				if normal.length_squared() < 0.0001:
					continue
				if normal.normalized().y < 0.75:
					continue
				var y: float = (a.y + b.y + c.y) / 3.0
				if y < -0.5 or y > 2.7:
					continue
				var centre: Vector3 = (a + b + c) / 3.0
				var points: PackedVector3Array = PackedVector3Array()
				for v: Vector3 in [a, b, c]:
					# Grow each vertex away from the triangle centre so this
					# slab overlaps its neighbours and seals the shared edge.
					var out: Vector3 = Vector3(v.x - centre.x, 0.0, v.z - centre.z)
					if out.length_squared() > 0.000001:
						out = out.normalized() * 0.09
					else:
						out = Vector3.ZERO
					var p: Vector3 = v + out
					points.append(Vector3(p.x, y + 0.02, p.z))
					points.append(Vector3(p.x, y - 0.35, p.z))
				var shape: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
				shape.set_points(points)
				var col: CollisionShape3D = CollisionShape3D.new()
				col.shape = shape
				body.add_child(col)
	add_child(body)


## The arch/tunnel turn kits have no upward floor triangles right beside their
## walls — the visible floor stops short of the wall base, leaving a strip where
## a body hugging the wall falls straight through. `_build_visual_floor` can only
## cover triangles that exist, so seal these strips with a thin slab under every
## near-vertical wall face at floor level. The slab is a box aligned to the
## wall's longest horizontal edge, wide enough to bridge the gap but shallow
## enough not to become a ledge.
func _seal_shell_wall_base(station: Node, floor_y: float) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "WallBaseFloor"
	body.collision_layer = 2
	body.collision_mask = 0
	var seen: Dictionary = {}
	# Include every concave collider, even cosmetic ones: the wall-base gap is
	# visual geometry that was stripped from the collision set.
	for node: Node in station.find_children("*", "CollisionShape3D", true, false):
		var shape_node: CollisionShape3D = node as CollisionShape3D
		var shape: ConcavePolygonShape3D = shape_node.shape as ConcavePolygonShape3D
		if shape == null:
			continue
		var faces: PackedVector3Array = shape.get_faces()
		if faces.size() < 3:
			continue
		var xf: Transform3D = shape_node.global_transform
		var box: AABB = _world_aabb(shape_node, shape)
		# Only the big tunnel shells/arch kits have this wall-base gap. Small
		# props already sit on visible floor and need no extra slab. The turn
		# kits are trimmed to ~2 m tall, so do not reject on height — rely on
		# the footprint and the per-face standing-wall test below instead.
		if box.size.y < 0.5 or box.size.x * box.size.z < 40.0:
			continue
		for i: int in range(0, faces.size() - 2, 3):
			var a: Vector3 = xf * faces[i]
			var b: Vector3 = xf * faces[i + 1]
			var c: Vector3 = xf * faces[i + 2]
			var min_y: float = minf(a.y, minf(b.y, c.y))
			var max_y: float = maxf(a.y, maxf(b.y, c.y))
			# Standing wall segment: near-vertical, rising off the walking plane.
			if min_y > floor_y + 0.45 or max_y < floor_y - 0.20:
				continue
			if max_y - min_y < WALL_FACE_MIN_HEIGHT:
				continue
			var n: Vector3 = (b - a).cross(c - a)
			if n.length_squared() < 0.000001 or absf(n.normalized().y) > 0.45:
				continue
			# Longest horizontal edge defines the wall run.
			var edge_a: Vector3 = a
			var edge_b: Vector3 = b
			var best: float = -1.0
			for e: int in range(3):
				var p: Vector3 = [a, b, c][e]
				var q: Vector3 = [a, b, c][(e + 1) % 3]
				var len2: float = Vector2(p.x - q.x, p.z - q.z).length_squared()
				if len2 > best:
					best = len2
					edge_a = p
					edge_b = q
			if best < 0.04:
				continue
			var mid: Vector3 = (edge_a + edge_b) * 0.5
			var key: String = "%d_%d" % [roundi(mid.x * 2.0), roundi(mid.z * 2.0)]
			if seen.has(key):
				continue
			seen[key] = true
			var run: Vector3 = edge_b - edge_a
			var length: float = Vector2(run.x, run.z).length()
			var yaw: float = atan2(-run.z, run.x)
			var shape_box: BoxShape3D = BoxShape3D.new()
			# Local +X runs along the wall, local +Z spans inward/outward.
			# Top face must sit flush with the visible floor (~0.10 m) so the
			# strip is not a step the capsule can catch on.
			var strip_top: float = floor_y + 0.02
			var strip_thickness: float = 0.40
			shape_box.size = Vector3(length + 0.9, strip_thickness, 3.6)
			var col: CollisionShape3D = CollisionShape3D.new()
			col.shape = shape_box
			col.position = Vector3(mid.x, strip_top - strip_thickness * 0.5, mid.z)
			col.rotation.y = yaw
			body.add_child(col)
	if body.get_child_count() > 0:
		add_child(body)


## One convex prism per nav-mesh polygon gives a seam-free floor at exactly the
## height the AI already considers walkable. Prisms have real thickness so the
## physics engine treats them as solid instead of degenerate planes.
func _build_gameplay_floor(mesh: NavigationMesh) -> void:
	if mesh == null:
		return
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "GameplayFloor"
	body.collision_layer = 2
	body.collision_mask = 0
	var verts: PackedVector3Array = mesh.get_vertices()
	var polygons: int = mesh.get_polygon_count()
	for i: int in polygons:
		var poly: PackedInt32Array = mesh.get_polygon(i)
		if poly.size() < 3:
			continue
		var points: PackedVector3Array = PackedVector3Array()
		var centre: Vector3 = Vector3.ZERO
		var count: int = 0
		for vi: int in poly:
			if vi < 0 or vi >= verts.size():
				continue
			centre += verts[vi]
			count += 1
		if count == 0:
			continue
		centre /= float(count)
		for vi: int in poly:
			if vi < 0 or vi >= verts.size():
				continue
			var v: Vector3 = verts[vi]
			# Grow each slab slightly past the nav cell so a path that hugs an
			# edge cannot walk off into a gap between two polygons.
			var outward: Vector3 = Vector3(v.x - centre.x, 0.0, v.z - centre.z)
			if outward.length_squared() > 0.0001:
				v += outward.normalized() * 0.35
			points.append(v + Vector3(0.0, 0.025, 0.0))
			points.append(v + Vector3(0.0, -0.30, 0.0))
		if points.size() < 6:
			continue
		var shape: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		shape.set_points(points)
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
	add_child(body)


## The pack concentrates its lamps in the central hall and hangs the rest 20 m
## above the floor with a 9 m falloff, leaving the west concourse and platform
## approach almost black. Lay a grid of shadowless raid lamps over the walkable
## cells and add one soft directional fill so no corridor is unreadable.
func _add_station_lighting(mesh: NavigationMesh) -> void:
	if mesh == null:
		return
	var fill: DirectionalLight3D = DirectionalLight3D.new()
	fill.name = "StationFill"
	fill.light_energy = 0.32
	fill.light_color = Color(0.86, 0.91, 1.0)
	fill.shadow_enabled = false
	fill.rotation_degrees = Vector3(-58.0, -28.0, 0.0)
	add_child(fill)

	var verts: PackedVector3Array = mesh.get_vertices()
	var cells: Dictionary = {}
	var warm: bool = false
	for pi: int in mesh.get_polygon_count():
		var poly: PackedInt32Array = mesh.get_polygon(pi)
		if poly.size() < 3:
			continue
		var centre: Vector3 = Vector3.ZERO
		var count: int = 0
		for vi: int in poly:
			if vi < 0 or vi >= verts.size():
				continue
			centre += verts[vi]
			count += 1
		if count == 0:
			continue
		centre /= float(count)
		var key: String = "%d_%d" % [roundi(centre.x / 24.0), roundi(centre.z / 16.0)]
		if cells.has(key):
			continue
		cells[key] = true
		var lamp: OmniLight3D = OmniLight3D.new()
		lamp.name = "RaidLamp%d" % cells.size()
		lamp.position = centre + Vector3(0.0, 3.6, 0.0)
		lamp.omni_range = 22.0
		lamp.light_energy = 3.8
		lamp.light_color = Color(1.0, 0.90, 0.76) if warm else Color(0.78, 0.88, 1.0)
		lamp.shadow_enabled = false
		add_child(lamp)
		warm = not warm


## 预计算每个多边形的中心与最大顶点半径，供 _snap_enemies_to_nav 做距离预筛。
## 单品 O(polys)，之后每个敌人只精算"中心距 <= 判定半径 + 半径"的少数多边形。
## 旧实现是 敌人 × 全量多边形 全遍历：旧人工网格几百面尚可，artifact 网格 15644 面
## 会退化到 40s（实测），必须预筛。
func _nav_poly_proxies(mesh: NavigationMesh) -> Dictionary:
	var verts: PackedVector3Array = mesh.get_vertices()
	var count: int = mesh.get_polygon_count()
	var centres: PackedVector3Array = PackedVector3Array()
	var radii: PackedFloat32Array = PackedFloat32Array()
	centres.resize(count)
	radii.resize(count)
	for pi: int in count:
		var poly: PackedInt32Array = mesh.get_polygon(pi)
		var centre: Vector3 = Vector3.ZERO
		var used: int = 0
		for vi: int in poly:
			if vi < 0 or vi >= verts.size():
				continue
			centre += verts[vi]
			used += 1
		if used > 0:
			centre /= float(used)
		centres[pi] = centre
		var r: float = 0.0
		for vi: int in poly:
			if vi < 0 or vi >= verts.size():
				continue
			r = maxf(r, centre.distance_to(verts[vi]))
		radii[pi] = r
	return {"centres": centres, "radii": radii}


## 按层吸附（多层导航 1.2.0）：只找与驻点"同高度层"（|v.y - p.y| <= 0.35）的 nav 顶点，
## 取 XZ 最近者；不取全局最近、不取 min-y —— 二层层驻点永不被吸到地面（反之亦然）。
## 顶点按 2m 桶预分，42 个驻点 × 4 万顶点不做全扫。找不到同层顶点（>1.6m）则保持原位。
func _snap_enemies_to_nav() -> void:
	if nav_region == null or nav_region.navigation_mesh == null:
		return
	var mesh: NavigationMesh = nav_region.navigation_mesh
	var verts: PackedVector3Array = mesh.get_vertices()
	const BUCKET: float = 2.0
	const LAYER_TOL: float = 0.35
	const REACH: float = 1.6
	var buckets: Dictionary = {}
	for vi: int in verts.size():
		var v: Vector3 = verts[vi]
		var bk: String = "%d_%d" % [floori(v.x / BUCKET), floori(v.z / BUCKET)]
		if not buckets.has(bk):
			buckets[bk] = []
		(buckets[bk] as Array).append(vi)
	for i: int in enemy_spawns.size():
		var p: Vector3 = enemy_spawns[i]
		var best_v: Vector3 = p
		var best_d: float = REACH * REACH
		var found: bool = false
		for bx: int in range(floori((p.x - REACH) / BUCKET), floori((p.x + REACH) / BUCKET) + 1):
			for bz: int in range(floori((p.z - REACH) / BUCKET), floori((p.z + REACH) / BUCKET) + 1):
				var arr: Array = buckets.get("%d_%d" % [bx, bz], [])
				for vi: int in arr:
					var v: Vector3 = verts[vi]
					if absf(v.y - p.y) > LAYER_TOL:
						continue
					var d: float = (v.x - p.x) * (v.x - p.x) + (v.z - p.z) * (v.z - p.z)
					if d < best_d:
						best_d = d
						best_v = v
						found = true
		if found:
			enemy_spawns[i] = best_v


## [旧] 多边形边/中心吸附（多层导航 1.2.0 起改用按层顶点吸附；保留备查，不再调用）。
## Enemy posts were sampled by hand; nudge each one onto the nav surface so a
## random jitter never drops a sentinel inside a wall or off a platform. This
## reads the mesh resource directly — querying NavigationServer here would run
## before the server's first synchronisation and silently fail.
func _snap_enemies_to_nav_legacy() -> void:
	if nav_region == null or nav_region.navigation_mesh == null:
		return
	var mesh: NavigationMesh = nav_region.navigation_mesh
	var verts: PackedVector3Array = mesh.get_vertices()
	var poly_count: int = mesh.get_polygon_count()
	var proxies: Dictionary = _nav_poly_proxies(mesh)
	var centres: PackedVector3Array = proxies["centres"]
	var radii: PackedFloat32Array = proxies["radii"]
	var max_r: float = 0.0
	for pi: int in poly_count:
		max_r = maxf(max_r, radii[pi])
	# 判定半径与原逻辑一致：贴边吸附 4m、退回中心 12m。
	# 预筛是等价剪枝——多边形任一点都在其中心 max_r 内，故中心距 > 4+max_r 的
	# 多边形不可能提供 4m 内的边点；中心距 > 12 的多边形中心本身也过不了 12m 判据。
	const EDGE_REACH: float = 4.0
	const CENTRE_REACH: float = 12.0
	var edge_lim: float = (EDGE_REACH + max_r) * (EDGE_REACH + max_r)
	var centre_lim: float = CENTRE_REACH * CENTRE_REACH
	for i: int in enemy_spawns.size():
		var p: Vector3 = enemy_spawns[i]
		var best: Vector3 = p
		var best_d: float = 1e9
		# Edges are the nicest posts, but a cell boundary can hug a wall face;
		# never drop a sentinel into a collider we deliberately kept solid.
		for pi: int in poly_count:
			if p.distance_squared_to(centres[pi]) > edge_lim:
				continue
			var poly: PackedInt32Array = mesh.get_polygon(pi)
			for vi: int in poly.size():
				var vi2: int = (vi + 1) % poly.size()
				if poly[vi] >= verts.size() or poly[vi2] >= verts.size():
					continue
				var a: Vector3 = verts[poly[vi]]
				var b: Vector3 = verts[poly[vi2]]
				var ab: Vector3 = b - a
				var len2: float = ab.length_squared()
				var t: float = 0.0
				if len2 > 0.000001:
					t = clampf((p - a).dot(ab) / len2, 0.0, 1.0)
				var candidate: Vector3 = a + ab * t
				if _point_in_obstacle(candidate, _solid_boxes, 0.7):
					continue
				var d: float = p.distance_to(candidate)
				if d < best_d:
					best_d = d
					best = candidate
		if best_d < EDGE_REACH:
			enemy_spawns[i] = best
			continue
		# Fall back to the nearest cell centre rather than leaving a hostile
		# standing inside a pillar when its post was carved away.
		var centre_d: float = 1e9
		for pi: int in poly_count:
			if p.distance_squared_to(centres[pi]) > centre_lim:
				continue
			var centre: Vector3 = centres[pi]
			if _point_in_obstacle(centre, _solid_boxes, 0.7):
				continue
			var d: float = p.distance_to(centre)
			if d < centre_d:
				centre_d = d
				best = centre
		if centre_d < CENTRE_REACH:
			enemy_spawns[i] = best


## Keeps the raid functional even if the downloaded pack is missing.
func _fallback_markers() -> void:
	spawn_pos = Vector3(0, 0.12, 0)
	enemy_pos = Vector3(-18, 0.12, -12)
	loot_pos = Vector3(-10, 0.12, -6)
	extract_pos = Vector3(20, 0.12, -20)
	loot_spawns.append({"pos": loot_pos, "yaw": 0.0, "kind": 0, "tier": 0})
	enemy_spawns.append(enemy_pos)
