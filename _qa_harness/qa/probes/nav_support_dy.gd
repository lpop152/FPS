extends SceneTree
## 临时诊断探针（归档 probes/，不进自动发现）：量 nav 顶点相对 walkable 三角面的高度差分布，
## 供 nav-layers 判据 1（支撑）定容差。只读产物，不改任何文件。

const ART: String = "res://maps/PixelDriftMetro/metro_artifact.tres"

func _initialize() -> void:
	var art: Resource = load(ART)
	var walk: PackedVector3Array = art.get("walkable")
	var nm: NavigationMesh = art.get("nav_mesh")
	var verts: PackedVector3Array = nm.get_vertices()
	var tri_n: int = int(walk.size() / 3)
	# grid index 4m
	var CELL: float = 4.0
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
	var bins: Dictionary = {}
	var no_cover: int = 0
	var samples: Array = []
	for vi in verts.size():
		var p: Vector3 = verts[vi]
		var k: String = "%d_%d" % [int(floorf(p.x / CELL)), int(floorf(p.z / CELL))]
		var best: float = 1e9
		var best_dy: float = 999.0
		if idx.has(k):
			for ti in idx[k]:
				var r: Dictionary = _closest_xz(p, walk[ti * 3], walk[ti * 3 + 1], walk[ti * 3 + 2])
				var d: float = float(r["d"])
				if d <= 0.10 and d < best:
					best = d
					best_dy = p.y - float(r["y"])
		if best > 1e8:
			no_cover += 1
			if samples.size() < 8:
				samples.append("v=(%.2f,%.2f,%.2f)" % [p.x, p.y, p.z])
		else:
			var bk: String = "%.2f" % (roundf(best_dy * 20.0) / 20.0)
			bins[bk] = int(bins.get(bk, 0)) + 1
	var keys: Array = bins.keys()
	keys.sort()
	print("[DY] nav_verts=%d no_cover_within_0.10=%d" % [verts.size(), no_cover])
	for k in keys:
		print("[DY] dy(nav.y - walkplane.y)~%s n=%d" % [str(k), int(bins[k])])
	for s in samples:
		print("[DY] nocover sample %s" % str(s))
	quit(0)

func _closest_xz(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Dictionary:
	# returns closest point in triangle (xz projection) -> {d, y}
	var px: float = p.x
	var pz: float = p.z
	var ax: float = a.x; var az: float = a.z
	var bx: float = b.x; var bz: float = b.z
	var cx: float = c.x; var cz: float = c.z
	var d1x: float = bx - ax; var d1z: float = bz - az
	var d2x: float = cx - ax; var d2z: float = cz - az
	var den: float = d1x * d2z - d2x * d1z
	if absf(den) < 1e-9:
		return {"d": 1e9, "y": 0.0}
	var vx: float = px - ax
	var vz: float = pz - az
	var u: float = (vx * d2z - d2x * vz) / den
	var v: float = (d1x * vz - vx * d1z) / den
	var w: float = 1.0 - u - v
	if u >= 0.0 and v >= 0.0 and w >= 0.0:
		return {"d": 0.0, "y": u * a.y + v * b.y + w * c.y}
	# closest on 3 edges
	var best_d: float = 1e9
	var best_y: float = 0.0
	for e in [[a.x, a.z, a.y, b.x, b.z, b.y], [b.x, b.z, b.y, c.x, c.z, c.y], [c.x, c.z, c.y, a.x, a.z, a.y]]:
		var ex0: float = e[0]; var ez0: float = e[1]; var ey0: float = e[2]
		var ex1: float = e[3]; var ez1: float = e[4]; var ey1: float = e[5]
		var dx: float = ex1 - ex0; var dz: float = ez1 - ez0
		var l2: float = dx * dx + dz * dz
		var t: float = 0.0
		if l2 > 1e-12:
			t = clampf(((px - ex0) * dx + (pz - ez0) * dz) / l2, 0.0, 1.0)
		var qx: float = ex0 + dx * t
		var qz: float = ez0 + dz * t
		var dd: float = sqrt((px - qx) * (px - qx) + (pz - qz) * (pz - qz))
		if dd < best_d:
			best_d = dd
			best_y = ey0 + (ey1 - ey0) * t
	return {"d": best_d, "y": best_y}
