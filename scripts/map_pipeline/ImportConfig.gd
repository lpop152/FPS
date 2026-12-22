class_name ImportConfig
extends Resource
## 把旧 MetroMap.gd 的散装魔数收敛为有名字、有默认值、可 per-map 覆盖的参数。
## 无地铁硬编码——换图只需提供本资源的覆盖实例（ADR-005）。

@export var floor_normal_min: float = 0.75       # 原 _build_visual_floor 的 0.75
@export var wall_normal_max: float = 0.45        # 原 abs(n.y) <= 0.45
@export var wall_min_height: float = 0.80        # 原 WALL_FACE_MIN_HEIGHT
@export var min_tri_area: float = 0.005          # 只滤退化面；旧代码用 length_squared<1e-4≈area<0.005，不可设更大否则砍掉合法小地板三角
@export var height_band: Vector2 = Vector2(-0.5, 2.7)  # 原 -0.5~2.7
@export var layer_snap_epsilon: float = 0.15     # 高度聚类阈值（替代硬编码 0.22/2.0）
@export var wall_foot_width: float = 1.8         # 墙脚投影带半宽（内建 R5 补丁）
@export var wall_foot_min_run: float = 0.5       # 墙段最短水平投影长度
@export var wall_thickness: float = 0.3          # 墙碰撞体厚度唯一真值（运行时/探针都读产物里的这个值）
@export var wall_min_body_height: float = 0.8    # 墙碰撞体最小高度：低于此值的段在烘焙期补齐到该高度（底/顶对称外扩）
@export var agent_radius: float = 0.4
@export var agent_height: float = 2.0
@export var agent_max_climb: float = 0.42        # 与 Player.gd step_height 对齐
@export var gameplay_layer: int = 2
@export var step_height: float = 0.42
@export var triangulate_epsilon: float = 0.02    # Geometry2D 合并容差
@export var nav_cell_size: float = 2.0           # 导航栅格边长（2.0m：兼顾 poly 规模与不贴墙；裁剪保精度）
@export var nav_wall_clearance: float = 0.5      # 烘焙期裁掉与墙段距离 < 该值的 cell（防贴墙/穿墙）
@export var nav_block_head_clearance: float = 0.0   # 墙底低于 nav_y+agent_height-该值 且 墙顶高于 nav_y+step 视为"挡人墙"（0：以 agent 头顶为界）
@export var algo_version: String = "1.2.0"       # 算法版本，参与 importer_signature（1.2.0=多层 nav 烘焙）
## 1.0.1: 加墙边裁剪；1.0.2: 挡人墙 + 矩形×墙段裁剪；1.1.0: 墙高下限下沉到烘焙（接口 A 批，纯重构）
## 1.1.1: 反向地板修补——绕序朝下但露空的地面/平台面翻正并入 walkable（P0 出生点掉图根因）
