extends RefCounted
## 启动引导：autoload 幂等补挂 + 玩家存档守护（备份/恢复 + sha256 校验）。
## 通过 preload 引用，无 class_name。所有公开方法静态，供 TestRunner 直接调用。
##
## 存档守护（2026-12-16 结构性防线，起因：直跑 TestRunner.tscn 绕过 run_all.ps1 后
## 测试里的 _finish(false) 走 MetaSave.resolve_raid(false, ...) 落到真存档，抹了
## loadout.gear / weapons / bag / secure 并抬了 raids_lost / total_kills，9413 -> 8631 字节）。
## 现在的口径：
##   1) 备份/恢复在 TestRunner 自己里（走不走 run_all.ps1 都生效）；备份文件独立路径
##      user://_qa_meta_guard.bin，不与旧 _qa_meta_backup.bin 互踩。
##   2) guard 文件格式 = payload 原始存档字节 + 尾部 32 字节 sha256(payload)「自带校验」。
##      arm 时另记 payload 的 length + sha256；restore 时先拆包校验 guard 自身，再比对
##      armed 的 length/sha256，全部一致才写回，写回后回读再校验一次；任何一步不过就打印
##      [QA] SAVE GUARD FAIL 并返回 ok=false（TestRunner 把它计成 1 条 FAIL -> exit 1），
##      且**此时不写存档**（宁可不动也不写坏）。
##   3) restore 幂等（_guard_done 标记），TestRunner 正常收尾调用一次，异常退出时
##      _exit_tree() / NOTIFICATION_PREDELETE 兜底再调一次，不会重复写。
##   4) 上一次运行被 kill 留下的 stale guard：本次 arm 前先校验再回灌到存档（校验不过就
##      忽略+清除、不动存档），然后按回灌后的存档重新 arm。
##   5) arm 时不存在存档 -> restore 时把测试新造的存档删掉（恢复"本来没有存档"的状态）。
## 全程只动 user://meta_save.json 与 user://_qa_meta_guard.bin；不碰产品代码/其它存档字段。

const SAVE_PATH: String = "user://meta_save.json"
const GUARD_PATH: String = "user://_qa_meta_guard.bin"
## 旧路径：只读兼容（老版本写的裸备份；arm 时按 stale 处理并清掉）。
const LEGACY_BACKUP_PATH: String = "user://_qa_meta_backup.bin"
const DIGEST_LEN: int = 32

static var _armed: bool = false
static var _guard_done: bool = false
static var _armed_existed: bool = false
static var _armed_len: int = 0
static var _armed_sha: String = ""

## 历史坑：--script 模式跑 SceneTree 时不初始化 autoload，被测脚本引用
## EventBus 会失败。本框架用「场景方式」启动（run_all.ps1 指定 TestRunner.tscn），
## Godot 会按 project.godot 正常挂好三个单例。本函数作为兜底：幂等补挂缺失的单例，
## 且必须在 load 任何被测脚本之前调用（TestRunner._ready 首行）。
static func ensure_autoloads(host: Node) -> void:
	var root := host.get_tree().root
	var defs: Array = [
		["EventBus", "res://scripts/EventBus.gd"],
		["RunState", "res://scripts/RunState.gd"],
		["MetaSave", "res://scripts/MetaSave.gd"],
	]
	for pair in defs:
		var nm: String = pair[0]
		if root.get_node_or_null(NodePath(nm)) == null:
			var inst: Node = load(pair[1]).new()
			inst.name = nm
			root.add_child(inst)

static func _digest_raw(bytes: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish()

static func sha256_hex(bytes: PackedByteArray) -> String:
	return _digest_raw(bytes).hex_encode()

static func _pack_guard(payload: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.append_array(payload)
	out.append_array(_digest_raw(payload))
	return out

static func _unpack_guard(raw: PackedByteArray) -> Dictionary:
	if raw.size() <= DIGEST_LEN:
		return {"ok": false, "reason": "too_short", "payload": PackedByteArray()}
	var plen: int = raw.size() - DIGEST_LEN
	var payload: PackedByteArray = raw.slice(0, plen)
	var dig: PackedByteArray = raw.slice(plen, raw.size())
	if _digest_raw(payload) != dig:
		return {"ok": false, "reason": "checksum_mismatch", "payload": PackedByteArray()}
	return {"ok": true, "reason": "", "payload": payload}

static func _read_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"exists": false, "bytes": PackedByteArray()}
	var b: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	return {"exists": true, "bytes": b}

static func _write_file(path: String, bytes: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.close()
	return true

static func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

static func guard_armed() -> bool:
	return _armed

static func guard_done() -> bool:
	return _guard_done

## 兼容旧名字 backup_save()（TestRunner / 其它脚本按老名调用仍可用）。
static func backup_save() -> void:
	arm_guard()

## 备份存档并进入守护态。幂等：重复调用打印一行 skip。
## 返回 {ok: bool, existed: bool, bytes: int, sha256: String}
static func arm_guard() -> Dictionary:
	if _armed:
		print("[QA] save guard already armed; skip re-arm")
		return {"ok": true, "skipped": true}
	# (a) 上一次被 kill 留下的 stale guard / 老版本裸备份：校验后回灌，再清掉。
	for stale_path in [GUARD_PATH, LEGACY_BACKUP_PATH]:
		var stale: Dictionary = _read_file(stale_path)
		if not bool(stale["exists"]):
			continue
		var sb: PackedByteArray = stale["bytes"]
		if stale_path == GUARD_PATH:
			var u: Dictionary = _unpack_guard(sb)
			if bool(u["ok"]):
				var sp: PackedByteArray = u["payload"]
				var wok: bool = _write_file(SAVE_PATH, sp)
				print("[QA] stale save guard found (%s, payload=%d bytes sha256=%s) -> restored to save (write_ok=%s) from previous interrupted run" % [stale_path, sp.size(), sha256_hex(sp), str(wok)])
			else:
				print("[QA] stale save guard INVALID (%s, %d bytes, reason=%s) -> ignored and removed; save untouched" % [stale_path, sb.size(), str(u.get("reason", "unknown"))])
		else:
			var wok2: bool = _write_file(SAVE_PATH, sb)
			print("[QA] stale LEGACY raw backup found (%s, %d bytes sha256=%s) -> restored to save (write_ok=%s)" % [stale_path, sb.size(), sha256_hex(sb), str(wok2)])
		_remove_file(stale_path)
	# (b) 读取当前存档 -> guard（自带校验）。
	var cur: Dictionary = _read_file(SAVE_PATH)
	_armed = true
	_guard_done = false
	if bool(cur["exists"]):
		var cb: PackedByteArray = cur["bytes"]
		_armed_existed = true
		_armed_len = cb.size()
		_armed_sha = sha256_hex(cb)
		var guarded: PackedByteArray = _pack_guard(cb)
		var okb: bool = _write_file(GUARD_PATH, guarded)
		print("[QA] save guard armed: backup=%d bytes sha256=%s -> %s (guard_file=%d bytes, write_ok=%s)" % [_armed_len, _armed_sha, GUARD_PATH, guarded.size(), str(okb)])
		return {"ok": okb, "existed": true, "bytes": _armed_len, "sha256": _armed_sha}
	_armed_existed = false
	_armed_len = 0
	_armed_sha = ""
	_remove_file(GUARD_PATH)
	print("[QA] save guard armed: no existing save at %s (restore will remove any save created by tests)" % SAVE_PATH)
	return {"ok": true, "existed": false, "bytes": 0, "sha256": ""}

## 恢复存档并做 sha256 校验。返回 {ok: bool, reason: String, bytes: int, sha256: String, drift: bool}。
## 幂等：第二次调用直接 skipped（ok=true）。校验不过时**不写存档**，只报 FAIL。
static func restore_save() -> Dictionary:
	if not _armed:
		print("[QA] save guard NOT armed; restore skipped (save untouched)")
		return {"ok": true, "skipped": true, "reason": "not_armed"}
	if _guard_done:
		print("[QA] save guard already restored; skip")
		return {"ok": true, "skipped": true, "reason": "already_done"}
	_guard_done = true
	# 情况 1：运行前本来没有存档 -> 把测试新造的存档删掉。
	if not _armed_existed:
		var cur0: Dictionary = _read_file(SAVE_PATH)
		_remove_file(GUARD_PATH)
		if bool(cur0["exists"]):
			var c0b: PackedByteArray = cur0["bytes"]
			print("[QA] save guard restored: no save existed before run -> removed %d bytes written by tests" % c0b.size())
		else:
			print("[QA] save guard restored: no save existed before run and none was created")
		return {"ok": true, "absent": true, "drift": false, "bytes": 0, "sha256": ""}
	# 情况 2：有备份 -> ① guard 自身校验 ② 与 armed 身份比对 ③ 写回 ④ 回读校验。
	var g: Dictionary = _read_file(GUARD_PATH)
	if not bool(g["exists"]):
		print("[QA] SAVE GUARD FAIL: guard file missing (%s); save untouched" % GUARD_PATH)
		return {"ok": false, "reason": "guard_missing", "bytes": _armed_len, "sha256": _armed_sha}
	var gb: PackedByteArray = g["bytes"]
	var u: Dictionary = _unpack_guard(gb)
	if not bool(u["ok"]):
		print("[QA] SAVE GUARD FAIL: guard file corrupt (%s, %d bytes, reason=%s); save untouched" % [GUARD_PATH, gb.size(), str(u.get("reason", "unknown"))])
		return {"ok": false, "reason": "guard_corrupt", "bytes": _armed_len, "sha256": _armed_sha}
	var payload: PackedByteArray = u["payload"]
	var psha: String = sha256_hex(payload)
	if payload.size() != _armed_len or psha != _armed_sha:
		print("[QA] SAVE GUARD FAIL: guard payload differs from armed snapshot (expected %d bytes sha256=%s, got %d bytes sha256=%s); save untouched" % [_armed_len, _armed_sha, payload.size(), psha])
		return {"ok": false, "reason": "guard_tampered", "bytes": _armed_len, "sha256": _armed_sha}
	# 可观测性：先读「回滚前的存档」再写回。drift=true 说明本轮测试真的写过存档，
	# 这条日志就是守护在干活的证据；drift=false 表示这轮没被测写到 / 写回同样字节。
	var pre: Dictionary = _read_file(SAVE_PATH)
	var pre_len: int = 0
	var pre_sha: String = ""
	if bool(pre["exists"]):
		var pb: PackedByteArray = pre["bytes"]
		pre_len = pb.size()
		pre_sha = sha256_hex(pb)
	var drifted: bool = pre_len != _armed_len or pre_sha != _armed_sha
	if not _write_file(SAVE_PATH, payload):
		print("[QA] SAVE GUARD FAIL: cannot write back %s" % SAVE_PATH)
		return {"ok": false, "reason": "write_failed", "bytes": _armed_len, "sha256": _armed_sha}
	print("[QA] save guard rollback: post-run=%d bytes sha256=%s | armed=%d bytes sha256=%s | drift=%s -> written back from guard" % [pre_len, pre_sha, _armed_len, _armed_sha, str(drifted)])
	_remove_file(GUARD_PATH)
	var rb: Dictionary = _read_file(SAVE_PATH)
	var rbytes: PackedByteArray = rb["bytes"]
	var rlen: int = rbytes.size()
	var rsha: String = sha256_hex(rbytes) if bool(rb["exists"]) else ""
	var okv: bool = bool(rb["exists"]) and rlen == _armed_len and rsha == _armed_sha
	if okv:
		print("[QA] save guard restored: backup=%d bytes sha256=%s pre==post OK (guard file removed)" % [_armed_len, _armed_sha])
	else:
		print("[QA] SAVE GUARD FAIL: read-back mismatch after restore (expected %d bytes sha256=%s, got %d bytes sha256=%s)" % [_armed_len, _armed_sha, rlen, rsha])
	return {"ok": okv, "reason": "" if okv else "verify_failed", "drift": drifted, "bytes": _armed_len, "sha256": _armed_sha}
