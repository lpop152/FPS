extends SceneTree
## 归档探针（probes/ 下，不进自动发现）：验证 QABootstrap 存档守护的「FAIL 路径」与「正常回滚」。
## 只走内存/静态函数，不实例化 RaidLevel；结束时存档字节应与开始前完全一致（sha256 相等）。
##
## 重跑方式：
##   & sync_harness.ps1
##   godot --headless --path C:\Users\99523\Documents\FPS --script res://_qa_harness/qa/probes/save_guard_probe.gd
## 预期：3 个用例全 PASS，且最后一行 [QA-GUARD-PROBE] save_after sha == save_before sha。
##
## 注意：Case A/B 是故意把 guard 文件写坏/换 payload，验证 restore 报 FAIL 且**不写存档**；
## Case C 用原快照的合法 guard 走正常 restore，把存档写成原字节（= 一开始的快照）。

const QB = preload("res://_qa_harness/qa/QABootstrap.gd")
const SAVE: String = "user://meta_save.json"
const GUARD: String = "user://_qa_meta_guard.bin"

func _read(p: String) -> Dictionary:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return {"exists": false, "bytes": PackedByteArray()}
	var b: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	return {"exists": true, "bytes": b}

func _write(p: String, b: PackedByteArray) -> bool:
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(b)
	f.close()
	return true

func _initialize() -> void:
	var ok_n: int = 0
	var bad_n: int = 0
	var orig: Dictionary = _read(SAVE)
	if not bool(orig["exists"]):
		print("[QA-GUARD-PROBE] abort: no save at %s" % SAVE)
		quit(1)
		return
	var orig_bytes: PackedByteArray = orig["bytes"]
	var orig_sha: String = QB.sha256_hex(orig_bytes)
	print("[QA-GUARD-PROBE] start: save=%d bytes sha256=%s" % [orig_bytes.size(), orig_sha])

	var r: Dictionary = QB.arm_guard()
	print("[QA-GUARD-PROBE] arm: ok=%s bytes=%d" % [str(r.get("ok", false)), int(r.get("bytes", 0))])

	# ---- Case A: guard 被改坏（payload 第 1 字节翻转，尾部 digest 不再匹配）-> guard_corrupt，存档不动。
	var g: Dictionary = _read(GUARD)
	if not bool(g["exists"]):
		print("[QA-GUARD-PROBE] FAIL arm_case: guard file missing after arm")
		bad_n += 1
	else:
		var gb: PackedByteArray = g["bytes"].duplicate()
		gb[0] = gb[0] ^ 0x01
		_write(GUARD, gb)
		var ra: Dictionary = QB.restore_save()
		var a1: bool = (not bool(ra.get("ok", true))) and str(ra.get("reason", "")) == "guard_corrupt"
		ok_n += 1 if a1 else 0
		bad_n += 0 if a1 else 1
		print("[QA-GUARD-PROBE] %s caseA corrupt_guard: got ok=%s reason=%s (want ok=false reason=guard_corrupt)" % ["PASS" if a1 else "FAIL", str(ra.get("ok", "")), str(ra.get("reason", ""))])
		var sA: Dictionary = _read(SAVE)
		var a2: bool = QB.sha256_hex(sA["bytes"]) == orig_sha
		ok_n += 1 if a2 else 0
		bad_n += 0 if a2 else 1
		print("[QA-GUARD-PROBE] %s caseA save_untouched: save=%d bytes sha256=%s" % ["PASS" if a2 else "FAIL", sA["bytes"].size(), QB.sha256_hex(sA["bytes"])])

	# ---- Case B: guard 自身校验通过但 payload 不是 armed 快照 -> guard_tampered，存档不动。
	QB._guard_done = false
	var other: PackedByteArray = orig_bytes.duplicate()
	other.append(10)  # 多一个换行：仍是合法 JSON 空白，但字节不同
	_write(GUARD, QB._pack_guard(other))
	var rb: Dictionary = QB.restore_save()
	var b1: bool = (not bool(rb.get("ok", true))) and str(rb.get("reason", "")) == "guard_tampered"
	ok_n += 1 if b1 else 0
	bad_n += 0 if b1 else 1
	print("[QA-GUARD-PROBE] %s caseB tampered_payload: got ok=%s reason=%s (want ok=false reason=guard_tampered)" % ["PASS" if b1 else "FAIL", str(rb.get("ok", "")), str(rb.get("reason", ""))])
	var sB: Dictionary = _read(SAVE)
	var b2: bool = QB.sha256_hex(sB["bytes"]) == orig_sha
	ok_n += 1 if b2 else 0
	bad_n += 0 if b2 else 1
	print("[QA-GUARD-PROBE] %s caseB save_untouched: save=%d bytes sha256=%s" % ["PASS" if b2 else "FAIL", sB["bytes"].size(), QB.sha256_hex(sB["bytes"])])

	# ---- Case C: 合法 guard（原快照）-> 正常 restore，写回原字节并删 guard。
	QB._guard_done = false
	_write(GUARD, QB._pack_guard(orig_bytes))
	var rc: Dictionary = QB.restore_save()
	var c1: bool = bool(rc.get("ok", false)) and str(rc.get("reason", "")) == "" and QB.sha256_hex(_read(SAVE)["bytes"]) == orig_sha
	ok_n += 1 if c1 else 0
	bad_n += 0 if c1 else 1
	print("[QA-GUARD-PROBE] %s caseC good_guard_restore: got ok=%s reason=%s" % ["PASS" if c1 else "FAIL", str(rc.get("ok", "")), str(rc.get("reason", ""))])
	var c2: bool = not bool(_read(GUARD)["exists"])
	ok_n += 1 if c2 else 0
	bad_n += 0 if c2 else 1
	print("[QA-GUARD-PROBE] %s caseC guard_removed: guard_exists=%s" % ["PASS" if c2 else "FAIL", str(_read(GUARD)["exists"])])

	# ---- 终检：存档与开始前逐字节一致。
	var fin: Dictionary = _read(SAVE)
	var fin_sha: String = QB.sha256_hex(fin["bytes"])
	var f1: bool = fin_sha == orig_sha
	ok_n += 1 if f1 else 0
	bad_n += 0 if f1 else 1
	print("[QA-GUARD-PROBE] %s save_after: %d bytes sha256=%s | save_before sha256=%s | equal=%s" % ["PASS" if f1 else "FAIL", fin["bytes"].size(), fin_sha, orig_sha, str(f1)])
	print("[QA-GUARD-PROBE] TOTAL pass=%d fail=%d" % [ok_n, bad_n])
	quit(1 if bad_n > 0 else 0)
