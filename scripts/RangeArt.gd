## Range art director.
##
## Replaces the old plain concrete box with the look of a modern commercial
## indoor range: epoxy floor in deep green-grey with painted hazard markings,
## fair-faced concrete walls with a dark wainscot, galvanised steel everywhere,
## yellow accents, chain-link lane fences and — the signature feature —
## partitions of frosted glass engraved with topographic contour lines.
##
## Everything is built procedurally at runtime; no external art is required.
## All range geometry that should stop the player/bullets lives on layer 2,
## exactly like the room shell did before.
class_name RangeArt
extends Node3D

# Room envelope — must stay in sync with Main.ROOM_* (Main keeps its own copy
# for target/sign placement). Width across X, depth along Z.
const HALF_W: float = 22.0
const BACK_Z: float = -45.0
const FRONT_Z: float = 12.0
const ROOM_H: float = 6.5

## Firing line. Everything forward of this is downrange.
const LINE_Z: float = -2.0
## Lane boundaries in X: five 6 m bays, the centre bay straddling x = 0 so the
## player spawns looking straight down a clear lane.
const LANE_XS: Array[float] = [-15.0, -9.0, -3.0, 3.0, 9.0, 15.0]
const BAY_XS: Array[float] = [-12.0, -6.0, 0.0, 6.0, 12.0]

const WALL_INNER: float = HALF_W - 0.28  # inner face of the 0.56 m thick walls
const PANE_T: float = 0.03

var _tex: Dictionary = {}
var _mat: Dictionary = {}
var _shader_glass: Shader
var _shader_link: Shader
var _hazard_tex: ImageTexture


## Called by Main right after it generated the shared procedural texture sets.
func setup(texture_set: Dictionary) -> void:
	_tex = texture_set
	_shader_glass = load("res://shaders/contour_glass.gdshader") as Shader
	_shader_link = load("res://shaders/chain_link.gdshader") as Shader
	_build_materials()
	_build_shell()
	_build_floor_paint()
	_build_wall_dressing()
	_build_firing_booth()
	_build_lane_fences()
	_build_glass_partitions()
	_build_ceiling()
	_build_backstop()
	_build_props()
	_build_lighting()


# --------------------------------------------------------------------------- #
# Materials
# --------------------------------------------------------------------------- #
func _build_materials() -> void:
	_hazard_tex = _make_hazard_texture()

	# Floor: dark green-grey epoxy. A fine-grain noise set keeps the surface from
	# banding while the scalar roughness keeps the paint semi-matte — letting the
	# generated roughness map through here reads as specular static, not concrete.
	_mat["floor"] = _pbr(Color(0.42, 0.47, 0.43), 0.04, "concrete", 1.5)
	var floor_mat: StandardMaterial3D = _mat["floor"] as StandardMaterial3D
	floor_mat.roughness = 0.70
	floor_mat.roughness_texture = null
	floor_mat.normal_scale = 0.22
	floor_mat.uv1_scale = Vector3(1.5, 1.5, 1.5)

	_mat["wall"] = _pbr(Color(0.86, 0.87, 0.85), 0.0, "concrete", 0.85)
	var wall_mat: StandardMaterial3D = _mat["wall"] as StandardMaterial3D
	wall_mat.roughness = 0.82
	wall_mat.roughness_texture = null
	wall_mat.normal_scale = 0.30

	_mat["wall_dark"] = _pbr(Color(0.54, 0.56, 0.55), 0.0, "concrete", 0.85)
	var dark_mat: StandardMaterial3D = _mat["wall_dark"] as StandardMaterial3D
	dark_mat.roughness = 0.85
	dark_mat.roughness_texture = null
	dark_mat.normal_scale = 0.30

	_mat["wainscot"] = _pbr(Color(0.17, 0.21, 0.19), 0.06, "concrete", 1.1)
	var wains_mat: StandardMaterial3D = _mat["wainscot"] as StandardMaterial3D
	wains_mat.roughness = 0.55
	wains_mat.roughness_texture = null
	wains_mat.normal_scale = 0.22

	_mat["ceiling"] = _pbr(Color(0.56, 0.58, 0.57), 0.0, "concrete", 0.7)
	var ceil_mat: StandardMaterial3D = _mat["ceiling"] as StandardMaterial3D
	ceil_mat.roughness = 0.92
	ceil_mat.roughness_texture = null
	ceil_mat.normal_scale = 0.25

	_mat["steel"] = _pbr(Color(0.62, 0.65, 0.67), 0.85, "metal", 1.6)
	var steel_mat: StandardMaterial3D = _mat["steel"] as StandardMaterial3D
	steel_mat.roughness = 0.40
	steel_mat.roughness_texture = null
	steel_mat.normal_scale = 0.25

	_mat["steel_paint"] = _pbr(Color(0.50, 0.53, 0.55), 0.22, "metal", 1.6)
	var paint_mat: StandardMaterial3D = _mat["steel_paint"] as StandardMaterial3D
	paint_mat.roughness = 0.58
	paint_mat.roughness_texture = null

	_mat["steel_dark"] = _pbr(Color(0.17, 0.18, 0.19), 0.7, "metal", 1.8)
	var steel_dark: StandardMaterial3D = _mat["steel_dark"] as StandardMaterial3D
	steel_dark.roughness = 0.52
	steel_dark.roughness_texture = null
	steel_dark.normal_scale = 0.25

	_mat["rubber"] = _pbr(Color(0.36, 0.39, 0.37), 0.0, "rubber", 0.9)
	var rubber_mat: StandardMaterial3D = _mat["rubber"] as StandardMaterial3D
	rubber_mat.roughness = 0.95
	rubber_mat.roughness_texture = null

	_mat["yellow"] = _flat(Color(0.78, 0.55, 0.05), 0.15, 0.46)
	_mat["yellow_dim"] = _flat(Color(0.55, 0.40, 0.05), 0.1, 0.6)
	_mat["green_paint"] = _flat(Color(0.13, 0.21, 0.15), 0.25, 0.5)
	_mat["red"] = _flat(Color(0.21, 0.035, 0.028), 0.30, 0.62)
	_mat["lamp"] = _emissive(Color(0.90, 0.93, 0.98), Color(0.86, 0.92, 1.0), 1.55)
	_mat["led"] = _emissive(Color(1.0, 0.94, 0.84), Color(1.0, 0.90, 0.76), 1.35)
	_mat["screen"] = _emissive(Color(0.05, 0.10, 0.09), Color(0.25, 0.95, 0.72), 0.9)
	_mat["interior"] = _emissive(Color(0.62, 0.62, 0.60), Color(0.72, 0.70, 0.62), 0.55)

	var hazard: StandardMaterial3D = StandardMaterial3D.new()
	hazard.albedo_color = Color(1, 1, 1)
	hazard.albedo_texture = _hazard_tex
	hazard.uv1_scale = Vector3(7.0, 1.0, 1.0)
	hazard.roughness = 0.55
	hazard.metallic = 0.1
	_mat["hazard"] = hazard

	var link: ShaderMaterial = ShaderMaterial.new()
	link.shader = _shader_link
	link.set_shader_parameter("cell_size", 0.058)
	link.set_shader_parameter("wire", 0.085)
	_mat["chain"] = link


func _pbr(tint: Color, metallic: float, set_name: String, tile: float) -> StandardMaterial3D:
	var tex: Dictionary = _tex.get(set_name, {}) as Dictionary
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.albedo_texture = tex.get("albedo") as Texture2D
	mat.metallic = metallic
	mat.roughness = 0.8
	mat.roughness_texture = tex.get("rough") as Texture2D
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(tile, tile, tile)
	return mat


func _flat(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	return mat


func _emissive(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = _flat(color, 0.0, 0.55)
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	return mat


## Yellow/black diagonal hazard bands, baked into a tiny tileable texture.
func _make_hazard_texture() -> ImageTexture:
	var s: int = 64
	var img: Image = Image.create(s, s, false, Image.FORMAT_RGB8)
	for y: int in range(s):
		for x: int in range(s):
			var band: int = int(floor(float(x + y) / 16.0)) % 2
			img.set_pixel(x, y, Color(0.86, 0.66, 0.06) if band == 0
					else Color(0.05, 0.05, 0.055))
	return ImageTexture.create_from_image(img)


## One shader material per pane: the contour density is normalised to physical
## size so a 1 m screen and a 3 m panel engrave at the same scale.
func _glass_material(w: float, h: float, tint: Color, alpha: float, bands: float) -> ShaderMaterial:
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = _shader_glass
	mat.set_shader_parameter("panel_uv_scale", Vector2(maxf(w, 0.2) * 1.9, maxf(h, 0.2) * 1.9))
	mat.set_shader_parameter("glass_tint", tint)
	mat.set_shader_parameter("glass_alpha", alpha)
	mat.set_shader_parameter("contour_bands", bands)
	mat.set_shader_parameter("line_width", 0.040)
	mat.set_shader_parameter("minor_alpha", 0.30)
	mat.set_shader_parameter("line_emission", 0.14)
	mat.set_shader_parameter("backlight", 0.10)
	return mat


# --------------------------------------------------------------------------- #
# Shell — floor, ceiling, four walls (collidable, layer 2)
# --------------------------------------------------------------------------- #
func _build_shell() -> void:
	var width: float = HALF_W * 2.0
	var depth: float = FRONT_Z - BACK_Z
	var center_z: float = (FRONT_Z + BACK_Z) * 0.5

	_solid("Ground", Vector3(width, 0.4, depth), Vector3(0, -0.2, center_z), _mat["floor"])
	_solid("Ceiling", Vector3(width, 0.3, depth), Vector3(0, ROOM_H + 0.15, center_z), _mat["ceiling"])
	_solid("BackWall", Vector3(width, ROOM_H, 0.56), Vector3(0, ROOM_H * 0.5, BACK_Z), _mat["wall_dark"])
	_solid("FrontWall", Vector3(width, ROOM_H, 0.56), Vector3(0, ROOM_H * 0.5, FRONT_Z), _mat["wall"])
	_solid("LeftWall", Vector3(0.56, ROOM_H, depth), Vector3(-HALF_W, ROOM_H * 0.5, center_z), _mat["wall"])
	_solid("RightWall", Vector3(0.56, ROOM_H, depth), Vector3(HALF_W, ROOM_H * 0.5, center_z), _mat["wall"])


# --------------------------------------------------------------------------- #
# Floor paint: firing line, lane guides, distance hashes, bay numbers
# --------------------------------------------------------------------------- #
func _build_floor_paint() -> void:
	var paint: Material = _mat["yellow_dim"]
	var paint_hot: Material = _mat["yellow"]

	# Hazard band along the firing line, plus a second thin guide line.
	_box("FireLineBand", Vector3(42.0, 0.014, 0.42), Vector3(0, 0.008, LINE_Z), _mat["hazard"])
	_box("FireLineEdge", Vector3(42.0, 0.012, 0.06), Vector3(0, 0.008, LINE_Z - 0.32), paint_hot)

	# One guide line down each lane boundary, from the line to the backstop.
	for x: float in LANE_XS:
		_box("LaneGuide_%d" % int(x), Vector3(0.075, 0.012, 42.0),
				Vector3(x, 0.008, LINE_Z - 21.5), paint)

	# Transverse distance hashes every 10 m, with stencilled numbers at the edge.
	for i: int in range(4):
		var dist: int = 10 + i * 10
		var z: float = -float(dist)
		_box("DistHash_%02d" % dist, Vector3(41.0, 0.014, 0.10),
				Vector3(0, 0.008, z), paint_hot)
		_stencil("%dM" % dist, Vector3(-19.2, 0.02, z + 0.55), 0.55, 0.35, true)
		_stencil("%dM" % dist, Vector3(19.2, 0.02, z + 0.55), 0.55, 0.35, true)

	# Shooting-position brackets on the line and stencilled bay numbers.
	for i: int in range(BAY_XS.size()):
		var bx: float = BAY_XS[i]
		for sx: float in [-1.0, 1.0]:
			_box("Stance_%d_%d" % [i, int(sx)], Vector3(0.06, 0.012, 0.9),
					Vector3(bx + sx * 0.55, 0.009, LINE_Z + 0.75), paint)
		_box("StanceBar_%d" % i, Vector3(1.18, 0.012, 0.06),
				Vector3(bx, 0.009, LINE_Z + 1.18), paint)
		_stencil("%02d" % (i + 1), Vector3(bx, 0.02, LINE_Z - 2.2), 1.5, 0.30, false)

	# Concrete slab joints: a faint grid that breaks up the long floor run.
	for i: int in range(8):
		var jz: float = LINE_Z - 5.0 - float(i) * 5.2
		_box("SlabJoint_%02d" % i, Vector3(43.0, 0.006, 0.035),
				Vector3(0, 0.005, jz), _mat["steel_dark"])
	for x: float in LANE_XS:
		_box("SlabJointX_%d" % int(x), Vector3(0.03, 0.006, 42.0),
				Vector3(x, 0.004, LINE_Z - 21.0), _mat["steel_dark"])

	# Hatched walkway across the entry apron.
	_box("ApronHatch", Vector3(44.0, 0.012, 0.9), Vector3(0, 0.007, 9.6), _mat["hazard"])


# --------------------------------------------------------------------------- #
# Wall dressing: wainscot, joints, pilasters, pipes, panels, signage
# --------------------------------------------------------------------------- #
func _build_wall_dressing() -> void:
	var z0: float = LINE_Z + 8.0   # dressing runs from here to the backstop
	var z1: float = BACK_Z + 0.6
	var length: float = z0 - z1
	var mid_z: float = (z0 + z1) * 0.5

	for side: float in [-1.0, 1.0]:
		var x: float = side * (WALL_INNER - 0.01)
		var sx: float = side

		# Dark green painted wainscot with a yellow nosing.
		_box("Wainscot_%d" % int(sx), Vector3(0.05, 1.15, length),
				Vector3(x, 0.575, mid_z), _mat["wainscot"])
		_box("WainscotNose_%d" % int(sx), Vector3(0.07, 0.055, length),
				Vector3(x, 1.175, mid_z), _mat["yellow"])
		# Painted kick band at the very bottom.
		_box("Kick_%d" % int(sx), Vector3(0.065, 0.14, length),
				Vector3(x, 0.07, mid_z), _mat["steel_dark"])

		# Horizontal form-work joints above the wainscot.
		for k: int in range(1, 4):
			var y: float = 1.15 + float(k) * 1.55
			_box("Joint_%d_%d" % [int(sx), k], Vector3(0.03, 0.03, length),
					Vector3(x, y, mid_z), _mat["wall_dark"])

		# Pilasters every 6 m, with a hazard-sleeved foot.
		for i: int in range(8):
			var pz: float = 6.0 - float(i) * 6.0
			if pz < z1 + 0.5:
				continue
			_box("Pilaster_%d_%d" % [int(sx), i], Vector3(0.34, ROOM_H, 0.62),
					Vector3(side * (WALL_INNER - 0.18), ROOM_H * 0.5, pz), _mat["wall"])
			_box("PilasterFoot_%d_%d" % [int(sx), i], Vector3(0.38, 0.34, 0.66),
					Vector3(side * (WALL_INNER - 0.18), 0.17, pz), _mat["hazard"])

		# Service pipes: yellow supply run on the left, red deluge on the right.
		var pipe_mat: Material = _mat["yellow"] if sx < 0.0 else _mat["red"]
		var pipe_x: float = side * (WALL_INNER - 0.34)
		_cyl("Pipe_%d" % int(sx), 0.085, length - 1.0, Vector3(pipe_x, 3.45, mid_z),
				pipe_mat, Vector3(90, 0, 0))
		for i: int in range(7):
			var bz: float = z0 - 3.0 - float(i) * 6.0
			if bz < z1:
				continue
			_box("PipeBracket_%d_%d" % [int(sx), i], Vector3(0.18, 0.06, 0.1),
					Vector3(pipe_x + side * 0.1, 3.45, bz), _mat["steel_dark"])

		# Chain-link equipment cages, floor to ceiling, framed in yellow paint.
		# This is what gives the hall its layered industrial read.
		for i: int in range(5):
			var cz: float = -4.0 - float(i) * 8.6
			if cz < z1 + 2.0:
				continue
			var cage_x: float = side * (WALL_INNER - 0.42)
			_box("CagePostL_%d_%d" % [int(sx), i], Vector3(0.09, 3.9, 0.09),
					Vector3(cage_x, 1.95, cz - 4.0), _mat["yellow"])
			_box("CagePostR_%d_%d" % [int(sx), i], Vector3(0.09, 3.9, 0.09),
					Vector3(cage_x, 1.95, cz + 4.0), _mat["yellow"])
			_box("CageRailT_%d_%d" % [int(sx), i], Vector3(0.09, 0.09, 8.1),
					Vector3(cage_x, 3.9, cz), _mat["yellow"])
			_box("CageRailB_%d_%d" % [int(sx), i], Vector3(0.09, 0.09, 8.1),
					Vector3(cage_x, 0.12, cz), _mat["yellow"])
			# Dark green mesh panels read as enclosures at any distance; a fine
			# chain-link shader just dissolves into haze this far from the lane.
			_box("CagePanel_%d_%d" % [int(sx), i], Vector3(0.03, 3.6, 7.8),
					Vector3(cage_x, 1.98, cz), _mat["green_paint"])
			for k: int in range(3):
				_box("CageBar_%d_%d_%d" % [int(sx), i, k], Vector3(0.06, 0.05, 7.8),
						Vector3(cage_x - side * 0.04, 1.1 + float(k) * 1.25, cz), _mat["yellow"])
			# Something worth locking up behind the mesh.
			_box("CageCrate_%d_%d" % [int(sx), i], Vector3(0.8, 1.0, 2.4),
					Vector3(side * (WALL_INNER - 0.75), 0.5, cz - 2.2), _mat["green_paint"])

		# Wall-mounted distance plates.
		for i: int in range(3):
			var dz: float = -10.0 - float(i) * 10.0
			_box("DistPlate_%d_%d" % [int(sx), i], Vector3(0.04, 0.42, 0.62),
					Vector3(x, 2.55, dz), _mat["steel_dark"])

		# Warning plates and an emergency lamp near the line.
		_warning_plate(Vector3(x + side * 0.02, 2.1, LINE_Z - 0.9), side)
		_box("EmergencyLamp_%d" % int(sx), Vector3(0.1, 0.3, 0.2),
				Vector3(side * (WALL_INNER - 0.12), 3.3, LINE_Z + 2.4), _mat["red"])

	# Big painted lane numerals on both walls — the reference hall's most
	# recognisable piece of wayfinding.
	for side: float in [-1.0, 1.0]:
		for i: int in range(BAY_XS.size()):
			# Retro-reflective paint: unshaded so it reads at 30 m in a dark hall.
			var num: Label3D = _label("%02d" % (i + 1),
					Vector3(side * (WALL_INNER - 0.06), 3.1, -10.0 - float(i) * 6.5),
					2.1, Color(0.46, 0.44, 0.34))
			num.shaded = false
			num.rotation_degrees = Vector3(0, -90.0 * side, 0)


## Red-on-white "WARNING" plate, facing into the room.
func _warning_plate(pos: Vector3, side: float) -> void:
	_box("WarnPlate_%d" % int(side), Vector3(0.04, 0.34, 0.9), pos, _mat["wall"])
	_box("WarnBand_%d" % int(side), Vector3(0.05, 0.1, 0.9),
			pos + Vector3(0, 0.12, 0), _mat["red"])
	var label: Label3D = _label("WARNING", pos + Vector3(-side * 0.03, -0.06, 0), 0.5,
			Color(0.95, 0.32, 0.26))
	label.rotation_degrees = Vector3(0, -90.0 * side, 0)


# --------------------------------------------------------------------------- #
# Firing-line booth: portal beam, contour-glass dividers, LED edging
# --------------------------------------------------------------------------- #
func _build_firing_booth() -> void:
	# Full-width portal that visually caps the firing line.
	_box("PortalBeam", Vector3(43.0, 0.30, 0.34), Vector3(0, 2.62, LINE_Z - 0.3), _mat["steel"])
	_box("PortalAccent", Vector3(43.0, 0.05, 0.36), Vector3(0, 2.46, LINE_Z - 0.3), _mat["yellow"])
	for side: float in [-1.0, 1.0]:
		_box("PortalColumn_%d" % int(side), Vector3(0.36, 2.62, 0.36),
				Vector3(side * 21.3, 1.31, LINE_Z - 0.3), _mat["steel"])
		_box("PortalColumnFoot_%d" % int(side), Vector3(0.40, 0.42, 0.40),
				Vector3(side * 21.3, 0.21, LINE_Z - 0.3), _mat["hazard"])

	# Bay numbers on the beam, centred over each bay.
	for i: int in range(BAY_XS.size()):
		_stencil("%02d" % (i + 1), Vector3(BAY_XS[i], 2.36, LINE_Z - 0.12), 0.66, 1.15, false)

	# Contour-glass dividers between bays. They run 2.2 m along Z so the shooter
	# stands beside the pane, exactly like the reference booth.
	for i: int in range(LANE_XS.size()):
		_divider(LANE_XS[i], 2.2, 1.78, i == 0 or i == LANE_XS.size() - 1)


## One glass lane divider: steel frame + kick plate + engraved pane + shelf.
func _divider(x: float, length: float, height: float, heavy: bool) -> void:
	var z_center: float = LINE_Z + 0.9
	var post_t: float = 0.10 if heavy else 0.075
	var base_h: float = 0.42
	var pane_y: float = base_h + height * 0.5

	_box("DivKick_%d" % int(x), Vector3(0.13, base_h, length),
			Vector3(x, base_h * 0.5, z_center), _mat["steel_dark"])
	_box("DivKickCap_%d" % int(x), Vector3(0.15, 0.03, length),
			Vector3(x, base_h - 0.015, z_center), _mat["yellow"])

	for sz: float in [-1.0, 1.0]:
		_box("DivPost_%d_%d" % [int(x), int(sz)], Vector3(post_t, height + 0.12, post_t),
				Vector3(x, pane_y, z_center + sz * (length * 0.5 - post_t * 0.5)), _mat["steel"])

	# Frame rails.
	_box("DivRailTop_%d" % int(x), Vector3(post_t, 0.07, length),
			Vector3(x, base_h + height + 0.035, z_center), _mat["steel"])
	_box("DivRailBot_%d" % int(x), Vector3(post_t, 0.05, length),
			Vector3(x, base_h + 0.025, z_center), _mat["steel"])

	# The pane itself.
	var pane: MeshInstance3D = _box("DivGlass_%d" % int(x),
			Vector3(PANE_T, height, length - 0.14), Vector3(x, pane_y, z_center),
			_glass_material(length, height, Color(0.58, 0.66, 0.64), 0.20, 11.0))
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Edge-lit LED strip tucked under the top rail — makes the engraving glow.
	_box("DivLed_%d" % int(x), Vector3(0.045, 0.02, length - 0.2),
			Vector3(x, base_h + height - 0.03, z_center), _mat["led"])

	# Solid to the player and to bullets.
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "DivBody_%d" % int(x)
	body.position = Vector3(x, pane_y, z_center)
	body.collision_layer = 2
	body.collision_mask = 0
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(0.12, height + base_h, length)
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	# Box spans from the floor to the top rail.
	col.position = Vector3(0, (base_h + height + 0.07) * 0.5 - pane_y, 0)
	body.add_child(col)
	add_child(body)


# --------------------------------------------------------------------------- #
# Downrange lane fences: steel posts, yellow rail, chain-link infill
# --------------------------------------------------------------------------- #
func _build_lane_fences() -> void:
	var rail_mat: Material = _mat["yellow"]
	for x: float in LANE_XS:
		var z_from: float = LINE_Z - 1.6
		var z_to: float = BACK_Z + 1.4
		var span: float = 9.6
		var count: int = int(ceil((z_from - z_to) / span))
		for i: int in range(count + 1):
			var pz: float = z_from - float(i) * span
			if pz < z_to:
				pz = z_to
			_box("FencePost_%d_%d" % [int(x), i], Vector3(0.08, 1.58, 0.08),
					Vector3(x, 0.79, pz), _mat["yellow"])
			_box("FencePostFoot_%d_%d" % [int(x), i], Vector3(0.20, 0.07, 0.20),
					Vector3(x, 0.035, pz), _mat["steel_dark"])
			if i == count:
				break
			var seg: float = minf(span, pz - z_to)
			if seg < 0.6:
				continue
			var cz: float = pz - seg * 0.5
			var mesh: MeshInstance3D = _box("Fence_%d_%d" % [int(x), i],
					Vector3(0.012, 1.36, seg - 0.09), Vector3(x, 0.76, cz),
					_mat["chain"])
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_box("FenceRail_%d_%d" % [int(x), i], Vector3(0.06, 0.07, seg),
					Vector3(x, 1.46, cz), rail_mat)
			_box("FenceKick_%d_%d" % [int(x), i], Vector3(0.05, 0.10, seg),
					Vector3(x, 0.08, cz), rail_mat)


# --------------------------------------------------------------------------- #
# Feature partitions: control room, side screens, observation light-wall
# --------------------------------------------------------------------------- #
func _build_glass_partitions() -> void:
	# --- Range control room, back-left corner ------------------------------- #
	var room_x: float = -9.0
	var room_z: float = 7.6
	# Solid side/back walls (they never need to be entered).
	_solid("ControlWall_X", Vector3(0.22, 2.9, 4.0), Vector3(room_x, 1.45, 9.7), _mat["wall"])
	_solid("ControlWall_Z", Vector3(12.6, 2.9, 0.22), Vector3(-15.3, 1.45, 11.7), _mat["wall"])
	_box("ControlHazard", Vector3(0.05, 0.28, 4.0), Vector3(room_x + 0.13, 0.16, 9.7), _mat["hazard"])
	_box("ControlSign", Vector3(0.05, 0.34, 1.5), Vector3(room_x + 0.14, 2.35, 9.2), _mat["steel_dark"])
	_label("RANGE CONTROL", Vector3(room_x + 0.17, 2.35, 9.2), 0.36, Color(0.85, 0.9, 0.86)).rotation_degrees = Vector3(0, 90, 0)
	# Interior dressing: a lit rear panel, desk, monitor, so the glass reads as a
	# window into a working room rather than a light box.
	_box("ControlCeiling", Vector3(12.6, 0.12, 4.2), Vector3(-15.3, 2.94, 9.75), _mat["wall_dark"])
	_box("ControlBacklight", Vector3(11.8, 0.85, 0.06), Vector3(-15.3, 2.45, 11.55), _mat["interior"])
	_box("ControlDesk", Vector3(5.4, 0.09, 0.8), Vector3(-15.4, 0.86, 10.3), _mat["steel_dark"])
	for i: int in range(3):
		_box("ControlLeg_%d" % i, Vector3(0.07, 0.84, 0.07),
				Vector3(-17.6 + float(i) * 2.2, 0.42, 10.3), _mat["steel"])
	_box("ControlScreen", Vector3(1.5, 0.85, 0.06), Vector3(-15.6, 1.35, 10.55), _mat["screen"])
	_box("ControlChair", Vector3(0.6, 0.5, 0.6), Vector3(-13.2, 0.45, 9.6), _mat["steel_dark"])

	# Glass front of the control room: three panes in a galvanised frame.
	var front_z: float = room_z
	var start_x: float = -21.2
	var pane_w: float = 3.9
	for i: int in range(3):
		var px: float = start_x + pane_w * (float(i) + 0.5)
		_glass_wall_pane(Vector3(px, 1.75, front_z), pane_w - 0.10, 2.30, 1,
				Color(0.56, 0.64, 0.62), 0.24, 12.0)
	_box("ControlSill", Vector3(12.6, 0.52, 0.24), Vector3(-15.3, 0.26, front_z), _mat["steel_dark"])
	_box("ControlSillCap", Vector3(12.7, 0.04, 0.30), Vector3(-15.3, 0.54, front_z), _mat["yellow"])
	_box("ControlHeader", Vector3(12.6, 0.26, 0.26), Vector3(-15.3, 3.05, front_z), _mat["steel"])
	_box("ControlMullion", Vector3(0.09, 2.6, 0.22), Vector3(room_x, 1.75, front_z), _mat["steel"])
	_glass_wall_pane(Vector3(room_x, 1.75, 9.75), 4.0, 2.30, 0,
			Color(0.56, 0.64, 0.62), 0.24, 12.0)

	# --- Side screens flanking the firing line ------------------------------ #
	for side: float in [-1.0, 1.0]:
		var px: float = side * 18.6
		_glass_wall_pane(Vector3(px, 1.55, LINE_Z + 0.4), 4.6, 2.0, 0,
				Color(0.62, 0.70, 0.68), 0.16, 10.0)
		_box("SideScreenPost_%d" % int(side), Vector3(0.1, 2.6, 0.1),
				Vector3(px, 1.3, LINE_Z + 0.4), _mat["steel"])

	# --- Backlit observation wall on the right aisle ------------------------ #
	for i: int in range(3):
		var pz: float = 1.2 + float(i) * 2.6
		var pane: MeshInstance3D = _box("ObsGlass_%d" % i, Vector3(0.03, 1.9, 2.4),
				Vector3(WALL_INNER - 0.22, 2.15, pz),
				_glass_material(2.4, 1.9, Color(0.60, 0.68, 0.66), 0.20, 13.0))
		pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_box("ObsLightbox_%d" % i, Vector3(0.03, 1.7, 2.2),
				Vector3(WALL_INNER - 0.06, 2.15, pz), _mat["led"])
		_box("ObsFrameV_%d" % i, Vector3(0.10, 2.1, 0.08),
				Vector3(WALL_INNER - 0.16, 2.15, pz - 1.24), _mat["steel"])
	_box("ObsFrameTop", Vector3(0.12, 0.09, 8.0), Vector3(WALL_INNER - 0.16, 3.16, 3.8), _mat["steel"])
	_box("ObsFrameBottom", Vector3(0.12, 0.12, 8.0), Vector3(WALL_INNER - 0.16, 1.16, 3.8), _mat["steel"])
	_box("ObsSill", Vector3(0.22, 0.06, 8.0), Vector3(WALL_INNER - 0.24, 1.20, 3.8), _mat["yellow"])


## A framed glass wall pane. axis 0 = faces ±X, axis 1 = faces ±Z.
func _glass_wall_pane(center: Vector3, width: float, height: float, axis: int,
		tint: Color, alpha: float, bands: float) -> void:
	var size: Vector3 = Vector3(PANE_T, height, width) if axis == 0 \
			else Vector3(width, height, PANE_T)
	var mat: ShaderMaterial = _glass_material(width, height, tint, alpha, bands)
	var pane: MeshInstance3D = _box("Pane", size, center, mat)
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Thin steel surround keeps every pane reading as architecture, not a decal.
	var t: Vector3 = Vector3(0.06, height + 0.06, 0.06)
	var half: float = width * 0.5
	for s: float in [-1.0, 1.0]:
		var p: Vector3 = center + (Vector3(0, 0, s * half) if axis == 0 else Vector3(s * half, 0, 0))
		_box("PaneFrame", t, p, _mat["steel"])


# --------------------------------------------------------------------------- #
# Ceiling: coffered concrete grid + luminous panel array
# --------------------------------------------------------------------------- #
func _build_ceiling() -> void:
	var y: float = ROOM_H - 0.18

	# Transverse concrete beams.
	for i: int in range(9):
		var z: float = 8.0 - float(i) * 6.4
		_box("CeilBeamT_%02d" % i, Vector3(43.0, 0.34, 0.30), Vector3(0, y, z), _mat["wall_dark"])
	# Longitudinal beams.
	for i: int in range(7):
		var x: float = -21.4 + float(i) * 7.13
		_box("CeilBeamL_%02d" % i, Vector3(0.26, 0.30, 57.0), Vector3(x, y + 0.02, -16.5),
				_mat["wall_dark"])

	# Big luminous grid over the firing apron. Rows sit in the 6.4 m coffers
	# between the transverse beams (beam centres: 8, 1.6, -4.8, ...).
	for row: int in range(2):
		for col: int in range(3):
			var px: float = -14.0 + float(col) * 14.0
			var pz: float = 4.8 - float(row) * 6.4
			_light_panel(Vector3(px, y - 0.16, pz), Vector2(3.0, 1.9))

	# Long strip panels downrange, two columns, also centred in the coffers.
	for row: int in range(6):
		for col: int in range(2):
			var px: float = -7.5 + float(col) * 15.0
			var pz: float = -8.0 - float(row) * 6.4
			_light_panel(Vector3(px, y - 0.16, pz), Vector2(4.4, 1.0))


func _light_panel(pos: Vector3, size: Vector2) -> void:
	_box("PanelHousing", Vector3(size.x + 0.2, 0.14, size.y + 0.2), pos, _mat["steel_dark"])
	var mat: MeshInstance3D = _box("PanelLit", Vector3(size.x, 0.05, size.y),
			pos + Vector3(0, -0.09, 0), _mat["lamp"])
	mat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# --------------------------------------------------------------------------- #
# Backstop wall: steel door modules, hazard base, signage
# --------------------------------------------------------------------------- #
func _build_backstop() -> void:
	var wall_face: float = BACK_Z + 0.30

	# Header beam across the whole wall.
	_box("BackstopHeader", Vector3(43.0, 0.5, 0.42), Vector3(0, 5.2, wall_face), _mat["steel"])
	_box("BackstopHeaderAccent", Vector3(43.0, 0.07, 0.44), Vector3(0, 4.92, wall_face), _mat["yellow"])

	for i: int in range(5):
		var cx: float = -16.0 + float(i) * 8.0
		# Door leaf with a slight stand-off so the modules read as separate panels.
		_solid("Door_%02d" % i, Vector3(7.4, 4.5, 0.16),
				Vector3(cx, 2.25, wall_face), _mat["steel_paint"])
		# Vertical ribs and a horizontal seam.
		for r: int in range(4):
			_box("DoorRib_%02d_%d" % [i, r], Vector3(0.07, 4.2, 0.06),
					Vector3(cx - 2.7 + float(r) * 1.8, 2.25, wall_face + 0.11), _mat["steel"])
		_box("DoorSeam_%02d" % i, Vector3(7.3, 0.05, 0.05),
				Vector3(cx, 2.9, wall_face + 0.11), _mat["steel"])
		# Hazard base and a stencilled bay number.
		_box("DoorHazard_%02d" % i, Vector3(7.4, 0.34, 0.04),
				Vector3(cx, 0.2, wall_face + 0.11), _mat["hazard"])
		_stencil("%02d" % (i + 1), Vector3(cx - 2.5, 3.4, wall_face + 0.13), 0.9, 0.55, false)
		# Small notice plate.
		_box("DoorPlate_%02d" % i, Vector3(0.62, 0.32, 0.03),
				Vector3(cx + 2.5, 3.35, wall_face + 0.13), _mat["wall"])

	# Centre warning sign, large and legible from the firing line.
	var base: Vector3 = Vector3(0, 4.05, wall_face + 0.16)
	_box("BigWarnPlate", Vector3(7.4, 1.15, 0.04), base, _mat["red"])
	_box("BigWarnInner", Vector3(7.0, 0.86, 0.03), base + Vector3(0, 0, 0.03), _mat["wall"])
	_label("DANGER  •  LIVE FIRE RANGE", base + Vector3(0, 0.06, 0.06), 1.15,
			Color(0.58, 0.07, 0.05))
	_label("室内靶场  ·  严禁越线", base + Vector3(0, -0.30, 0.06), 0.62,
			Color(0.58, 0.07, 0.05))


# --------------------------------------------------------------------------- #
# Props: barrels, crates, gates, extinguishers, bollards
# --------------------------------------------------------------------------- #
func _build_props() -> void:
	var drum: Material = _flat(Color(0.11, 0.18, 0.13), 0.5, 0.55)
	var drum_rim: Material = _flat(Color(0.16, 0.24, 0.17), 0.6, 0.4)

	# Drum cluster in the right aisle.
	var drums: Array[Vector3] = [Vector3(18.4, 0, -6.2), Vector3(19.3, 0, -7.4),
			Vector3(18.2, 0, -8.0)]
	for i: int in range(drums.size()):
		_cyl("Drum_%d" % i, 0.32, 0.92, drums[i] + Vector3(0, 0.46, 0), drum)
		_cyl("DrumRim_%d" % i, 0.335, 0.05, drums[i] + Vector3(0, 0.9, 0), drum_rim)

	# Storage crates against the entry wall.
	_box("Crate_01", Vector3(1.4, 0.95, 0.9), Vector3(16.6, 0.475, 8.2), _mat["green_paint"])
	_box("Crate_02", Vector3(1.0, 0.7, 0.8), Vector3(15.4, 0.35, 8.6), _mat["steel_dark"])
	_box("Crate_03", Vector3(1.1, 0.75, 0.9), Vector3(16.5, 0.375, 9.4), _mat["green_paint"])
	_box("CrateLid_01", Vector3(1.46, 0.06, 0.96), Vector3(16.6, 0.98, 8.2), _mat["steel"])

	# Yellow-framed mesh gate in the left aisle (reference-style enclosure).
	var gz: float = -5.0
	_box("GateFrameL", Vector3(0.1, 2.1, 0.1), Vector3(-19.4, 1.05, gz - 1.6), _mat["yellow"])
	_box("GateFrameR", Vector3(0.1, 2.1, 0.1), Vector3(-19.4, 1.05, gz + 1.6), _mat["yellow"])
	_box("GateTop", Vector3(0.1, 0.1, 3.3), Vector3(-19.4, 2.1, gz), _mat["yellow"])
	_box("GateMid", Vector3(0.1, 0.08, 3.3), Vector3(-19.4, 1.1, gz), _mat["yellow"])
	var gate_mesh: MeshInstance3D = _box("GateMesh", Vector3(0.012, 1.95, 3.2),
			Vector3(-19.4, 1.05, gz), _mat["chain"])
	gate_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Fire points: extinguisher against a pilaster + a wall-mounted hose reel.
	_cyl("Extinguisher", 0.10, 0.62, Vector3(-20.6, 0.55, 4.6), _mat["red"])
	_cyl("HoseReel", 0.34, 0.22, Vector3(WALL_INNER - 0.45, 1.55, 5.6),
			_flat(Color(0.62, 0.10, 0.08), 0.4, 0.5), Vector3(0, 0, 90))

	# Yellow bollards guiding the walkway at the apron edge.
	for i: int in range(4):
		var bx: float = -13.5 + float(i) * 9.0
		_cyl("Bollard_%d" % i, 0.09, 0.95, Vector3(bx, 0.475, 9.0), _mat["yellow"])
		_cyl("BollardCap_%d" % i, 0.095, 0.06, Vector3(bx, 0.96, 9.0), _mat["steel_dark"])


# --------------------------------------------------------------------------- #
# Lighting — ceiling array, warm fill, target spots, reflection probe
# --------------------------------------------------------------------------- #
func _build_lighting() -> void:
	var probe: ReflectionProbe = ReflectionProbe.new()
	probe.name = "RoomReflectionProbe"
	probe.position = Vector3(0, 3.0, -14.0)
	probe.size = Vector3(HALF_W * 2.0, ROOM_H, 58.0)
	probe.intensity = 0.75
	probe.set("update_mode", 1)
	add_child(probe)

	# Downlights under the apron grid, a little warmer than the strip panels.
	for row: int in range(2):
		for col: int in range(2):
			var px: float = -7.0 + float(col) * 14.0
			var pz: float = 4.8 - float(row) * 6.4
			var lamp: OmniLight3D = OmniLight3D.new()
			lamp.name = "ApronLight_%d_%d" % [row, col]
			lamp.position = Vector3(px, ROOM_H - 0.45, pz)
			lamp.light_color = Color(0.92, 0.95, 1.0)
			lamp.light_energy = 4.6
			lamp.omni_range = 21.0
			lamp.set("light_volumetric_fog_energy", 0.45)
			lamp.shadow_enabled = false
			add_child(lamp)

	# Downrange strips, staggered so the long lanes keep a light gradient.
	for i: int in range(4):
		var pz: float = -10.0 - float(i) * 8.0
		for col: int in range(2):
			var px: float = -7.5 + float(col) * 15.0
			var lamp: OmniLight3D = OmniLight3D.new()
			lamp.name = "LaneLight_%d_%d" % [i, col]
			lamp.position = Vector3(px, ROOM_H - 0.8, pz)
			lamp.light_color = Color(0.88, 0.93, 1.0)
			lamp.light_energy = 9.0
			lamp.omni_range = 22.0
			lamp.set("light_volumetric_fog_energy", 0.4)
			lamp.shadow_enabled = false
			add_child(lamp)

	# Warm fill at the apron keeps the entry from reading blue against the glass.
	var warm: OmniLight3D = OmniLight3D.new()
	warm.name = "WarmFill"
	warm.position = Vector3(0, 3.4, 5.0)
	warm.light_color = Color(1.0, 0.84, 0.66)
	warm.light_energy = 1.2
	warm.omni_range = 15.0
	warm.shadow_enabled = false
	add_child(warm)

	# Two shadow-casting spots make the downrange targets read as objects.
	var spots: Array[Vector3] = [Vector3(-6, 6.1, -18), Vector3(6, 6.1, -30)]
	for i: int in range(spots.size()):
		var spot: SpotLight3D = SpotLight3D.new()
		spot.name = "TargetSpot_%02d" % i
		spot.position = spots[i]
		spot.light_color = Color(1.0, 0.96, 0.90)
		spot.light_energy = 16.0
		spot.spot_range = 30.0
		spot.spot_angle = deg_to_rad(30.0)
		spot.spot_angle_attenuation = 0.4
		spot.shadow_enabled = true
		spot.set("light_volumetric_fog_energy", 1.2)
		add_child(spot)
		spot.look_at(Vector3(spots[i].x, 1.4, spots[i].z - 3.0), Vector3.UP)

	# Wall washers on the bullet trap keep the end wall legible at 40 m.
	for i: int in range(2):
		var wash: OmniLight3D = OmniLight3D.new()
		wash.name = "BackstopWash_%02d" % i
		wash.position = Vector3(-9.0 + float(i) * 18.0, 4.6, BACK_Z + 3.4)
		wash.light_color = Color(0.96, 0.96, 1.0)
		wash.light_energy = 6.0
		wash.omni_range = 13.0
		wash.shadow_enabled = false
		add_child(wash)

	# Soft glow behind the control-room glass so the panes read backlit.
	var control_light: OmniLight3D = OmniLight3D.new()
	control_light.name = "ControlRoomLight"
	control_light.position = Vector3(-15.3, 2.0, 10.6)
	control_light.light_color = Color(1.0, 0.92, 0.80)
	control_light.light_energy = 1.5
	control_light.omni_range = 6.0
	control_light.shadow_enabled = false
	add_child(control_light)


# --------------------------------------------------------------------------- #
# Build helpers
# --------------------------------------------------------------------------- #
func _box(name: String, size: Vector3, pos: Vector3, mat: Material,
		parent: Node = null) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.position = pos
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	(parent if parent != null else self).add_child(mesh)
	return mesh


func _solid(name: String, size: Vector3, pos: Vector3, mat: Material) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = name
	body.position = pos
	body.collision_layer = 2
	body.collision_mask = 0
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	body.add_child(mesh)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	add_child(body)
	return body


func _cyl(name: String, radius: float, height: float, pos: Vector3, mat: Material,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.position = pos
	mesh.rotation_degrees = rot_deg
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = height
	cyl.radial_segments = 16
	mesh.mesh = cyl
	mesh.material_override = mat
	add_child(mesh)
	return mesh


## Painted / stencilled text. `flat` lays it on the floor (readable from +Z).
func _stencil(text: String, pos: Vector3, size: float, brightness: float,
		flat: bool) -> Label3D:
	var label: Label3D = Label3D.new()
	label.name = "Stencil"
	label.text = text
	label.position = pos
	label.font = UITheme.font_bold()
	label.font_size = 96
	label.pixel_size = 0.005 * size
	label.modulate = Color(brightness, brightness * 0.92, brightness * 0.55)
	label.shaded = true
	label.outline_size = 0
	label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	if flat:
		label.rotation_degrees = Vector3(-90, 0, 0)
	add_child(label)
	return label


func _label(text: String, pos: Vector3, size: float, color: Color) -> Label3D:
	var label: Label3D = Label3D.new()
	label.name = "SignText"
	label.text = text
	label.position = pos
	label.font = UITheme.font_bold()
	label.font_size = 96
	label.pixel_size = 0.005 * size
	label.modulate = color
	label.shaded = true
	label.outline_size = 0
	label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	add_child(label)
	return label
