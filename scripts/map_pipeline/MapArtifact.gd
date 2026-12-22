class_name MapArtifact
extends Resource
## 一份地图的完整、可复现的几何产物。Stage 1 影子导入阶段仅生成、不接线。
## 地板碰撞、墙碰撞、导航网格都从这份单一权威数据派生（ADR-001）。
## 纳入版本控制；玩家构建里不跑 importer。

@export var version: int = 1
@export var source_scene: String = ""          # res://maps/PixelDriftMetro/Scenes/Demo.tscn
@export var source_sha256: String = ""         # 缓存失效判定：源场景文件哈希
@export var importer_signature: String = ""    # hash(ImportConfig + 算法版本)
@export var height_layers: Array[float] = []   # 吸附后的可站立高度，如 [0.08, 2.02]
@export var walkable: PackedVector3Array = PackedVector3Array()  # 顶面向上的三角网，精确共享边
@export var walls: Array[Dictionary] = []      # [{"a","b","top","bottom"}] 墙段（bottom/top 为碰撞生效值）
@export var nav_mesh: NavigationMesh
@export var gameplay_layer: int = 2            # 玩法碰撞层（玩家/子弹/敌人统一 layer 2）
@export var stats: Dictionary = {}             # 供不变量探针读取的统计
## 接口 A 批（契约 v2.1）：墙碰撞体厚度的唯一真值 + 烘焙算法版本。
@export var wall_thickness: float = 0.3
@export var bake_algo_version: String = ""


## 语义视图：墙段 + 厚度（5 字段，世界坐标，bottom/top 为生效值）。
## 深拷贝：调用方随便改，不影响本资源。
func wall_segments() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w in walls:
		out.append({
			"a": w["a"],
			"b": w["b"],
			"bottom": float(w["bottom"]),
			"top": float(w["top"]),
			"thickness": wall_thickness,
		})
	return out


## 权威几何：运行时建 StaticBody 的唯一依据（pos/yaw/size），顺序即建 body 顺序。
## 探针用它与真实 body 按 index 对拍；不要让运行时另算一套。
func wall_bodies_spec() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w in walls:
		var a: Vector3 = w["a"]
		var b: Vector3 = w["b"]
		var dx: float = b.x - a.x
		var dz: float = b.z - a.z
		var bottom: float = float(w["bottom"])
		var top: float = float(w["top"])
		out.append({
			"pos": Vector3((a.x + b.x) * 0.5, (bottom + top) * 0.5, (a.z + b.z) * 0.5),
			"yaw": atan2(-dz, dx),
			"size": Vector3(sqrt(dx * dx + dz * dz), top - bottom, wall_thickness),
		})
	return out


## 基线标识：重烘/改算法即变。探针据此钉住基线，防"数字在变、门在绿"。
func baseline_key() -> String:
	return "%s@%s" % [bake_algo_version, importer_signature]


func get_bake_algo_version() -> String:
	return bake_algo_version
