## Procedural raid layout: a connected set of grid rooms joined by real
## doorways, each dressed by a RoomProps kit.
##
## Self-contained and instancable: call build(seed) once, then read the marker
## positions. Geometry is BoxMesh + StaticBody3D on collision layer 2, so the
## player is blocked, bullets impact walls and props, and the hand-built
## navmesh is cut around every solid prop.
class_name RoomGenerator
extends Node3D

const CELL: float = 12.0
## 4x4 grid, 9 carved rooms: enough room for dead ends, loops and a genuine
## route choice. 3x3/5 rooms was a straight corridor most of the time.
const GRID: int = 4
const WALL_H: float = 4.2
const WALL_T: float = 0.3
const DOOR_W: float = 2.8
const DOOR_H: float = 2.4
const ROOM_COUNT: int = 9
## Navmesh resolution: sub-quads per room axis. Solid props cut whole sub-quads
## out, which is what stops hostiles pathing straight through a crate stack.
const SUBDIV: int = 6

## --- Cover ---------------------------------------------------------------- #
## How far a hostile stands from the prop it is using. Enough for the capsule
## (0.35 m) to clear the body, close enough that the prop still blocks a
## chest-high ray from most angles.
const COVER_GAP: float = 0.62
const COVER_Y: float = 0.02
## Props at or above this height hide a standing hostile entirely; lower ones
## hide it only while crouched, which is what the crouch pose is for.
const COVER_TALL: float = 1.50
## Sidestep distance past the prop edge used to clear a tall prop.
const COVER_PEEK_STEP: float = 0.85

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
]

## Accent per archetype. Doors, skirting and prop trim all read from this, so a
## room is identifiable by colour before you can see what is inside it.
const ACCENTS: Array[Color] = [
	Color(0.34, 0.80, 0.64),   # BAY
	Color(0.88, 0.64, 0.22),   # STORAGE
	Color(0.36, 0.64, 0.94),   # OFFICE
	Color(0.92, 0.38, 0.22),   # PLANT
]

## Container mix per archetype: columns follow Lootable.Kind
## (CRATE, AMMO_BOX, MED_CASE, TOOLBOX, WEAPON_CASE, SAFE, DUFFEL).
const KIND_MIX: Array = [
	[48, 24, 6, 12, 6, 4, 0],    # BAY     — crates and ammo, few luxuries
	[42, 16, 5, 22, 10, 5, 0],   # STORAGE — tools and gun cases
	[20, 6, 26, 9, 8, 3, 28],    # OFFICE  — duffels, med kits, paperwork
	[24, 26, 6, 34, 4, 6, 0],    # PLANT   — toolboxes and ammo
]

var spawn_pos: Vector3 = Vector3.ZERO
var enemy_pos: Vector3 = Vector3.ZERO
var loot_pos: Vector3 = Vector3.ZERO
var extract_pos: Vector3 = Vector3.ZERO
## Every room that hosts a hostile, farthest-from-spawn first.
var enemy_spawns: Array[Vector3] = []
## Upper bound on hostiles per raid. 9 rooms support one more than 5 did.
const ENEMY_LIMIT: int = 4
## Container slots: {"pos": Vector3, "tier": int, "kind": int, "yaw": float}.
var loot_spawns: Array[Dictionary] = []
## Cover spots the hostiles fight from: {"pos", "out", "peek", "top", "tall"}.
## [code]out[/code] points away from the prop, so "the player is behind the
## cover" is just dot(player - pos, out) < 0. [code]peek[/code] is the step a
## hostile takes to clear a full-height prop sideways and get a firing line.
var cover_spots: Array[Dictionary] = []
## Explicit walkable navmesh: sub-quads per room, minus solid props, sharing
## vertices so neighbouring polygons connect. Deterministic — no bake wait.
var nav_region: NavigationRegion3D

var _cells: Array[Vector2i] = []
var _start: Vector2i = Vector2i.ZERO
var _arch: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _props: RoomProps
## World-XZ footprints of every solid prop, used for navmesh cuts and for
## keeping spawns/containers from landing inside a machine block.
var _occupied: Array[Rect2] = []
## Footprints reserved by container slots. Kept apart from [_occupied] so a
## container does not "collide with itself" during placement checks, but still
## cuts the navmesh — a hostile should path around a crate, not into it.
var _slots: Array[Rect2] = []
## Every cover-capable solid reported by RoomProps, kept for the cover pass.
var _cover_solids: Array[Dictionary] = []

var _mat_floor: StandardMaterial3D
var _mat_wall: StandardMaterial3D
var _mat_dark: StandardMaterial3D
var _mat_band: StandardMaterial3D
var _mat_lamp: StandardMaterial3D
var _mat_skirt: Array[StandardMaterial3D] = []

var _flicker_lights: Array[OmniLight3D] = []
var _flicker_base: Array[float] = []
var _flicker_phase: Array[float] = []
var _flicker_t: float = 0.0


func _ready() -> void:
	# Flicker only runs once build() has filled the list; an empty list is a
	# cheap early-out, so this never costs anything before a raid exists.
	set_process(true)


func _process(delta: float) -> void:
	if _flicker_lights.is_empty():
		return
	_flicker_t += delta
	for i: int in _flicker_lights.size():
		var light: OmniLight3D = _flicker_lights[i]
		if not is_instance_valid(light):
			continue
		var phase: float = _flicker_phase[i]
		var wave: float = 0.5 + 0.5 * sin(_flicker_t * 7.0 + phase) \
				* sin(_flicker_t * 2.3 + phase * 1.7)
		var dip: float = 1.0 if wave > 0.16 else 0.3
		light.light_energy = _flicker_base[i] * (0.80 + 0.20 * wave) * dip


## Builds a fresh layout. Re-building clears the previous geometry first.
func build(seed_value: int) -> void:
	for child: Node in get_children():
		child.queue_free()
	_occupied.clear()
	_slots.clear()
	_cover_solids.clear()
	_flicker_lights.clear()
	_flicker_base.clear()
	_flicker_phase.clear()
	_rng.seed = seed_value if seed_value != 0 else randi()
	_make_materials()
	_carve_cells()
	_assign_archetypes()
	_build_shell()
	_build_room_floors()
	_build_props()
	_build_walls()
	_build_lights()
	_place_markers()
	# Cover runs after the markers: a container can land on a wall where a prop
	# face already offered a stand point, and a hostile must not be asked to
	# crouch inside a loot crate.
	_build_cover()
	_build_navmesh()


# --- Layout ---------------------------------------------------------------- #
## Depth-biased random walk: 62% of the time the walk continues from the newest
## room (corridors, dead ends), otherwise it jumps back to an older room and
## branches. That mix is what turns a blob into routes.
func _carve_cells() -> void:
	_cells.clear()
	_start = Vector2i(_rng.randi_range(0, GRID - 1), _rng.randi_range(0, GRID - 1))
	_cells.append(_start)
	var guard: int = 0
	while _cells.size() < ROOM_COUNT and guard < 400:
		guard += 1
		var from: Vector2i = _cells[_cells.size() - 1] if _rng.randf() < 0.62 \
				else _cells[_rng.randi_range(0, _cells.size() - 1)]
		var open: Array[Vector2i] = []
		for d: Vector2i in DIRS:
			var n: Vector2i = from + d
			if n.x < 0 or n.x >= GRID or n.y < 0 or n.y >= GRID:
				continue
			if not _cells.has(n):
				open.append(n)
		if open.is_empty():
			continue
		_cells.append(open[_rng.randi_range(0, open.size() - 1)])
	# A connected region always has a frontier until the grid is full, so this
	# guarantees ROOM_COUNT even if the walk painted itself into a corner.
	while _cells.size() < ROOM_COUNT:
		var added: bool = false
		for c: Vector2i in _cells.duplicate():
			for d: Vector2i in DIRS:
				var n: Vector2i = c + d
				if n.x < 0 or n.x >= GRID or n.y < 0 or n.y >= GRID:
					continue
				if _cells.has(n):
					continue
				_cells.append(n)
				added = true
				break
			if added:
				break
		if not added:
			break


## Spawn room is always the open BAY archetype so deployment never starts
## inside a partition; the rest are dealt from a shuffled pool that guarantees
## a spread of at least three room types per raid.
func _assign_archetypes() -> void:
	_arch.clear()
	var pool: Array[int] = [
		RoomProps.Arch.BAY, RoomProps.Arch.BAY,
		RoomProps.Arch.STORAGE, RoomProps.Arch.STORAGE, RoomProps.Arch.STORAGE,
		RoomProps.Arch.OFFICE, RoomProps.Arch.OFFICE,
		RoomProps.Arch.PLANT, RoomProps.Arch.PLANT, RoomProps.Arch.PLANT,
	]
	_shuffle(pool)
	_arch[_start] = RoomProps.Arch.BAY
	var i: int = 0
	for c: Vector2i in _cells:
		if c == _start:
			continue
		_arch[c] = pool[i % pool.size()]
		i += 1


func _cell_centre(c: Vector2i) -> Vector3:
	return Vector3((float(c.x) - float(GRID - 1) * 0.5) * CELL, 0.0,
			(float(c.y) - float(GRID - 1) * 0.5) * CELL)


## Grid cell containing a world point, or (-99,-99) when out of bounds.
func _cell_at(p: Vector3) -> Vector2i:
	var cx: int = int(round(p.x / CELL + float(GRID - 1) * 0.5))
	var cz: int = int(round(p.z / CELL + float(GRID - 1) * 0.5))
	if cx < 0 or cx >= GRID or cz < 0 or cz >= GRID:
		return Vector2i(-99, -99)
	return Vector2i(cx, cz)


func _shuffle(list: Array, rng: RandomNumberGenerator = _rng) -> void:
	for i: int in range(list.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var swap: Variant = list[i]
		list[i] = list[j]
		list[j] = swap


# --- Geometry -------------------------------------------------------------- #
func _make_materials() -> void:
	_mat_floor = _mat_textured(Color(0.30, 0.33, 0.31), 0.10, 0.78)
	_mat_wall = _mat_textured(Color(0.54, 0.56, 0.55), 0.0, 0.9)
	_mat_dark = _mat_textured(Color(0.14, 0.16, 0.17), 0.55, 0.55)
	_mat_band = _mat_textured(Color(0.22, 0.26, 0.26), 0.35, 0.6)
	_mat_lamp = _mat(Color(0.55, 0.60, 0.62), 0.0, 0.6)
	_mat_lamp.emission_enabled = true
	_mat_lamp.emission = Color(0.70, 0.78, 0.85)
	_mat_lamp.emission_energy_multiplier = 0.55
	_mat_skirt.clear()
	for accent: Color in ACCENTS:
		var m: StandardMaterial3D = _mat(accent.darkened(0.35), 0.0, 0.5)
		m.emission_enabled = true
		m.emission = accent
		m.emission_energy_multiplier = 0.5
		_mat_skirt.append(m)


func _mat(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	return m


## Structural surfaces get the procedural grain; light fixtures and accent
## strips stay clean so the neon reads as neon.
func _mat_textured(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = _mat(color, metallic, rough)
	RoomProps.apply_grain(m)
	return m


## Colliding box. [param yaw] rotates the body (and therefore its collider).
func _solid(name: String, size: Vector3, pos: Vector3, mat: Material,
		collide: bool = true, yaw: float = 0.0) -> MeshInstance3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = name
	body.position = pos
	body.rotation.y = yaw
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	(mesh.mesh as BoxMesh).size = size
	mesh.material_override = mat
	body.add_child(mesh)
	if collide:
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = size
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		body.collision_layer = 2
		body.collision_mask = 0
	add_child(body)
	return mesh


## Decorative box: no body at all. Pipes, beams, markings and debris all use
## this so the scene does not grow hundreds of StaticBody3D nodes.
func _deco(name: String, size: Vector3, pos: Vector3, mat: Material,
		yaw: float = 0.0) -> void:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.name = name
	mesh.mesh = BoxMesh.new()
	(mesh.mesh as BoxMesh).size = size
	mesh.material_override = mat
	mesh.position = pos
	mesh.rotation.y = yaw
	add_child(mesh)


func _build_shell() -> void:
	var span: float = float(GRID) * CELL
	_solid("Floor", Vector3(span, 0.4, span), Vector3(0, -0.2, 0), _mat_floor)
	_solid("Ceiling", Vector3(span, 0.3, span), Vector3(0, WALL_H + 0.15, 0), _mat_wall, false)
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.018, 0.022, 0.026)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.30, 0.34, 0.36)
	e.ambient_light_energy = 0.62
	e.tonemap_mode = Environment.TONE_MAPPER_AGX
	e.glow_enabled = true
	e.glow_intensity = 0.6
	e.glow_hdr_threshold = 1.0
	e.fog_enabled = true
	e.fog_light_color = Color(0.10, 0.13, 0.14)
	e.fog_density = 0.012
	env.environment = e
	add_child(env)


## One inlaid floor panel per room, tinted by archetype, plus a painted border.
func _build_room_floors() -> void:
	for c: Vector2i in _cells:
		var centre: Vector3 = _cell_centre(c)
		var arch: int = int(_arch[c])
		var panel: StandardMaterial3D = _mat(RoomProps.ARCH_FLOOR[arch], 0.08, 0.92)
		_deco("FloorPanel", Vector3(CELL - 0.7, 0.02, CELL - 0.7),
				centre + Vector3(0, 0.014, 0), panel)
		for sx: float in [-1.0, 1.0]:
			_deco("FloorEdge", Vector3(0.06, 0.02, CELL - 1.4),
					centre + Vector3(sx * (CELL * 0.5 - 1.3), 0.02, 0),
					_mat_band, 0.0)


func _build_props() -> void:
	_props = RoomProps.new()
	_props.name = "Props"
	add_child(_props)
	for c: Vector2i in _cells:
		var solid_dirs: Array[Vector2i] = []
		for d: Vector2i in DIRS:
			if not _cells.has(c + d):
				solid_dirs.append(d)
		var arch: int = int(_arch[c])
		var rects: Array[Rect2] = _props.build_room(_cell_centre(c), arch,
				ACCENTS[arch], _rng, solid_dirs)
		_occupied.append_array(rects)
		var room_centre: Vector3 = _cell_centre(c)
		for solid: Dictionary in _props.cover_solids():
			var tagged: Dictionary = solid.duplicate()
			tagged["room"] = room_centre
			_cover_solids.append(tagged)


## A shared wall is owned by exactly one of the two cells (lower coordinate),
## so door jambs and lintels are never built twice into the same plane.
func _owns_wall(a: Vector2i, b: Vector2i) -> bool:
	if a.x != b.x:
		return a.x < b.x
	return a.y < b.y


func _build_walls() -> void:
	var half: float = CELL * 0.5
	for c: Vector2i in _cells:
		var centre: Vector3 = _cell_centre(c)
		var arch: int = int(_arch[c])
		for d: Vector2i in DIRS:
			var neighbour: Vector2i = c + d
			var has_door: bool = _cells.has(neighbour)
			if has_door and not _owns_wall(c, neighbour):
				continue
			var along_x: bool = d.x != 0  # wall plane is YZ when neighbour is ±X
			var n: Vector3 = Vector3(float(d.x), 0.0, float(d.y))
			var t: Vector3 = Vector3(-n.z, 0.0, n.x)
			var wp: Vector3 = centre + n * half
			var tag: String = "%d_%d_%d_%d" % [c.x, c.y, d.x, d.y]
			if has_door:
				# Two jambs, a lintel and a metal frame. The lintel also blocks
				# the head-height sight line that made every doorway a sniper gap.
				var seg: float = (CELL - DOOR_W) * 0.5
				for side: float in [-1.0, 1.0]:
					var size: Vector3 = Vector3(WALL_T, WALL_H, seg) if along_x \
							else Vector3(seg, WALL_H, WALL_T)
					_solid("Wall_%s" % tag, size, wp + t * (side * (DOOR_W + seg) * 0.5),
							_mat_wall)
				var lintel: Vector3 = Vector3(WALL_T, WALL_H - DOOR_H, DOOR_W) if along_x \
						else Vector3(DOOR_W, WALL_H - DOOR_H, WALL_T)
				_solid("Lintel_%s" % tag, lintel,
						wp + Vector3(0, (DOOR_H + WALL_H) * 0.5, 0), _mat_wall)
				for side: float in [-1.0, 1.0]:
					var jamb: Vector3 = Vector3(0.16, DOOR_H, 0.22) if along_x \
							else Vector3(0.22, DOOR_H, 0.16)
					_deco("Jamb_%s" % tag, jamb,
							wp + t * (side * (DOOR_W * 0.5 + 0.1)) + Vector3(0, DOOR_H * 0.5, 0),
							_mat_dark)
				_deco("DoorGlow_%s" % tag,
						Vector3(0.05, 0.05, DOOR_W) if along_x else Vector3(DOOR_W, 0.05, 0.05),
						wp + Vector3(0, DOOR_H + 0.04, 0), _mat_skirt[arch])
				# Transom panel: a dark inset straight above the opening so the
				# 1.8m of wall over the door is not one blank slab.
				_deco("Transom_%s" % tag,
						Vector3(0.34, 0.46, DOOR_W - 0.4) if along_x else Vector3(DOOR_W - 0.4, 0.46, 0.34),
						wp + Vector3(0, DOOR_H + 0.42, 0), _mat_dark)
				_deco("TransomLip_%s" % tag,
						Vector3(0.36, 0.05, DOOR_W - 0.4) if along_x else Vector3(DOOR_W - 0.4, 0.05, 0.36),
						wp + Vector3(0, DOOR_H + 0.67, 0), _mat_band)
			else:
				var size: Vector3 = Vector3(WALL_T, WALL_H, CELL) if along_x \
						else Vector3(CELL, WALL_H, WALL_T)
				_solid("Wall_%s" % tag, size, wp, _mat_wall)
				# A dark service band at chest height breaks up the flat slab
				# and gives the eye a scale reference.
				_deco("Band_%s" % tag,
						Vector3(0.06, 0.22, CELL - 0.2) if along_x else Vector3(CELL - 0.2, 0.22, 0.06),
						wp + Vector3(-float(d.x) * 0.16, 1.15, -float(d.y) * 0.16), _mat_band)
		# Green (accent) skirting: four thin strips hugging the walls.
		for sx: float in [-1.0, 1.0]:
			_deco("SkirtX_%d_%d_%d" % [c.x, c.y, int(sx)], Vector3(0.1, 0.08, CELL - 0.2),
					centre + Vector3(sx * (half - 0.1), 0.06, 0), _mat_skirt[arch])
			_deco("SkirtZ_%d_%d_%d" % [c.x, c.y, int(sx)], Vector3(CELL - 0.2, 0.08, 0.1),
					centre + Vector3(0, 0.06, sx * (half - 0.1)), _mat_skirt[arch])


func _build_lights() -> void:
	# Three rooms per raid get a failing fluorescent tube. Enough to make the
	# lighting feel alive, few enough that nothing strobes in your face.
	var flickering: Array[Vector2i] = _cells.duplicate()
	_shuffle(flickering)
	var flicker_set: Array[Vector2i] = []
	for i: int in mini(3, flickering.size()):
		flicker_set.append(flickering[i])
	for c: Vector2i in _cells:
		var centre: Vector3 = _cell_centre(c)
		var arch: int = int(_arch[c])
		_deco("Lamp_%d_%d" % [c.x, c.y], Vector3(2.4, 0.06, 0.5),
				centre + Vector3(0, WALL_H - 0.25, -CELL * 0.18), _mat_lamp)
		_deco("LampHousing_%d_%d" % [c.x, c.y], Vector3(2.6, 0.14, 0.7),
				centre + Vector3(0, WALL_H - 0.16, -CELL * 0.18), _mat_dark)
		var lamp: OmniLight3D = OmniLight3D.new()
		lamp.position = centre + Vector3(0, WALL_H - 0.6, -CELL * 0.1)
		lamp.light_color = RoomProps.ARCH_LAMP[arch]
		lamp.light_energy = 5.2
		lamp.omni_range = 16.0
		lamp.shadow_enabled = false
		add_child(lamp)
		# Wall-wash: a second, dimmer source near one wall so the far side of
		# the room is readable instead of falling off into black. Without it
		# every prop across the room reads as a silhouette.
		var wash: OmniLight3D = OmniLight3D.new()
		var d: Vector2i = DIRS[_rng.randi_range(0, DIRS.size() - 1)]
		wash.position = centre + Vector3(float(d.x) * 4.2, 2.5, float(d.y) * 4.2)
		wash.light_color = RoomProps.ARCH_LAMP[arch]
		wash.light_energy = 2.6
		wash.omni_range = 8.5
		wash.shadow_enabled = false
		add_child(wash)
		if flicker_set.has(c):
			_flicker_lights.append(lamp)
			_flicker_base.append(5.2)
			_flicker_phase.append(_rng.randf_range(0.0, TAU))


# --- Markers --------------------------------------------------------------- #
## Distance to the nearest solid prop. Wall-hugging containers need this on its
## own: measuring against the room edge would reject every wall slot.
func _prop_clearance(p: Vector3) -> float:
	var best: float = 99.0
	for r: Rect2 in _occupied:
		var dx: float = maxf(maxf(r.position.x - p.x, 0.0), p.x - (r.position.x + r.size.x))
		var dz: float = maxf(maxf(r.position.y - p.z, 0.0), p.z - (r.position.y + r.size.y))
		best = minf(best, sqrt(dx * dx + dz * dz))
	return best


## Free space in every direction: props AND the room edge. Used for spawns and
## hostiles, which must not be wedged into a corner.
func _clearance(p: Vector3) -> float:
	var best: float = _prop_clearance(p)
	var cell: Vector2i = _cell_at(p)
	if cell.x != -99:
		var centre: Vector3 = _cell_centre(cell)
		best = minf(best, CELL * 0.5 - maxf(absf(p.x - centre.x), absf(p.z - centre.z)))
	return best


## Samples the room for a spot with at least [param radius] of free space.
## Falls back to the best sample found, so this never returns null.
func _free_point(cell: Vector2i, rng: RandomNumberGenerator, radius: float) -> Vector3:
	var centre: Vector3 = _cell_centre(cell)
	var best: Vector3 = centre
	var best_score: float = -1.0
	for i: int in 32:
		var p: Vector3 = centre + Vector3(rng.randf_range(-4.2, 4.2), 0.0,
				rng.randf_range(-4.2, 4.2))
		var score: float = _clearance(p)
		if score > best_score:
			best_score = score
			best = p
		if score >= radius:
			break
	return best + Vector3(0, 0.05, 0)


func _place_markers() -> void:
	var dist_from_start: Dictionary = {}
	for c: Vector2i in _cells:
		dist_from_start[c] = absi(c.x - _start.x) + absi(c.y - _start.y)

	var far: Vector2i = _start
	var best: int = -1
	for c: Vector2i in _cells:
		if int(dist_from_start[c]) > best:
			best = int(dist_from_start[c])
			far = c

	spawn_pos = _free_point(_start, _rng, 1.8)
	extract_pos = _free_point(far, _rng, 2.4)

	# Garrison: deepest rooms first, one hostile each, capped. Adjacent rooms
	# are only used once the deep ones run out.
	var ranked: Array[Vector2i] = []
	for c: Vector2i in _cells:
		if c != _start:
			ranked.append(c)
	# Distance first, then a fixed grid order. A comparator that calls randf()
	# is not a valid ordering and can make the sort itself non-deterministic.
	ranked.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da: int = int(dist_from_start[a])
		var db: int = int(dist_from_start[b])
		if da == db:
			return a.x * GRID + a.y < b.x * GRID + b.y
		return da > db)
	var ordered: Array[Vector2i] = []
	for c: Vector2i in ranked:
		if int(dist_from_start[c]) >= 2:
			ordered.append(c)
	for c: Vector2i in ranked:
		if int(dist_from_start[c]) < 2:
			ordered.append(c)

	enemy_spawns.clear()
	var garrison: int = mini(ordered.size(), ENEMY_LIMIT)
	for i: int in garrison:
		var c: Vector2i = ordered[i]
		# Sampled within +-4.2 of the room centre, so the point is already well
		# clear of the doorways in the walls. Never lerp it afterwards: a blind
		# nudge toward the centre can push a hostile inside a machine block.
		enemy_spawns.append(_free_point(c, _rng, 1.2))
	if enemy_spawns.is_empty():
		enemy_spawns.append(_free_point(far, _rng, 1.0))
	enemy_pos = enemy_spawns[0]

	# Containers: one per non-spawn room, sometimes two in deep rooms, and an
	# extra in the extraction room. Placement is wall-hugging, never the centre.
	loot_spawns.clear()
	var deep: Array[Vector2i] = []
	for c: Vector2i in ranked:
		deep.append(c)
	for c: Vector2i in deep:
		var tier: int = clampi(int(dist_from_start[c]), 0, 3)
		var count: int = 1
		if tier >= 2 and _rng.randf() < 0.45:
			count += 1
		if c == far:
			count += 1
		var slots: Array[Dictionary] = _wall_slots(c, count)
		for slot: Dictionary in slots:
			slot["tier"] = tier
			slot["kind"] = _pick_kind(int(_arch[c]), tier)
			loot_spawns.append(slot)
	if loot_spawns.is_empty():
		loot_spawns.append({"pos": _free_point(far, _rng, 1.2), "tier": 1,
				"kind": Lootable.Kind.CRATE, "yaw": 0.0})
	loot_pos = loot_spawns[0]["pos"]


## Wall-hugging container slots. Only walls with no room behind them are used,
## so a container never blocks a doorway; the slot faces into the room.
func _wall_slots(cell: Vector2i, count: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var solid: Array[Vector2i] = []
	for d: Vector2i in DIRS:
		if not _cells.has(cell + d):
			solid.append(d)
	_shuffle(solid)
	var centre: Vector3 = _cell_centre(cell)
	for d: Vector2i in solid:
		if out.size() >= count:
			break
		var n: Vector3 = Vector3(float(d.x), 0.0, float(d.y))
		var t: Vector3 = Vector3(-n.z, 0.0, n.x)
		var base: Vector3 = centre + n * (CELL * 0.5 - 0.62)
		var offsets: Array[float] = [-3.4, -1.9, -0.4, 1.1, 2.6, 3.6]
		_shuffle(offsets)
		for o: float in offsets:
			if out.size() >= count:
				break
			var p: Vector3 = base + t * o
			if _prop_clearance(p) < 0.85:
				continue
			out.append({"pos": p + Vector3(0, 0.02, 0), "yaw": atan2(-n.x, -n.z)})
			# Reserve the body so a second slot on the same wall keeps its
			# distance, and so the navmesh leaves room to walk past it.
			_slots.append(Rect2(p.x - 0.72, p.z - 0.72, 1.44, 1.44))
	return out


## Rolls a container kind from the archetype mix, gated by depth: weapon cases
## appear from tier 1, safes from tier 2. Everything else is free game.
func _pick_kind(arch: int, tier: int) -> int:
	var weights: Array[int] = []
	weights.assign(KIND_MIX[clampi(arch, 0, KIND_MIX.size() - 1)])
	if tier < 1:
		weights[Lootable.Kind.WEAPON_CASE] = 0
	if tier < 2:
		weights[Lootable.Kind.SAFE] = 0
	var total: int = 0
	for w: int in weights:
		total += w
	if total <= 0:
		return Lootable.Kind.CRATE
	var roll: int = _rng.randi_range(1, total)
	for i: int in weights.size():
		roll -= weights[i]
		if roll <= 0:
			return i
	return Lootable.Kind.CRATE


# --- Cover ---------------------------------------------------------------- #
## Turns every solid prop into up to four "stand here and the prop is between
## you and the far side" spots. The AI scores these at runtime; the generator
## only guarantees they are legally standable (off the navmesh cuts, one body
## width from the prop, inside the room) and that a full-height prop has a
## sidestep the hostile can actually use to get a firing line.
func _build_cover() -> void:
	cover_spots.clear()
	for solid: Dictionary in _cover_solids:
		var rect: Rect2 = solid["rect"]
		var top: float = float(solid["top"])
		# Below 1.2 m the crouched silhouette still shows over the top, so the
		# prop would only get a hostile shot while it hid behind it.
		if top < 1.20:
			continue
		var centre: Vector3 = solid["centre"]
		var room: Vector3 = solid["room"]
		var hx: float = rect.size.x * 0.5
		var hz: float = rect.size.y * 0.5
		var faces: Array[Dictionary] = [
			{"out": Vector3(1, 0, 0), "off": Vector3(hx + COVER_GAP, 0, 0),
				"tan": Vector3(0, 0, 1), "edge": hz},
			{"out": Vector3(-1, 0, 0), "off": Vector3(-(hx + COVER_GAP), 0, 0),
				"tan": Vector3(0, 0, 1), "edge": hz},
			{"out": Vector3(0, 0, 1), "off": Vector3(0, 0, hz + COVER_GAP),
				"tan": Vector3(1, 0, 0), "edge": hx},
			{"out": Vector3(0, 0, -1), "off": Vector3(0, 0, -(hz + COVER_GAP)),
				"tan": Vector3(1, 0, 0), "edge": hx},
		]
		for face: Dictionary in faces:
			var pos: Vector3 = centre + (face["off"] as Vector3)
			pos.y = COVER_Y
			if not _cover_standable(pos):
				continue
			# The prop has to sit *between* the hostile and the player. A shelf
			# pushed against a wall can never do that: its far side is the wall,
			# so the "cover" would be a hostile crouching in the open facing a
			# prop it cannot see past. Require a real approach lane on the far
			# side, still inside the same room.
			var out_dir: Vector3 = face["out"]
			var front: Vector3 = pos - out_dir * 2.2
			if absf(front.x - room.x) > CELL * 0.5 - 1.0 \
					or absf(front.z - room.z) > CELL * 0.5 - 1.0:
				continue
			if _blocked_at(front.x, front.z):
				continue
			var tall: bool = top >= COVER_TALL
			var peek: Vector3 = Vector3.ZERO
			if tall:
				# A tall prop hides the whole body, so the hostile must step
				# past its edge. Both directions are tried; if neither is
				# clear the spot is useless and gets dropped.
				var tan: Vector3 = face["tan"]
				var reach: float = float(face["edge"]) + COVER_PEEK_STEP
				var left: Vector3 = pos + tan * reach
				var right: Vector3 = pos - tan * reach
				if _cover_standable(left):
					peek = left - pos
				elif _cover_standable(right):
					peek = right - pos
				else:
					continue
			cover_spots.append({
				"pos": pos,
				"out": face["out"],
				"peek": peek,
				"top": top,
				"tall": tall,
			})


func _cover_standable(p: Vector3) -> bool:
	if _clearance(p) < COVER_GAP * 0.85:
		return false
	# Props (with clearance) and containers both block: a spot inside a loot
	# crate is not a spot.
	return not _blocked_at(p.x, p.z)


# --- Navigation ------------------------------------------------------------ #
func _build_navmesh() -> void:
	nav_region = NavigationRegion3D.new()
	nav_region.name = "NavRegion"
	add_child(nav_region)

	var mesh: NavigationMesh = NavigationMesh.new()
	mesh.cell_size = 0.25
	mesh.agent_radius = 0.38
	mesh.agent_height = 1.8
	var verts: Array[Vector3] = []
	var polys: Array[PackedInt32Array] = []
	var cache: Dictionary = {}
	var step: float = CELL / float(SUBDIV)
	var y: float = 0.06

	# Room interiors are tiled into sub-quads; any sub-quad whose centre sits
	# inside a solid prop's footprint is dropped. Vertices are interned by
	# coordinate so neighbouring polygons share indices and connect.
	for c: Vector2i in _cells:
		var centre: Vector3 = _cell_centre(c)
		var x0: float = centre.x - CELL * 0.5
		var z0: float = centre.z - CELL * 0.5
		for ix: int in SUBDIV:
			for iz: int in SUBDIV:
				var cx: float = x0 + (float(ix) + 0.5) * step
				var cz: float = z0 + (float(iz) + 0.5) * step
				if _blocked_at(cx, cz):
					continue
				var a: Vector3 = Vector3(cx - step * 0.5, y, cz - step * 0.5)
				var b: Vector3 = Vector3(cx + step * 0.5, y, cz - step * 0.5)
				var c2: Vector3 = Vector3(cx + step * 0.5, y, cz + step * 0.5)
				var d2: Vector3 = Vector3(cx - step * 0.5, y, cz + step * 0.5)
				polys.append(PackedInt32Array([
						_vertex_id(verts, cache, a), _vertex_id(verts, cache, b),
						_vertex_id(verts, cache, c2), _vertex_id(verts, cache, d2),
				]))

	var packed: PackedVector3Array = PackedVector3Array()
	for v: Vector3 in verts:
		packed.append(v)
	mesh.vertices = packed
	for p: PackedInt32Array in polys:
		mesh.add_polygon(p)
	nav_region.navigation_mesh = mesh


## True when a navmesh sample point is inside (or hugging) a solid prop or a
## container. Containers are physical bodies, so agents must go around them.
func _blocked_at(x: float, z: float) -> bool:
	var pad: float = 0.28
	for r: Rect2 in _occupied:
		if x > r.position.x - pad and x < r.position.x + r.size.x + pad \
				and z > r.position.y - pad and z < r.position.y + r.size.y + pad:
			return true
	for r: Rect2 in _slots:
		if x > r.position.x and x < r.position.x + r.size.x \
				and z > r.position.y and z < r.position.y + r.size.y:
			return true
	return false


func _vertex_id(verts: Array[Vector3], cache: Dictionary, v: Vector3) -> int:
	if cache.has(v):
		return int(cache[v])
	var id: int = verts.size()
	verts.append(v)
	cache[v] = id
	return id
