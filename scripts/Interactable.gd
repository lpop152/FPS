## A world interaction point (ammo box / gun workbench). Pure data + visuals:
## Main does the proximity test and decides what F does. Decorative geometry is
## built here so each station is self-contained.
class_name Interactable
extends Node3D

enum Kind { AMMO_BOX, WORKBENCH, TERMINAL, DEPLOY, UPGRADE, STASH, SHOP, LOADOUT }

@export var kind: Kind = Kind.AMMO_BOX
## How close the player must be (horizontal distance) to interact.
@export var interact_radius: float = 2.6

## Human-readable prompt, e.g. "[F] 补充步枪弹". Main may update the ammo part.
var prompt: String = "[F] 交互"

var _glow: OmniLight3D


func _ready() -> void:
	_build_visuals()


## Ambient highlight pulse so the station reads as interactive.
func _process(_delta: float) -> void:
	if _glow != null:
		_glow.light_energy = 1.2 + sin(Time.get_ticks_msec() * 0.002) * 0.35


func _build_visuals() -> void:
	match kind:
		Kind.AMMO_BOX:
			_build_ammo_box()
		Kind.WORKBENCH:
			_build_workbench()
		Kind.TERMINAL:
			_build_terminal()
		Kind.DEPLOY:
			_build_deploy_gate()
		Kind.UPGRADE:
			_build_terminal()
			prompt = "[F] 打开成长终端"
		Kind.STASH:
			_build_stash()
		Kind.SHOP:
			_build_shop()
		Kind.LOADOUT:
			_build_loadout_rack()

	var light: OmniLight3D = OmniLight3D.new()
	light.name = "StationGlow"
	light.position = Vector3(0, 1.1, 0)
	light.light_color = Color(0.40, 1.0, 0.75) if kind == Kind.TERMINAL \
			else (Color(0.65, 1.0, 0.18) if kind == Kind.DEPLOY \
			else (Color(0.35, 0.85, 1.0) if kind == Kind.WORKBENCH \
			else (Color(1.0, 0.62, 0.20) if kind == Kind.STASH \
			else (Color(0.85, 0.55, 1.0) if kind == Kind.SHOP \
			else (Color(0.45, 1.0, 0.55) if kind == Kind.LOADOUT \
			else Color(1.0, 0.72, 0.2))))))
	light.light_energy = 1.2
	light.omni_range = 3.0
	light.shadow_enabled = false
	add_child(light)
	_glow = light


func _mat(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m


func _box(name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.position = pos
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	add_child(mesh)
	return mesh


func _build_ammo_box() -> void:
	prompt = "[F] 补充弹药"
	var body: StandardMaterial3D = _mat(Color(0.32, 0.36, 0.24), 0.35, 0.6)  # olive drab
	var trim: StandardMaterial3D = _mat(Color(0.12, 0.13, 0.11), 0.6, 0.45)
	var brass: StandardMaterial3D = _mat(Color(0.85, 0.65, 0.2), 0.9, 0.28)
	# Crate body + lid + corner bands.
	_box("AmmoBody", Vector3(1.2, 0.7, 0.8), Vector3(0, 0.35, 0), body)
	_box("AmmoLid", Vector3(1.26, 0.1, 0.86), Vector3(0, 0.74, 0), trim)
	_box("BandL", Vector3(0.08, 0.74, 0.86), Vector3(-0.45, 0.37, 0), trim)
	_box("BandR", Vector3(0.08, 0.74, 0.86), Vector3(0.45, 0.37, 0), trim)
	# A few brass cartridge heads on top as a calibre hint.
	for i: int in range(4):
		var cartridge: MeshInstance3D = MeshInstance3D.new()
		cartridge.name = "Round%d" % i
		var cyl: CylinderMesh = CylinderMesh.new()
		cyl.top_radius = 0.035
		cyl.bottom_radius = 0.035
		cyl.height = 0.16
		cartridge.mesh = cyl
		cartridge.position = Vector3(-0.36 + float(i) * 0.24, 0.83, 0.0)
		cartridge.material_override = brass
		add_child(cartridge)
	_make_label("AMMO", Vector3(0, 0.5, 0.42), 0.32, Color(1, 0.78, 0.3))


func _build_workbench() -> void:
	prompt = "[F] 打开枪械工作台"
	var wood: StandardMaterial3D = _mat(Color(0.36, 0.25, 0.16), 0.05, 0.8)
	var metal: StandardMaterial3D = _mat(Color(0.45, 0.5, 0.55), 0.85, 0.35)
	var tool: StandardMaterial3D = _mat(Color(0.18, 0.2, 0.24), 0.6, 0.5)
	# Table top + four legs.
	_box("BenchTop", Vector3(2.4, 0.12, 1.0), Vector3(0, 0.92, 0), wood)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_box("Leg", Vector3(0.1, 0.9, 0.1), Vector3(sx * 1.05, 0.45, sz * 0.4), metal)
	# Backboard + a vice + tool silhouettes.
	_box("Backboard", Vector3(2.4, 0.7, 0.08), Vector3(0, 1.4, -0.46), wood)
	_box("Vice", Vector3(0.4, 0.22, 0.3), Vector3(-0.55, 1.08, 0.0), metal)
	_box("Tool1", Vector3(0.5, 0.06, 0.06), Vector3(0.45, 1.02, -0.1), tool)
	_box("Tool2", Vector3(0.06, 0.28, 0.06), Vector3(0.8, 1.08, -0.1), tool)
	# Small lamp over the bench.
	_box("LampArm", Vector3(0.06, 0.5, 0.06), Vector3(0.95, 1.55, -0.4), metal)
	_box("LampHead", Vector3(0.3, 0.1, 0.22), Vector3(0.78, 1.8, -0.3), tool)
	_make_label("WORKBENCH", Vector3(0, 1.42, -0.4), 0.3, Color(0.45, 0.85, 1.0))


func _build_terminal() -> void:
	prompt = "[F] 接入训练终端"
	var body: StandardMaterial3D = _mat(Color(0.10, 0.14, 0.18), 0.7, 0.35)
	var metal: StandardMaterial3D = _mat(Color(0.30, 0.36, 0.42), 0.88, 0.3)
	var screen: StandardMaterial3D = _mat(Color(0.03, 0.10, 0.10), 0.1, 0.25)
	screen.emission_enabled = true
	screen.emission = Color(0.10, 0.85, 0.62)
	screen.emission_energy = 0.55
	var accent: StandardMaterial3D = _mat(Color(0.20, 0.95, 0.70), 0.0, 0.4)
	accent.emission_enabled = true
	accent.emission = Color(0.16, 0.9, 0.62)
	accent.emission_energy = 1.4

	# Pedestal + angled console housing.
	_box("Base", Vector3(0.9, 0.18, 0.7), Vector3(0, 0.09, 0), metal)
	_box("Column", Vector3(0.55, 0.95, 0.45), Vector3(0, 0.66, 0), body)
	var console: MeshInstance3D = _box("Console", Vector3(1.0, 0.62, 0.16),
			Vector3(0, 1.32, -0.06), body)
	console.rotation.x = deg_to_rad(-18.0)
	# Glowing screen, tilted with the console so it faces the player.
	var scr: MeshInstance3D = _box("Screen", Vector3(0.82, 0.44, 0.02),
			Vector3(0, 1.34, 0.028), screen)
	scr.rotation.x = deg_to_rad(-18.0)
	# Thin bezel strips around the screen.
	for sx: float in [-1.0, 1.0]:
		var edge: MeshInstance3D = _box("BezelV", Vector3(0.025, 0.5, 0.03),
				Vector3(sx * 0.44, 1.34, 0.03), metal)
		edge.rotation.x = deg_to_rad(-18.0)
	# Status bar + a few "readout" lines on the screen.
	var bar: MeshInstance3D = _box("Status", Vector3(0.7, 0.03, 0.01),
			Vector3(0, 1.52, 0.045), accent)
	bar.rotation.x = deg_to_rad(-18.0)
	for i: int in range(3):
		var line: MeshInstance3D = _box("Readout%d" % i, Vector3(0.5 - float(i) * 0.1, 0.018, 0.01),
				Vector3(-0.05, 1.32 - float(i) * 0.07, 0.045), accent)
		line.rotation.x = deg_to_rad(-18.0)
	# Side vents and an indicator lamp on the column.
	_box("Vent", Vector3(0.02, 0.3, 0.24), Vector3(0.29, 0.7, 0.0), metal)
	_box("Lamp", Vector3(0.06, 0.06, 0.06), Vector3(0.0, 1.02, 0.24), accent)
	_make_label("TRAINING", Vector3(0, 1.66, -0.02), 0.3, Color(0.3, 1.0, 0.75))


func _build_deploy_gate() -> void:
	prompt = "[F] 部署至行动区域"
	var dark: StandardMaterial3D = _mat(Color(0.06, 0.09, 0.07), 0.6, 0.4)
	var metal: StandardMaterial3D = _mat(Color(0.20, 0.24, 0.21), 0.85, 0.3)
	var glow: StandardMaterial3D = _mat(Color(0.55, 0.95, 0.15), 0.0, 0.35)
	glow.emission_enabled = true
	glow.emission = Color(0.45, 0.9, 0.12)
	glow.emission_energy_multiplier = 1.6

	# Portal frame: two uprights + lintel, reads as a gate rather than a console.
	for sx: float in [-1.0, 1.0]:
		_box("Post", Vector3(0.18, 2.6, 0.18), Vector3(sx * 1.1, 1.3, 0), metal)
		_box("Strip", Vector3(0.06, 2.3, 0.06), Vector3(sx * 1.1, 1.3, -0.11), glow)
	_box("Lintel", Vector3(2.4, 0.18, 0.18), Vector3(0, 2.6, 0), metal)
	_box("LintelStrip", Vector3(2.1, 0.06, 0.06), Vector3(0, 2.6, -0.11), glow)
	# Floor plate with hazard stripes.
	_box("Plate", Vector3(2.4, 0.05, 1.2), Vector3(0, 0.025, -0.3), dark)
	for i: int in range(5):
		var stripe: MeshInstance3D = _box("Hazard%d" % i, Vector3(0.14, 0.012, 1.0),
				Vector3(-0.9 + float(i) * 0.45, 0.055, -0.3), glow)
		stripe.rotation.y = deg_to_rad(28.0)
	_make_label("DEPLOY // 部署", Vector3(0, 2.95, 0), 0.3, Color(0.65, 1.0, 0.18))


## Wall of lockers: reads as "your stuff is in here".
func _build_stash() -> void:
	prompt = "[F] 打开仓库"
	var body: StandardMaterial3D = _mat(Color(0.14, 0.15, 0.13), 0.55, 0.55)
	var trim: StandardMaterial3D = _mat(Color(0.26, 0.27, 0.24), 0.7, 0.4)
	var lamp: StandardMaterial3D = _mat(Color(1.0, 0.66, 0.22), 0.0, 0.4)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.58, 0.16)
	lamp.emission_energy_multiplier = 1.3

	_box("Frame", Vector3(2.2, 2.3, 0.7), Vector3(0, 1.15, 0), body)
	for i: int in range(3):
		for j: int in range(2):
			var door: MeshInstance3D = _box("Door", Vector3(0.66, 0.66, 0.06),
					Vector3(-0.7 + float(i) * 0.7, 0.55 + float(j) * 0.78, 0.36), trim)
			door.rotation.y = 0.0
	_box("Top", Vector3(2.3, 0.1, 0.8), Vector3(0, 2.34, 0), trim)
	for i: int in range(4):
		_box("Vent", Vector3(0.12, 0.03, 0.02), Vector3(-0.5 + float(i) * 0.34, 2.0, 0.37), lamp)
	_make_label("STASH // 仓库", Vector3(0, 2.62, 0), 0.28, Color(1.0, 0.68, 0.24))


func _build_shop() -> void:
	prompt = "[F] 打开军需商店"
	var shell: StandardMaterial3D = _mat(Color(0.10, 0.12, 0.14), 0.75, 0.35)
	var metal: StandardMaterial3D = _mat(Color(0.34, 0.38, 0.42), 0.85, 0.3)
	var screen: StandardMaterial3D = _mat(Color(0.10, 0.05, 0.14), 0.1, 0.25)
	screen.emission_enabled = true
	screen.emission = Color(0.72, 0.42, 1.0)
	screen.emission_energy_multiplier = 0.7
	var accent: StandardMaterial3D = _mat(Color(0.86, 0.55, 1.0), 0.0, 0.4)
	accent.emission_enabled = true
	accent.emission = Color(0.78, 0.42, 1.0)
	accent.emission_energy_multiplier = 1.5

	_box("Cabinet", Vector3(1.5, 2.1, 0.8), Vector3(0, 1.05, 0), shell)
	_box("Face", Vector3(1.3, 1.5, 0.06), Vector3(0, 1.35, 0.42), screen)
	for i: int in range(3):
		_box("Shelf", Vector3(1.34, 0.04, 0.1), Vector3(0, 0.85 + float(i) * 0.38, 0.44), metal)
	for i: int in range(4):
		_box("Item%d" % i, Vector3(0.16, 0.2, 0.12),
				Vector3(-0.42 + float(i) * 0.28, 0.98, 0.46), accent)
	_box("Panel", Vector3(0.5, 0.3, 0.06), Vector3(0, 0.55, 0.42), accent)
	_make_label("REQUISITION // 商店", Vector3(0, 2.32, 0), 0.26, Color(0.86, 0.58, 1.0))


func _build_loadout_rack() -> void:
	prompt = "[F] 战前准备"
	var metal: StandardMaterial3D = _mat(Color(0.30, 0.34, 0.30), 0.85, 0.32)
	var fabric: StandardMaterial3D = _mat(Color(0.17, 0.21, 0.16), 0.05, 0.85)
	var glow: StandardMaterial3D = _mat(Color(0.45, 1.0, 0.55), 0.0, 0.4)
	glow.emission_enabled = true
	glow.emission = Color(0.35, 0.95, 0.45)
	glow.emission_energy_multiplier = 1.3

	for sx: float in [-1.0, 1.0]:
		_box("Post", Vector3(0.14, 2.2, 0.14), Vector3(sx * 1.0, 1.1, 0), metal)
	_box("Rail", Vector3(2.3, 0.12, 0.12), Vector3(0, 2.16, 0), metal)
	# Hanging plate carrier + pack silhouette.
	_box("Vest", Vector3(0.8, 0.95, 0.16), Vector3(-0.42, 1.55, 0.02), fabric)
	_box("VestPlate", Vector3(0.5, 0.4, 0.06), Vector3(-0.42, 1.6, 0.12), metal)
	_box("Pack", Vector3(0.7, 0.85, 0.34), Vector3(0.45, 1.6, 0.0), fabric)
	_box("PackLid", Vector3(0.72, 0.12, 0.36), Vector3(0.45, 2.0, 0.0), metal)
	_box("Shelf", Vector3(2.2, 0.08, 0.6), Vector3(0, 0.55, 0.1), metal)
	for i: int in range(3):
		_box("Box%d" % i, Vector3(0.3, 0.22, 0.3),
				Vector3(-0.55 + float(i) * 0.55, 0.7, 0.1), fabric)
	_box("Strip", Vector3(1.9, 0.05, 0.05), Vector3(0, 2.05, 0.1), glow)
	_make_label("LOADOUT // 准备", Vector3(0, 2.42, 0), 0.26, Color(0.45, 1.0, 0.55))


func _make_label(text: String, pos: Vector3, scale: float, color: Color) -> void:
	var label: Label3D = Label3D.new()
	label.name = "Label"
	label.text = text
	label.position = pos
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 64
	label.scale = Vector3(scale, scale, scale)
	label.modulate = color
	add_child(label)
