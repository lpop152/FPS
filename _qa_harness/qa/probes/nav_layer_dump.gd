extends SceneTree
## 临时诊断探针（归档 probes/，不进自动发现）：打印 metro_artifact.tres 的几何/导航分布，
## 供 nav-layers 门禁定阈值与红基线取证。只读产物，不改任何文件。

const ART: String = "res://maps/PixelDriftMetro/metro_artifact.tres"

func _initialize() -> void:
	var art: Resource = load(ART)
	if art == null:
		print("[DUMP] artifact load FAILED")
		quit(1)
		return
	print("[DUMP] baseline_key=%s version=%s" % [str(art.call("baseline_key")), str(art.get("version"))])
	print("[DUMP] bake_algo_version=%s importer_signature=%s wall_thickness=%s" % [
		str(art.get("bake_algo_version")), str(art.get("importer_signature")), str(art.get("wall_thickness"))])
	var hl: Array = art.get("height_layers")
	print("[DUMP] height_layers(%d)=%s" % [hl.size(), str(hl)])
	var walk: PackedVector3Array = art.get("walkable")
	print("[DUMP] walkable_verts=%d tris=%d" % [walk.size(), int(walk.size() / 3)])
	var walls: Array = art.get("walls")
	print("[DUMP] walls=%d" % walls.size())
	var nm: NavigationMesh = art.get("nav_mesh") as NavigationMesh
	if nm != null:
		var verts: PackedVector3Array = nm.get_vertices()
		print("[DUMP] nav_mesh verts=%d polys=%d" % [verts.size(), nm.get_polygon_count()])
	else:
		print("[DUMP] nav_mesh=NULL")
	print("[DUMP] stats=%s" % str(art.get("stats")))
	# walkable 图层面积 / 高度层桶
	var hist_w: Dictionary = {}
	var area_w: Dictionary = {}
	for ti in int(walk.size() / 3):
		var a: Vector3 = walk[ti * 3]
		var b: Vector3 = walk[ti * 3 + 1]
		var c: Vector3 = walk[ti * 3 + 2]
		var my: float = (a.y + b.y + c.y) / 3.0
		var k: String = "%.2f" % (roundf(my * 4.0) / 4.0)
		hist_w[k] = int(hist_w.get(k, 0)) + 1
		var ar: float = absf((b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)) * 0.5
		area_w[k] = float(area_w.get(k, 0.0)) + ar
	var keys: Array = hist_w.keys()
	keys.sort()
	for k in keys:
		print("[DUMP] walkable_bucket y~%s tris=%d area=%.1f" % [str(k), int(hist_w[k]), float(area_w[k])])
	# nav 顶点 y 分布
	if nm != null:
		var verts2: PackedVector3Array = nm.get_vertices()
		var h: Dictionary = {}
		for v in verts2:
			var k2: String = "%.2f" % (roundf(v.y * 10.0) / 10.0)
			h[k2] = int(h.get(k2, 0)) + 1
		var ks: Array = h.keys()
		ks.sort()
		for k in ks:
			print("[DUMP] nav_vert_bucket y~%s n=%d" % [str(k), int(h[k])])
	quit(0)
