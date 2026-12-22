## A searchable container. StaticBody3D on layer 2 so bullets impact it, but
## the actual search is driven by RaidLevel's proximity check + F key. Holds a
## real grid inventory: opening it in the backpack UI shows the same slot/rotate
## puzzle the player uses on their own bag, and items are moved by drag & drop.
##
## Kind drives three things at once — silhouette, prompt and loot table — so a
## room reads as "office" or "plant" from the objects in it, not just from the
## paint. The beacon colour still comes from the best item inside.
class_name Lootable
extends StaticBody3D

## Carries the container's grid so RaidLevel can open it in the backpack UI.
signal collected(container: InventoryComponent)

## Container silhouettes. Order is stable — the generator writes these ints.
enum Kind { CRATE, AMMO_BOX, MED_CASE, TOOLBOX, WEAPON_CASE, SAFE, DUFFEL }

const PROMPTS: Array[String] = [
	"[F] 搜刮 补给箱",
	"[F] 搜刮 弹药箱",
	"[F] 搜刮 医疗箱",
	"[F] 搜刮 工具箱",
	"[F] 检查 武器箱",
	"[F] 撬开 保险柜",
	"[F] 翻找 弃置行囊",
]
## Rough item count per kind before the depth bonus.
const BASE_ITEMS: Array[int] = [3, 2, 2, 2, 2, 4, 3]
## Interaction reach per kind: a long weapon case is easier to reach than a
## low ammo can you have to squat over.
const REACH: Array[float] = [2.4, 2.2, 2.2, 2.2, 2.5, 2.4, 2.3]
## Gear odds per kind: [ammo, med, attachment, weapon]. Salvage is always
## rolled on top; this table is what makes a med case worth opening.
const GEAR_ODDS: Array = [
	[0.34, 0.26, 0.14, 0.03],   # CRATE
	[0.95, 0.05, 0.06, 0.00],   # AMMO_BOX
	[0.05, 0.92, 0.02, 0.00],   # MED_CASE
	[0.15, 0.08, 0.58, 0.02],   # TOOLBOX
	[0.20, 0.05, 0.52, 0.14],   # WEAPON_CASE
	[0.25, 0.20, 0.24, 0.12],   # SAFE
	[0.26, 0.30, 0.14, 0.04],   # DUFFEL
]

@export var item_id: StringName = &"loot_cache"
## 0 means "use REACH[kind]".
@export var interact_radius: float = 0.0
## 0 means "use BASE_ITEMS[kind]".
@export var item_count: int = 0
@export var tier: int = 0
@export var kind: int = Kind.CRATE

var prompt: String = "[F] 搜刮 补给箱"
var _opened: bool = false
var _lid: Node3D
var _lid_x: float = deg_to_rad(-55.0)
var _lid_y: float = 0.0
var _glow: OmniLight3D
var container: InventoryComponent


func _ready() -> void:
	kind = clampi(kind, 0, Kind.size() - 1)
	collision_layer = 2
	collision_mask = 0
	prompt = PROMPTS[kind]
	if interact_radius <= 0.0:
		interact_radius = REACH[kind]
	if item_count <= 0:
		item_count = BASE_ITEMS[kind]
	_roll_contents()
	_build_visuals()


func _roll_contents() -> void:
	container = InventoryComponent.new()
	container.set_size(4, 4)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	# The raid seed joins the container's own identity so the metro's fixed slot
	# table no longer yields the exact same contents every deployment (T5).
	# Ordering: RunState.begin_raid() writes raid_seed before RaidLevel._place_content()
	# adds the cache, and add_child() runs _ready() -> _roll_contents() synchronously.
	rng.seed = hash("%d_%d_%d_%d_%d" % [kind, tier, int(global_position.x * 10),
			int(global_position.z * 10), RunState.raid_seed])
	# Depth adds one extra roll: a tier-3 safe is a genuine detour.
	var count: int = maxi(1, item_count) + (1 if tier >= 2 else 0)
	for i: int in count:
		container.add(LootItem.roll(rng, tier))
	# Beyond salvage, a container can hold things the STASH cares about: rounds,
	# meds, gunsmith parts and (rarely) a whole gun. These survive the raid and
	# are the reason to keep searching rooms instead of grabbing the first crate.
	for extra: LootItem in _roll_gear(rng):
		container.add(extra)


## Bonus gear, weighted by kind and nudged by tier. Each entry is a real
## catalog item, so a looted sight sells for the same 55% a bought one does.
func _roll_gear(rng: RandomNumberGenerator) -> Array[LootItem]:
	var out: Array[LootItem] = []
	var t: float = float(clampi(tier, 0, 3))
	var odds: Array = GEAR_ODDS[clampi(kind, 0, GEAR_ODDS.size() - 1)]
	if rng.randf() < float(odds[0]) + 0.05 * t:
		# A found box is always factory-sealed: the rifle box is a full 60 rounds
		# (pistol 40 / shells 12). Partial boxes only exist after the player has
		# loaded some of their rounds into a weapon reserve.
		out.append(ItemCatalog.ammo_item(rng.randi_range(0, 2)))
	if rng.randf() < float(odds[1]) + 0.05 * t:
		var key: String = "bandage"
		var roll: float = rng.randf()
		if roll > 0.86:
			key = "surgery"
		elif roll > 0.55:
			key = "medkit"
		out.append(ItemCatalog.med_item(key))
	if rng.randf() < float(odds[2]) + 0.05 * t:
		var at_slot: int = rng.randi_range(0, 3)
		var options: int = 2 if at_slot == 0 or at_slot == 3 else 3
		out.append(ItemCatalog.attachment_item(at_slot, rng.randi_range(1, options)))
	if rng.randf() < float(odds[3]) + 0.035 * t:
		out.append(ItemCatalog.weapon_item(rng.randi_range(0, 5)))
	return out


func get_items() -> Array:
	return container.items() if container != null else []


func is_opened() -> bool:
	return _opened


## A cache can be re-opened any time it still holds items. Closing the backpack
## mid-loot must not strand the remaining items behind a permanently-locked lid.
func can_search() -> bool:
	return container != null and not container.is_empty()


func total_value() -> int:
	return container.total_value() if container != null else 0


func collect() -> void:
	if not can_search():
		return
	_opened = true
	# Only the first opening flips the lid and dims the beacon. Re-opens just
	# surface the (partly emptied) grid again.
	if _lid != null:
		_lid.rotation.x = _lid_x
		_lid.rotation.y = _lid_y
	if _glow != null:
		_glow.light_color = Color(0.3, 0.35, 0.3)
		_glow.light_energy = 0.4
	if container.is_empty():
		prompt = "[已搜刮]"
	collected.emit(container)


# --- Visuals --------------------------------------------------------------- #
func _build_visuals() -> void:
	var best_rar: int = 0
	for item: LootItem in get_items():
		best_rar = maxi(best_rar, item.rarity)
	var accent: Color = LootItem.RARITY_COLORS[best_rar]
	var accent_mat: StandardMaterial3D = _mat(accent, 0.0, 0.4)
	accent_mat.emission_enabled = true
	accent_mat.emission = accent
	accent_mat.emission_energy_multiplier = 1.1

	match kind:
		Kind.AMMO_BOX:
			_build_ammo_box(accent_mat)
		Kind.MED_CASE:
			_build_med_case(accent_mat)
		Kind.TOOLBOX:
			_build_toolbox(accent_mat)
		Kind.WEAPON_CASE:
			_build_weapon_case(accent_mat)
		Kind.SAFE:
			_build_safe(accent_mat)
		Kind.DUFFEL:
			_build_duffel(accent_mat)
		_:
			_build_crate(accent_mat)

	var light: OmniLight3D = OmniLight3D.new()
	light.position = Vector3(0, 0.9, 0)
	light.light_color = accent
	light.light_energy = 1.1 + float(best_rar) * 0.5
	light.omni_range = 3.0
	light.shadow_enabled = false
	add_child(light)
	_glow = light


func _build_crate(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.34, 0.38, 0.28), 0.25, 0.62)
	var trim: StandardMaterial3D = _mat(Color(0.16, 0.18, 0.15), 0.65, 0.45)
	_box("Body", Vector3(1.1, 0.62, 0.72), Vector3(0, 0.31, 0), body)
	var pivot: Node3D = _pivot(Vector3(0, 0.67, -0.34))
	_lid = pivot
	_lid_x = deg_to_rad(-55.0)
	_box_on(pivot, "Lid", Vector3(1.16, 0.1, 0.78), Vector3.ZERO, trim)
	for sx: float in [-1.0, 1.0]:
		_box("Band", Vector3(0.07, 0.66, 0.78), Vector3(sx * 0.42, 0.35, 0), trim)
	_box("Seal", Vector3(0.34, 0.05, 0.03), Vector3(0, 0.44, 0.38), accent)


func _build_ammo_box(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.30, 0.34, 0.22), 0.4, 0.55)
	var trim: StandardMaterial3D = _mat(Color(0.18, 0.19, 0.16), 0.6, 0.5)
	_box("Body", Vector3(0.74, 0.4, 0.46), Vector3(0, 0.2, 0), body)
	_box("Lip", Vector3(0.78, 0.06, 0.5), Vector3(0, 0.42, 0), trim)
	var pivot: Node3D = _pivot(Vector3(0, 0.45, -0.24))
	_lid = pivot
	_lid_x = deg_to_rad(-62.0)
	_box_on(pivot, "Lid", Vector3(0.78, 0.06, 0.5), Vector3.ZERO, trim)
	_box("Handle", Vector3(0.34, 0.05, 0.05), Vector3(0, 0.47, 0.06), _mat(Color(0.20, 0.21, 0.20), 0.65, 0.4))
	_box("Stencil", Vector3(0.3, 0.12, 0.02), Vector3(0, 0.22, 0.235), accent)


func _build_med_case(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.72, 0.74, 0.70), 0.05, 0.55)
	var trim: StandardMaterial3D = _mat(Color(0.30, 0.31, 0.30), 0.5, 0.5)
	var cross: StandardMaterial3D = _mat(Color(0.78, 0.16, 0.14), 0.0, 0.45)
	_box("Body", Vector3(0.86, 0.44, 0.54), Vector3(0, 0.22, 0), body)
	var pivot: Node3D = _pivot(Vector3(0, 0.48, -0.27))
	_lid = pivot
	_lid_x = deg_to_rad(-72.0)
	_box_on(pivot, "Lid", Vector3(0.9, 0.08, 0.58), Vector3.ZERO, body)
	_box("CrossH", Vector3(0.34, 0.03, 0.1), Vector3(0, 0.525, 0), cross)
	_box("CrossV", Vector3(0.1, 0.03, 0.34), Vector3(0, 0.528, 0), cross)
	_box("Latch", Vector3(0.18, 0.06, 0.04), Vector3(0, 0.34, 0.28), trim)
	_box("Tag", Vector3(0.16, 0.08, 0.02), Vector3(0, 0.2, 0.28), accent)


func _build_toolbox(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.48, 0.23, 0.18), 0.4, 0.55)
	var trim: StandardMaterial3D = _mat(Color(0.22, 0.23, 0.23), 0.65, 0.45)
	_box("Body", Vector3(0.7, 0.32, 0.44), Vector3(0, 0.16, 0), body)
	var pivot: Node3D = _pivot(Vector3(0, 0.36, -0.22))
	_lid = pivot
	_lid_x = deg_to_rad(-70.0)
	_box_on(pivot, "Lid", Vector3(0.74, 0.07, 0.48), Vector3.ZERO, trim)
	_box("HandleBar", Vector3(0.4, 0.05, 0.06), Vector3(0, 0.45, 0), trim)
	for sx: float in [-0.16, 0.16]:
		_box("HandleLeg", Vector3(0.04, 0.1, 0.05), Vector3(sx, 0.39, 0), trim)
	_box("Stripe", Vector3(0.66, 0.05, 0.02), Vector3(0, 0.24, 0.225), accent)


func _build_weapon_case(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.29, 0.32, 0.25), 0.35, 0.6)
	var trim: StandardMaterial3D = _mat(Color(0.17, 0.18, 0.16), 0.65, 0.4)
	_box("Body", Vector3(1.46, 0.28, 0.44), Vector3(0, 0.14, 0), body)
	for sx: float in [-0.55, 0.55]:
		_box("Rib", Vector3(0.08, 0.3, 0.48), Vector3(sx, 0.15, 0), trim)
	var pivot: Node3D = _pivot(Vector3(0, 0.3, -0.22))
	_lid = pivot
	_lid_x = deg_to_rad(-78.0)
	_box_on(pivot, "Lid", Vector3(1.5, 0.07, 0.48), Vector3.ZERO, body)
	for sx: float in [-0.4, 0.4]:
		_box("Latch", Vector3(0.1, 0.07, 0.03), Vector3(sx, 0.24, 0.225), trim)
	_box("Label", Vector3(0.5, 0.1, 0.02), Vector3(0, 0.15, 0.225), accent)


func _build_safe(accent: StandardMaterial3D) -> void:
	var body: StandardMaterial3D = _mat(Color(0.28, 0.31, 0.32), 0.65, 0.45)
	var trim: StandardMaterial3D = _mat(Color(0.15, 0.16, 0.16), 0.75, 0.35)
	_box("Body", Vector3(0.86, 1.24, 0.72), Vector3(0, 0.62, 0), body)
	_box("Foot", Vector3(0.9, 0.08, 0.76), Vector3(0, 0.04, 0), trim)
	# The door swings on a vertical hinge instead of lifting like a lid.
	var pivot: Node3D = _pivot(Vector3(-0.40, 0.66, 0.37))
	_lid = pivot
	_lid_x = 0.0
	_lid_y = deg_to_rad(-82.0)
	_box_on(pivot, "Door", Vector3(0.78, 1.06, 0.08), Vector3(0.39, 0, 0), trim)
	_box_on(pivot, "DoorSeam", Vector3(0.68, 0.03, 0.03), Vector3(0.39, 0.44, 0.05), accent)
	var dial: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.11
	cyl.bottom_radius = 0.11
	cyl.height = 0.06
	dial.mesh = cyl
	dial.material_override = _mat(Color(0.55, 0.56, 0.54), 0.85, 0.3)
	dial.position = Vector3(0.16, 0.02, 0.06)
	dial.rotation.x = PI * 0.5
	pivot.add_child(dial)
	_box_on(pivot, "Bar", Vector3(0.3, 0.05, 0.05), Vector3(-0.16, -0.1, 0.07), trim)


func _build_duffel(accent: StandardMaterial3D) -> void:
	var canvas: StandardMaterial3D = _mat(Color(0.34, 0.36, 0.26), 0.0, 0.9)
	var strap: StandardMaterial3D = _mat(Color(0.16, 0.17, 0.14), 0.1, 0.8)
	_box("Body", Vector3(1.0, 0.42, 0.5), Vector3(0, 0.21, 0), canvas)
	_box("Roll", Vector3(0.9, 0.12, 0.44), Vector3(0, 0.45, 0), canvas)
	for sx: float in [-0.28, 0.28]:
		_box("Strap", Vector3(0.08, 0.46, 0.54), Vector3(sx, 0.22, 0), strap)
	_box("Tag", Vector3(0.14, 0.07, 0.02), Vector3(0.32, 0.3, 0.255), accent)


# --- Helpers --------------------------------------------------------------- #
func _mat(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m


func _box(name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	return _box_on(self, name, size, pos, mat)


## Adds a box under [param parent] (a pivot for anything that opens).
func _box_on(parent: Node3D, name: String, size: Vector3, pos: Vector3,
		mat: Material) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.position = pos
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	parent.add_child(mesh)
	return mesh


## Empty node placed at the hinge line so a lid/door rotates around it.
func _pivot(pos: Vector3) -> Node3D:
	var pivot: Node3D = Node3D.new()
	pivot.position = pos
	add_child(pivot)
	return pivot
