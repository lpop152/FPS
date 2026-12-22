extends "res://_qa_harness/qa/QATestCase.gd"
## ARCHIVED ONE-OFF PROBE (not auto-discovered: TestRunner only scans suites/).
## Re-run recipe: copy this file to tests/suites/invariants/test_zz_p0_oldprobe.gd,
## run tests/runner/run_all.ps1, read the [QA-P0-OLD] line, then delete the copy.
## ----
## ONE-OFF PROBE (P0 floor-anchor gate evidence, 2026-12-16).
## Loads the pre-P0 artifact backup (.tres from %TEMP%), rebuilds the Stage-2 floor
## colliders from its `walkable` triangles with the SAME recipe MetroMap._build_artifact_floor
## uses (probe-local copy; product code is NOT touched), then measures the spawn anchor on
## the old geometry vs the live (new) geometry:
##   - spawn straight-down ray (1m above anchor, 30m deep, layer 2)
##   - +-2m 17x17 grid @0.25m misses
## Purpose: prove tests/suites/invariants/test_floor_anchors.gd would go RED on the old
## artifact (spawn area hole) and is GREEN on the rebaked one.
## IMPORTANT: the live RaidLevel instance must be freed AND its physics bodies flushed
## (wait frames) before the old-floor measurement, otherwise the rays hit the NEW floor.
## This file is temporary and is deleted after the evidence run.
## Output strings stay ASCII.

const MapProbeAdapter = preload("res://_qa_harness/qa/MapProbeAdapter.gd")
const OLD_PATH: String = "C:/Users/99523/AppData/Local/Temp/metro_artifact_backup_before_p0.tres"
const SEED: int = 20261214
const GRID_HALF: float = 2.0
const GRID_STEP: float = 0.25
const RAY_UP: float = 1.0
const RAY_DEPTH: float = 30.0

func run() -> void:
	suite_name = "probe/p0_old_artifact"
	RunState.selected_map = RunState.MAP_METRO
	RunState.begin_raid(SEED)
	var packed: PackedScene = load("res://scenes/RaidLevel.tscn")
	a.not_null(packed, "RaidLevel.tscn loadable")
	if packed == null:
		return
	var inst: Node = packed.instantiate()
	attach(inst)
	for i: int in 12:
		await get_tree().process_frame
	var rooms = inst.get("_rooms")
	a.not_null(rooms, "metro _rooms built")
	if rooms == null:
		inst.queue_free()
		return
	var adapter_new = MapProbeAdapter.new(rooms)
	var spawn: Vector3 = adapter_new.spawn()
	# --- new artifact (live scene) ---
	var new_ray: Dictionary = adapter_new.ray_down(spawn + Vector3(0, RAY_UP, 0), RAY_DEPTH)
	var new_miss: int = _grid_miss(adapter_new, spawn)
	# --- free the live scene and flush physics BEFORE measuring old geometry ---
	inst.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	# --- old artifact backup (rebuilt floors only, same world, new floor gone) ---
	var art: Resource = ResourceLoader.load(OLD_PATH)
	a.not_null(art, "old artifact backup loadable: " + OLD_PATH)
	var holder: Node3D = Node3D.new()
	holder.name = "OldProbeHolder"
	add_child(holder)
	var tri_count: int = 0
	if art != null:
		tri_count = _build_old_floor(holder, art)
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	var adapter_old = MapProbeAdapter.new(holder)
	var old_ray: Dictionary = adapter_old.ray_down(spawn + Vector3(0, RAY_UP, 0), RAY_DEPTH)
	var old_miss: int = _grid_miss(adapter_old, spawn)
	var old_drop: float = absf(float(old_ray["y"]) - spawn.y) if bool(old_ray["hit"]) else 999.0
	var new_drop: float = absf(float(new_ray["y"]) - spawn.y) if bool(new_ray["hit"]) else 999.0
	print("[QA-P0-OLD] spawn at=(%.2f,%.2f,%.2f) old_floor_tris=%d | OLD ray_hit=%s hit_y_dev=%.2f grid_miss=%d/289 | NEW ray_hit=%s hit_y_dev=%.2f grid_miss=%d/289" % [
		spawn.x, spawn.y, spawn.z, tri_count, bool(old_ray["hit"]), old_drop, old_miss,
		bool(new_ray["hit"]), new_drop, new_miss])
	a.ok(old_miss > 200, "probe would be RED on old artifact (old spawn grid miss=%d/289 > 200)" % old_miss)
	a.eq(new_miss, 0, "probe is GREEN on new artifact (new spawn grid miss=0/289)")
	holder.queue_free()
	await get_tree().process_frame

func _grid_miss(adapter, anchor: Vector3) -> int:
	var n: int = int(round(GRID_HALF * 2.0 / GRID_STEP)) + 1
	var miss: int = 0
	for gx: int in n:
		for gz: int in n:
			var x: float = anchor.x - GRID_HALF + float(gx) * GRID_STEP
			var z: float = anchor.z - GRID_HALF + float(gz) * GRID_STEP
			var rr: Dictionary = adapter.ray_down(Vector3(x, anchor.y + RAY_UP, z), RAY_DEPTH)
			if not bool(rr["hit"]):
				miss += 1
	return miss

## Probe-local copy of the Stage-2 floor collider recipe (convex prism per walkable tri):
## XZ expand 0.09, top y+0.02, bottom y-0.35; triangles with n.y<=0 skipped.
func _build_old_floor(holder: Node3D, art: Resource) -> int:
	var walk: PackedVector3Array = art.get("walkable") as PackedVector3Array
	if walk == null or walk.size() < 3:
		return 0
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "OldArtifactFloor"
	body.collision_layer = 2
	body.collision_mask = 0
	var count: int = walk.size() / 3
	var built: int = 0
	for t: int in count:
		var va: Vector3 = walk[t * 3]
		var vb: Vector3 = walk[t * 3 + 1]
		var vc: Vector3 = walk[t * 3 + 2]
		var n: Vector3 = (vb - va).cross(vc - va)
		if n.y <= 0.0:
			continue
		var centre: Vector3 = (va + vb + vc) / 3.0
		var points: PackedVector3Array = PackedVector3Array()
		for v: Vector3 in [va, vb, vc]:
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
		built += 1
	holder.add_child(body)
	return built
