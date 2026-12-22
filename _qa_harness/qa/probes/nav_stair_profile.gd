extends SceneTree
## 定向诊断（非验收）：东南楼梯链 (66.5,~0.2,-103.8) -> (77.3,~2.05,-103.8)
## 从 artifact 的 walkable 量台阶剖面：沿链每 0.5m 采样，列出该处 walkable 平台高度。
## 输出 ASCII。

const ART := "res://maps/PixelDriftMetro/metro_artifact.tres"
const A := Vector2(66.5, -103.8)
const B := Vector2(77.3, -103.8)

func _initialize() -> void:
	var art: Resource = load(ART)
	var walk: PackedVector3Array = art.get("walkable")
	var key: String = str(art.call("baseline_key")) if art.has_method("baseline_key") else "n/a"
	print("[STAIR] key=%s bake=%s sig=%s walk_verts=%d tris=%d" % [
		key, str(art.get("bake_algo_version")), str(art.get("importer_signature")), walk.size(), int(walk.size() / 3)])
	for pair in [["A", A], ["B", B]]:
		var xz: Vector2 = pair[1]
		var hs: Array[float] = []
		for ti in int(walk.size() / 3):
			var r: Vector2 = _tri(art, ti, xz.x, xz.y)
			if r.x <= 0.60:
				hs.append(r.y)
		hs.sort()
		var txt: String = ""
		for h in hs:
			txt += "%.3f " % h
		print("[STAIR] near %s (%.2f,%.2f) planes(xz<=0.6)=[%s]" % [pair[0], xz.x, xz.y, txt])
	# 剖面：沿链 0.5m 步进，xz<=0.15m 内的 platform 高度（去重 0.02m 合并）
	var seg_len: float = (B - A).length()
	var n: int = int(floor(seg_len / 0.5)) + 1
	print("[STAIR] seg_len=%.2f samples=%d step=0.5 xz_tol=0.15" % [seg_len, n])
	for i in n:
		var t: float = minf(float(i) * 0.5, seg_len)
		var p: Vector2 = A + (B - A) * (t / seg_len)
		var hs2: Array[float] = []
		for ti in int(walk.size() / 3):
			var r2: Vector2 = _tri(art, ti, p.x, p.y)
			if r2.x <= 0.15:
				hs2.append(r2.y)
		hs2.sort()
		var out: Array[float] = []
		for h in hs2:
			if out.is_empty() or absf(h - out[out.size() - 1]) > 0.02:
				out.append(h)
		var txt: String = ""
		for h in out:
			txt += "%.3f " % h
		print("[STAIR] s=%5.2f xz=(%.2f,%.2f) planes=[%s]" % [t, p.x, p.y, txt])
	quit(0)

func _tri(art: Resource, ti: int, px: float, pz: float) -> Vector2:
	var walk: PackedVector3Array = art.get("walkable")
	var a: Vector3 = walk[ti * 3]
	var b: Vector3 = walk[ti * 3 + 1]
	var c: Vector3 = walk[ti * 3 + 2]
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
	for e in 3:
		var p0: Vector3 = a if e == 0 else (b if e == 1 else c)
		var p1: Vector3 = b if e == 0 else (c if e == 1 else a)
		var dx: float = p1.x - p0.x
		var dz: float = p1.z - p0.z
		var l2: float = dx * dx + dz * dz
		var t: float = 0.0
		if l2 > 1e-12:
			t = clampf(((px - p0.x) * dx + (pz - p0.z) * dz) / l2, 0.0, 1.0)
		var qx: float = p0.x + dx * t
		var qz: float = p0.z + dz * t
		var dd: float = sqrt((px - qx) * (px - qx) + (pz - qz) * (pz - qz))
		if dd < bd:
			bd = dd
			by = p0.y + (p1.y - p0.y) * t
	return Vector2(bd, by)
