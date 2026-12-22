extends Node
## 所有测试套件的基类。套件通过 preload 路径继承，无需 class_name。
## 用法：extends "res://_qa_harness/qa/QATestCase.gd"

const QAAssert = preload("res://_qa_harness/qa/QAAssert.gd")

var a = QAAssert.new()
var suite_name: String = "unnamed"

func setup() -> void:
	pass

func run() -> void:
	pass

func teardown() -> void:
	pass

## 把被测节点挂到测试节点树下，随套件一起释放。
func attach(node: Node) -> Node:
	add_child(node)
	return node
