extends RefCounted
## 轻量断言库：累计 pass/fail，保留失败消息用于报告。
## 不使用 class_name —— 通过 preload 引用，规避 Godot 类缓存刷新坑。

var passed: int = 0
var failed: int = 0
var failures: Array[String] = []

func ok(cond: bool, msg: String) -> bool:
	if cond:
		passed += 1
	else:
		failed += 1
		failures.append(msg)
		push_error("[QA FAIL] " + msg)  # 进 stderr，被 PowerShell 门控扫描
	return cond

func eq(actual: Variant, expected: Variant, msg: String) -> bool:
	return ok(actual == expected, "%s | expected=%s actual=%s" % [msg, expected, actual])

func ne(actual: Variant, unexpected: Variant, msg: String) -> bool:
	return ok(actual != unexpected, "%s | unexpected=%s actual=%s" % [msg, unexpected, actual])

func in_range(v: float, lo: float, hi: float, msg: String) -> bool:
	return ok(v >= lo and v <= hi, "%s | v=%s range=[%s,%s]" % [msg, v, lo, hi])

func near(v: float, target: float, eps: float, msg: String) -> bool:
	return ok(absf(v - target) <= eps, "%s | v=%s target=%s eps=%s" % [msg, v, target, eps])

func not_null(v: Object, msg: String) -> bool:
	return ok(v != null, msg)

func is_true(v: bool, msg: String) -> bool:
	return ok(v, msg)
