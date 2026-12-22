extends SceneTree
## 离线 CLI：把指定地图场景烘焙成 MapArtifact (.tres)。Stage 1 影子阶段产物生成入口。
## 用法：
##   Godot --headless --path <proj> --script res://scripts/map_pipeline/bake_map_artifact.gd
## 脚本模式不初始化 autoload，全部显式 load()/call()。

const SCENE_PATH: String = "res://maps/PixelDriftMetro/Scenes/Demo.tscn"
const OUTPUT_PATH: String = "res://maps/PixelDriftMetro/metro_artifact.tres"
const CONFIG_PATH: String = "res://scripts/map_pipeline/default_import_config.tres"

func _initialize() -> void:
	await process_frame
	print("=== BAKE MAP ARTIFACT BEGIN ===")

	var cfg_script: Script = load("res://scripts/map_pipeline/ImportConfig.gd") as Script
	var importer_script: Script = load("res://scripts/map_pipeline/MapImporter.gd") as Script
	if cfg_script == null or importer_script == null:
		push_error("bake: cannot load pipeline scripts")
		quit(1)
		return

	# 优先用磁盘上的配置资源，否则用脚本默认实例
	var cfg: Resource = load(CONFIG_PATH) as Resource
	if cfg == null:
		cfg = cfg_script.new() as Resource
		print("bake: using in-code default config (no %s)" % CONFIG_PATH)
	else:
		print("bake: using config %s" % CONFIG_PATH)

	var importer: RefCounted = importer_script.new() as RefCounted
	var t0: int = Time.get_ticks_msec()
	var artifact: Resource = importer.call("import_scene", SCENE_PATH, cfg) as Resource
	var elapsed_ms: int = Time.get_ticks_msec() - t0
	if artifact == null:
		push_error("bake: import_scene returned null")
		quit(1)
		return

	var err: int = ResourceSaver.save(artifact, OUTPUT_PATH)
	var stats: Dictionary = artifact.get("stats")
	print("BAKE result: err=", err, " elapsed_ms=", elapsed_ms)
	print("BAKE stats=", stats)
	print("BAKE sha256=", artifact.get("source_sha256"))
	print("BAKE signature=", artifact.get("importer_signature"))
	print("BAKE nav_polygons=", (artifact.get("nav_mesh") as NavigationMesh).get_polygon_count()
		if artifact.get("nav_mesh") != null else 0)
	# L1 自检（契约 v2.1）：语义视图投影出来的几何必须与权威 spec 逐 index 相等。
	# 不等即我方 bug，产物不认（退出码 1），不让探针的门来兜。
	if not _assert_spec_matches_segments(artifact):
		push_error("BAKE L1 assertion failed: wall_segments() != wall_bodies_spec()")
		quit(1)
		return
	print("BAKE baseline_key=", artifact.call("baseline_key"))
	print("BAKE walls=", (artifact.get("walls") as Array).size(),
		" nav_verts=", (artifact.get("nav_mesh") as NavigationMesh).get_vertices().size())
	print("=== BAKE MAP ARTIFACT END ===")
	quit(err)


## L1 自检：用 wall_segments() 重新推导 pos/yaw/size，与 wall_bodies_spec() 逐项比。
func _assert_spec_matches_segments(artifact: Resource) -> bool:
	var segs: Array = artifact.call("wall_segments")
	var spec: Array = artifact.call("wall_bodies_spec")
	if segs.size() != spec.size():
		print("BAKE L1 size mismatch: ", segs.size(), " vs ", spec.size())
		return false
	for i in segs.size():
		var s: Dictionary = segs[i]
		var a: Vector3 = s["a"]
		var b: Vector3 = s["b"]
		var bottom: float = float(s["bottom"])
		var top: float = float(s["top"])
		var dx: float = b.x - a.x
		var dz: float = b.z - a.z
		var pos: Vector3 = Vector3((a.x + b.x) * 0.5, (bottom + top) * 0.5, (a.z + b.z) * 0.5)
		var yaw: float = atan2(-dz, dx)
		var size: Vector3 = Vector3(sqrt(dx * dx + dz * dz), top - bottom, float(s["thickness"]))
		var t: Dictionary = spec[i]
		if not pos.is_equal_approx(t["pos"]) or not size.is_equal_approx(t["size"]):
			print("BAKE L1 mismatch at ", i, ": ", pos, " ", size, " vs ", t["pos"], " ", t["size"])
			return false
		var d: float = fposmod(yaw - float(t["yaw"]) + PI, TAU) - PI
		if absf(d) > 1e-4:
			print("BAKE L1 yaw mismatch at ", i, ": ", yaw, " vs ", t["yaw"])
			return false
	return true
