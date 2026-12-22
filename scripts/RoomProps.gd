## Set dressing for one raid room. Owns the furniture kit for each archetype
## and reports the XZ rectangles it blocked, so the generator can cut them out
## of the navmesh and keep spawns/containers clear of them.
##
## Composition boundary: RoomGenerator owns the layout (cells, walls, doors);
## this node owns what stands inside a room and never reaches back into its
## parent. One instance is reused for every room of a raid.
class_name RoomProps
extends Node3D

## Room archetypes. Order is stable — the layout dictionary saves these ints.
enum Arch { BAY, STORAGE, OFFICE, PLANT }

const ARCH_NAMES: Array[String] = ["bay", "storage", "office", "plant"]
## Floor tint per archetype. Rooms read apart at a glance without any HUD label.
const ARCH_FLOOR: Array[Color] = [
	Color(0.395, 0.430, 0.425),
	Color(0.440, 0.408, 0.340),
	Color(0.360, 0.398, 0.445),
	Color(0.425, 0.372, 0.358),
]
## Lamp colour per archetype; the generator's light pass reads this table.
const ARCH_LAMP: Array[Color] = [
	Color(0.62, 0.74, 0.72),
	Color(0.86, 0.72, 0.48),
	Color(0.62, 0.72, 0.94),
	Color(0.94, 0.58, 0.42),
]

const CELL: float = 12.0
const WALL_H: float = 4.2

## Blocked footprints in world XZ, refreshed on every build_room() call.
var _rects: Array[Rect2] = []
## Subset of the solids tall and broad enough to fight from behind. Reported
## alongside the raw footprints so the generator can turn them into cover
## spots for the hostile AI — see RoomGenerator._build_cover().
var _solids: Array[Dictionary] = []
var _mat: Dictionary = {}
## Material sets are per accent colour and reused across rooms.
var _palettes: Dictionary = {}


## Builds the kit for one room and returns the footprints it occupied.
## [param solid_dirs] are the wall normals with no neighbour room behind them —
## the only surfaces tall furniture may back onto.
func build_room(centre: Vector3, arch: int, accent: Color,
		rng: RandomNumberGenerator, solid_dirs: Array[Vector2i]) -> Array[Rect2]:
	_rects.clear()
	_solids.clear()
	_mat = _palette(accent)
	_floor_marks(centre)
	_wall_dressing(centre, rng, solid_dirs)
	match arch:
		Arch.STORAGE:
			_storage(centre, rng, solid_dirs)
		Arch.OFFICE:
			_office(centre, rng, solid_dirs)
		Arch.PLANT:
			_plant(centre, rng, solid_dirs)
		_:
			_bay(centre, rng, solid_dirs)
	_cover_kit(centre, rng)
	_island(centre, rng)
	_ceiling_service(centre, rng)
	_debris(centre, rng)
	return _rects.duplicate()


## A waist-high crate pair, one per room, plus a full-height crate stack in
## most rooms. This is the cover kit: the shelves and machines all stand against
## walls, and a prop against a wall can never sit between a hostile and the
## player, so without free-standing stacks the AI has almost nothing to use.
## The low pair gives a crouching firing line, the tall stack gives cover to
## sidestep out of — the two halves of the cover behaviour.
func _cover_kit(c: Vector3, rng: RandomNumberGenerator) -> void:
	# A ring in the mid band: the archetype kits own the corners and the walls,
	# so anything between the centre and the wall line is usually free.
	var spots: Array[Vector3] = []
	var phase: float = rng.randf_range(0.0, TAU)
	for i: int in 12:
		var ang: float = phase + TAU * float(i) / 12.0
		var rad: float = rng.randf_range(2.6, 3.9)
		spots.append(c + Vector3(cos(ang) * rad, 0.0, sin(ang) * rad))
	# Best-effort rather than thresholded: the room is dressed by the archetype
	# kit already, and demanding a fixed clearance left rooms with no cover at
	# all. Pick the most open ring position instead.
	var best: Vector3 = spots[0]
	var best_d: float = -1.0
	for p: Vector3 in spots:
		var d: float = _prop_gap(p)
		if d > best_d:
			best_d = d
			best = p
	if best_d < 0.75:
		return
	_low_stack(best, rng)

	# Always try for the tall stack as well: both cover types have to exist in
	# the room the fight actually happens in, not just somewhere on the map.
	var best2: Vector3 = best
	var best2_d: float = -1.0
	for p: Vector3 in spots:
		if p.distance_to(best) < 2.4:
			continue
		var d: float = _prop_gap(p)
		if d > best2_d:
			best2_d = d
			best2 = p
	if best2_d >= 0.9:
		_tall_stack(best2, rng)


func _low_stack(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var w: float = rng.randf_range(1.10, 1.30)
	var h: float = rng.randf_range(0.68, 0.74)
	for layer: int in 2:
		var s: float = w * (1.0 - 0.07 * float(layer))
		var bp: Vector3 = pos + Vector3(rng.randf_range(-0.05, 0.05),
				h * 0.5 + float(layer) * h, rng.randf_range(-0.05, 0.05))
		_solid_box(Vector3(s, h, s), bp, _mat["crate"])
		_box(Vector3(s + 0.02, 0.06, s + 0.02), bp + Vector3(0, h * 0.28, 0),
				_mat["dark"])


func _tall_stack(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var w: float = rng.randf_range(1.05, 1.20)
	var h: float = rng.randf_range(0.72, 0.80)
	for layer: int in 3:
		var s: float = w * (1.0 - 0.07 * float(layer))
		var bp: Vector3 = pos + Vector3(rng.randf_range(-0.06, 0.06),
				h * 0.5 + float(layer) * h, rng.randf_range(-0.06, 0.06))
		_solid_box(Vector3(s, h, s), bp, _mat["crate"] if layer < 2 else _mat["wrap"])
		_box(Vector3(s + 0.02, 0.06, s + 0.02), bp + Vector3(0, h * 0.28, 0),
				_mat["dark"])


## Distance check against everything solid placed so far in this room.
func _spot_clear(p: Vector3, radius: float) -> bool:
	return _prop_gap(p) >= radius


## Empty gap around a point, measured to the nearest solid footprint.
func _prop_gap(p: Vector3) -> float:
	var best: float = 99.0
	for r: Rect2 in _rects:
		var dx: float = maxf(maxf(r.position.x - p.x, 0.0), p.x - (r.position.x + r.size.x))
		var dz: float = maxf(maxf(r.position.y - p.z, 0.0), p.z - (r.position.y + r.size.y))
		best = minf(best, sqrt(dx * dx + dz * dz))
	return best


## A free-standing island in the middle band of the room. Rooms dressed only
## along the walls read as empty from a doorway; one low island in roughly half
## the rooms gives the eye something mid-ground and the fight a pivot point.
func _island(c: Vector3, rng: RandomNumberGenerator) -> void:
	if rng.randf() < 0.45:
		return
	var ang: float = rng.randf_range(0.0, TAU)
	var rad: float = rng.randf_range(1.7, 2.8)
	var pos: Vector3 = c + Vector3(cos(ang) * rad, c.y, sin(ang) * rad)
	# The cover kit may already own this ring; two props in the same square
	# metre is how you get crates growing out of crates.
	if not _spot_clear(pos, 0.9):
		return
	match rng.randi_range(0, 2):
		0:
			_crate_stack(pos, rng)
		1:
			_solid_box(Vector3(1.2, 0.72, 1.1), pos + Vector3(0, 0.36, 0), _mat["wrap"])
			_box(Vector3(1.24, 0.06, 1.14), pos + Vector3(0, 0.55, 0), _mat["accent"])
		_:
			_barrel(pos)
			if rng.randf() < 0.5:
				_barrel(pos + Vector3(0.72, 0, rng.randf_range(-0.3, 0.3)))


## Every archetype gets the same two treatment passes: a service panel + vent
## on up to two solid walls, and overhead clutter. Uniform dressing is what
## makes nine procedurally different rooms feel like one facility.
func _wall_dressing(c: Vector3, rng: RandomNumberGenerator,
		solid_dirs: Array[Vector2i]) -> void:
	var dirs: Array[Vector2i] = solid_dirs.duplicate()
	_wall_shuffle(dirs, rng)
	for i: int in mini(2, dirs.size()):
		_wall_panels(c, dirs[i], rng)


func _wall_shuffle(list: Array, rng: RandomNumberGenerator) -> void:
	for i: int in range(list.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var swap: Variant = list[i]
		list[i] = list[j]
		list[j] = swap


# --- Kits ------------------------------------------------------------------ #
## Open vehicle bay: load-bearing pillars, one jersey barrier, painted lanes.
## The most open archetype — good for the spawn room, which needs sight lines.
func _bay(c: Vector3, rng: RandomNumberGenerator, solid_dirs: Array[Vector2i]) -> void:
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			if sx > 0.0 and sz > 0.0 and rng.randf() < 0.4:
				continue
			_pillar(Vector3(c.x + sx * 3.5, c.y, c.z + sz * 3.5), 0.85)
	# Jersey barrier, always across the back third so the room has a firing
	# line instead of a flat floor.
	var bz: float = c.z - 3.5
	_solid_box(Vector3(2.5, 1.05, 0.52), Vector3(c.x, 0.525, bz), _mat["concrete"])
	_box(Vector3(2.5, 0.12, 0.64), Vector3(c.x, 1.11, bz), _mat["hazard"])
	for sx: float in [-1.0, 1.0]:
		_box(Vector3(0.1, 0.02, 8.0), Vector3(c.x + sx * 1.6, 0.03, c.z), _mat["accent"])
	if rng.randf() < 0.7:
		_crate_stack(Vector3(c.x + rng.randf_range(2.6, 3.4), c.y,
				c.z + rng.randf_range(-4.2, -3.2)), rng)
	if not solid_dirs.is_empty():
		_wall_conduit(c, solid_dirs[rng.randi_range(0, solid_dirs.size() - 1)], rng)


## Warehouse: a rack run against a solid wall, stacked crates, shrink-wrap
## pallets. Dense cover at the edges, open middle for rotations.
func _storage(c: Vector3, rng: RandomNumberGenerator, solid_dirs: Array[Vector2i]) -> void:
	if not solid_dirs.is_empty():
		var d: Vector2i = solid_dirs[rng.randi_range(0, solid_dirs.size() - 1)]
		var tangent: Vector3 = Vector3(-float(d.y), 0.0, float(d.x))
		var off: float = rng.randf_range(-1.4, 1.4)
		var pos: Vector3 = c + Vector3(float(d.x), 0.0, float(d.y)) * (CELL * 0.5 - 0.34)
		_shelf(pos + tangent * off, tangent, rng.randf_range(3.4, 4.6))
	var spots: Array[Vector2] = [Vector2(-3.2, 2.6), Vector2(3.2, -2.8), Vector2(-3.4, -3.0)]
	for i: int in rng.randi_range(2, 3):
		var s: Vector2 = spots[i]
		_crate_stack(Vector3(c.x + s.x, c.y, c.z + s.y), rng)
	_pallet(Vector3(c.x + rng.randf_range(-2.0, 2.0), c.y, c.z + rng.randf_range(-2.0, 2.0)), rng)
	if rng.randf() < 0.6:
		_barrel(Vector3(c.x + rng.randf_range(-4.2, -3.2), c.y, c.z + rng.randf_range(-1.2, 1.2)))


## Office: an L-shaped half partition with a walk-through gap, two desk
## islands, a filing wall. The most cover-dense archetype — tight corners and
## short sight lines, but never a sealed box.
func _office(c: Vector3, rng: RandomNumberGenerator, solid_dirs: Array[Vector2i]) -> void:
	# Vertical leg, split so there is a 1.2m pass-through at head height. A
	# continuous 2.4m slab just reads as a black wall from the doorway.
	for spec: Vector3 in [Vector3(-2.2, 1.05, -3.0), Vector3(-2.2, 1.05, -0.2)]:
		_solid_box(Vector3(0.22, 2.1, 1.6), Vector3(c.x, 0, c.z) + spec, _mat["partition"])
		_box(Vector3(0.3, 0.07, 1.6), Vector3(c.x, 0, c.z) + spec + Vector3(0, 1.09, 0),
				_mat["accent"])
	_solid_box(Vector3(2.2, 2.1, 0.22), Vector3(c.x - 1.1, 1.05, c.z + 0.6), _mat["partition"])
	_box(Vector3(2.2, 0.07, 0.3), Vector3(c.x - 1.1, 2.14, c.z + 0.6), _mat["accent"])
	for sz: float in [2.6, 0.9]:
		var dp: Vector3 = Vector3(c.x + 3.0, c.y, c.z + sz)
		_solid_box(Vector3(2.0, 0.74, 0.9), dp + Vector3(0, 0.37, 0), _mat["crate"])
		_box(Vector3(0.3, 0.05, 0.24), dp + Vector3(0, 0.77, -0.12), _mat["metal"])
		var monitor: MeshInstance3D = _box(Vector3(0.62, 0.4, 0.05),
				dp + Vector3(0, 1.0, -0.16), _mat["screen"])
		monitor.rotation.x = deg_to_rad(-7.0)
		# Typist's chair: a seat pan on a post, offset from the desk.
		_box(Vector3(0.5, 0.09, 0.5), dp + Vector3(0, 0.45, 0.9), _mat["dark"])
		_box(Vector3(0.07, 0.44, 0.07), dp + Vector3(0, 0.22, 0.9), _mat["metal"])
		_box(Vector3(0.44, 0.42, 0.07), dp + Vector3(0, 0.68, 1.13), _mat["dark"])
	if not solid_dirs.is_empty():
		var d: Vector2i = solid_dirs[rng.randi_range(0, solid_dirs.size() - 1)]
		var tangent: Vector3 = Vector3(-float(d.y), 0.0, float(d.x))
		var pos: Vector3 = c + Vector3(float(d.x), 0.0, float(d.y)) * (CELL * 0.5 - 0.36) \
				+ tangent * rng.randf_range(-2.2, 2.2)
		_solid_box(Vector3(0.55, 1.5, 1.8), pos + Vector3(0, 0.75, 0),
				_mat["dark"], _yaw_for(tangent))


## Plant room: two machine blocks with hazard skirts, a valve wheel, pipes.
## Machines are tall enough to break a room in half.
func _plant(c: Vector3, rng: RandomNumberGenerator, solid_dirs: Array[Vector2i]) -> void:
	_machine(Vector3(c.x + 3.1, c.y, c.z - 3.0), Vector3(2.2, 1.9, 2.2), rng)
	_machine(Vector3(c.x - 3.4, c.y, c.z + 3.2), Vector3(1.8, 1.5, 1.8), rng)
	# One continuous hazard band, not loose tiles: alternating segments sit
	# flush so it reads as painted floor marking.
	for i: int in 6:
		var x: float = c.x - 1.25 + float(i) * 0.5
		_box(Vector3(0.5, 0.02, 1.0), Vector3(x, 0.03, c.z + 0.2),
				_mat["hazard"] if i % 2 == 0 else _mat["dark"])
	if not solid_dirs.is_empty():
		_wall_conduit(c, solid_dirs[rng.randi_range(0, solid_dirs.size() - 1)], rng)


# --- Pieces ---------------------------------------------------------------- #
func _pillar(pos: Vector3, width: float) -> void:
	_solid_box(Vector3(width, WALL_H, width), pos + Vector3(0, WALL_H * 0.5, 0), _mat["concrete"])
	_box(Vector3(width + 0.06, 0.1, width + 0.06), pos + Vector3(0, 1.15, 0), _mat["accent"])
	_box(Vector3(width + 0.1, 0.14, width + 0.1), pos + Vector3(0, 0.07, 0), _mat["dark"])


func _shelf(pos: Vector3, tangent: Vector3, length: float) -> void:
	# Local +Z is the long axis, so the run follows [param tangent] and the
	# 0.52 depth stays square to the wall behind it.
	var yaw: float = _yaw_for(tangent)
	_solid_box(Vector3(0.52, 2.2, length), pos + Vector3(0, 1.1, 0), _mat["metal"], yaw)
	for y: float in [0.5, 1.1, 1.7]:
		_box(Vector3(0.6, 0.07, length - 0.08), pos + Vector3(0, y, 0), _mat["dark"], yaw)


func _crate_stack(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var w: float = rng.randf_range(0.85, 1.1)
	var h: float = rng.randf_range(0.66, 0.9)
	var layers: int = rng.randi_range(1, 3)
	for i: int in layers:
		var s: float = w * (1.0 - 0.1 * float(i))
		var p: Vector3 = pos + Vector3(rng.randf_range(-0.08, 0.08),
				h * 0.5 + float(i) * h, rng.randf_range(-0.08, 0.08))
		_solid_box(Vector3(s, h, s), p, _mat["crate"])
		_box(Vector3(s + 0.02, 0.06, s + 0.02), p + Vector3(0, h * 0.28, 0), _mat["dark"])


func _pallet(pos: Vector3, rng: RandomNumberGenerator) -> void:
	# Freight, not one grey monolith: a pallet plus two or three banded boxes.
	_box(Vector3(1.4, 0.12, 1.4), pos + Vector3(0, 0.06, 0), _mat["crate"])
	var count: int = rng.randi_range(2, 3)
	for i: int in count:
		var s: float = rng.randf_range(0.5, 0.7)
		var h: float = rng.randf_range(0.4, 0.66)
		var p: Vector3 = pos + Vector3(rng.randf_range(-0.3, 0.3),
				0.12 + h * 0.5 + float(i) * 0.02, rng.randf_range(-0.3, 0.3))
		_solid_box(Vector3(s, h, s), p, _mat["crate"] if i % 2 == 0 else _mat["wrap"], 0.0, false)
		_box(Vector3(s + 0.03, 0.05, s + 0.03), p + Vector3(0, h * 0.2, 0), _mat["dark"])


func _machine(pos: Vector3, size: Vector3, rng: RandomNumberGenerator) -> void:
	_solid_box(size, pos + Vector3(0, size.y * 0.5, 0), _mat["metal"])
	_box(Vector3(size.x + 0.04, 0.18, size.z + 0.04), pos + Vector3(0, 0.09, 0), _mat["hazard"])
	_box(Vector3(size.x * 0.34, size.y * 0.4, 0.05),
			pos + Vector3(0, size.y * 0.62, -size.z * 0.5 - 0.03), _mat["screen"])
	# Cooling louvres on the lid and a maintenance hatch on the flank: two
	# cheap boxes each, but they stop the machine reading as a solid brown cube.
	for i: int in 3:
		_box(Vector3(size.x * 0.7, 0.05, 0.12),
				pos + Vector3(0, size.y + 0.03, -size.z * 0.25 + float(i) * 0.22),
				_mat["dark"])
	_box(Vector3(0.04, size.y * 0.5, size.z * 0.45),
			pos + Vector3(size.x * 0.5 + 0.02, size.y * 0.28, 0), _mat["dark"])
	var valve: MeshInstance3D = MeshInstance3D.new()
	var wheel: CylinderMesh = CylinderMesh.new()
	wheel.top_radius = 0.24
	wheel.bottom_radius = 0.24
	wheel.height = 0.06
	valve.mesh = wheel
	valve.material_override = _mat["accent"]
	valve.position = pos + Vector3(size.x * 0.5 + 0.04, size.y * 0.55, 0)
	valve.rotation.z = PI * 0.5
	add_child(valve)
	if rng.randf() < 0.5:
		_barrel(pos + Vector3(-size.x * 0.5 - 0.5, 0, rng.randf_range(-0.5, 0.5)))


func _barrel(pos: Vector3) -> void:
	var body: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.32
	cyl.bottom_radius = 0.32
	cyl.height = 0.92
	body.mesh = cyl
	body.material_override = _mat["rust"]
	body.position = pos + Vector3(0, 0.46, 0)
	add_child(body)
	_box(Vector3(0.66, 0.05, 0.66), pos + Vector3(0, 0.9, 0), _mat["dark"])
	_solid_box(Vector3(0.62, 0.92, 0.62), pos + Vector3(0, 0.46, 0), _mat["rust"])


func _wall_conduit(c: Vector3, dir: Vector2i, rng: RandomNumberGenerator) -> void:
	var n: Vector3 = Vector3(float(dir.x), 0.0, float(dir.y))
	var t: Vector3 = Vector3(-n.z, 0.0, n.x)
	var base: Vector3 = c + n * (CELL * 0.5 - 0.16)
	for i: int in 2:
		var y: float = 2.55 + float(i) * 0.24
		var off: float = rng.randf_range(-0.6, 0.6)
		_box(Vector3(0.07, 0.07, CELL - 3.2), base + t * off + Vector3(0, y, 0),
				_mat["rust"], _yaw_for(t))


## Wall detail: a recessed service panel and a vent grille. Flat 12m walls are
## the single biggest reason a greybox room reads as "unfinished", so every
## archetype sprinkles these on the solid walls.
func _wall_panels(c: Vector3, dir: Vector2i, rng: RandomNumberGenerator) -> void:
	var n: Vector3 = Vector3(float(dir.x), 0.0, float(dir.y))
	var t: Vector3 = Vector3(-n.z, 0.0, n.x)
	var yaw: float = _yaw_for(t)
	var base: Vector3 = c + n * (CELL * 0.5 - 0.1)
	var off: float = rng.randf_range(-1.9, 1.9)
	_box(Vector3(0.08, 1.3, 2.2), base + t * off + Vector3(0, 2.3, 0), _mat["dark"], yaw)
	_box(Vector3(0.1, 0.06, 2.3), base + t * off + Vector3(0, 2.98, 0), _mat["accent"], yaw)
	var off2: float = rng.randf_range(-2.6, 2.6)
	for i: int in 5:
		_box(Vector3(0.06, 0.05, 0.9), base + t * off2 + Vector3(0, 1.35 + float(i) * 0.12, 0),
				_mat["dark"], yaw)


func _floor_marks(c: Vector3) -> void:
	_box(Vector3(CELL - 0.6, 0.02, 0.05), c + Vector3(0, 0.028, CELL * 0.5 - 0.5), _mat["accent"])
	_box(Vector3(CELL - 0.6, 0.02, 0.05), c + Vector3(0, 0.028, -CELL * 0.5 + 0.5), _mat["accent"])


## Overhead clutter: cable trays, pipes and cross beams. Purely decorative — no
## collision, no navmesh cost, but it kills the "empty box" read of a room and
## gives the ceiling something to break up the lamp glare.
func _ceiling_service(c: Vector3, rng: RandomNumberGenerator) -> void:
	var y: float = WALL_H - 0.42
	for i: int in 2:
		var z: float = c.z + (-1.0 + 2.0 * float(i)) * rng.randf_range(1.6, 2.6)
		_box(Vector3(CELL - 1.0, 0.08, 0.5), Vector3(c.x, y, z), _mat["dark"])
		_box(Vector3(CELL - 1.0, 0.05, 0.05), Vector3(c.x, y + 0.06, z - 0.18), _mat["rust"])
	for i: int in 2:
		var x: float = c.x + (-0.5 + float(i)) * 3.4
		_box(Vector3(0.16, 0.13, CELL - 0.6), Vector3(x, WALL_H - 0.24, c.z), _mat["metal"])
		_box(Vector3(0.2, 0.04, CELL - 0.6), Vector3(x, WALL_H - 0.16, c.z), _mat["rust"])
	var pipe_y: float = WALL_H - 0.85
	_box(Vector3(0.16, 0.16, CELL - 1.2), Vector3(c.x + 4.2, pipe_y, c.z), _mat["rust"])
	_box(Vector3(0.16, 0.16, CELL - 1.2), Vector3(c.x - 4.2, pipe_y - 0.2, c.z), _mat["rust"])


func _debris(c: Vector3, rng: RandomNumberGenerator) -> void:
	for i: int in rng.randi_range(3, 6):
		var p: Vector3 = c + Vector3(rng.randf_range(-4.4, 4.4), 0.03, rng.randf_range(-4.4, 4.4))
		var s: Vector3 = Vector3(rng.randf_range(0.16, 0.4), rng.randf_range(0.03, 0.08),
				rng.randf_range(0.16, 0.34))
		_box(s, p + Vector3(0, s.y * 0.5, 0), _mat["rubble"], rng.randf_range(0.0, TAU))


# --- Helpers --------------------------------------------------------------- #
func _yaw_for(forward: Vector3) -> float:
	return atan2(forward.x, forward.z)


func _palette(accent: Color) -> Dictionary:
	var key: String = accent.to_html()
	if _palettes.has(key):
		return _palettes[key]
	var p: Dictionary = {}
	p["concrete"] = _matte(Color(0.46, 0.47, 0.45), 0.0, 0.92)
	p["metal"] = _matte(Color(0.40, 0.42, 0.44), 0.45, 0.52)
	p["dark"] = _matte(Color(0.17, 0.18, 0.19), 0.4, 0.6)
	p["rust"] = _matte(Color(0.42, 0.27, 0.19), 0.3, 0.78)
	p["crate"] = _matte(Color(0.40, 0.35, 0.25), 0.05, 0.82)
	p["wrap"] = _matte(Color(0.52, 0.53, 0.50), 0.1, 0.45)
	p["partition"] = _matte(Color(0.36, 0.39, 0.40), 0.15, 0.62)
	p["rubble"] = _matte(Color(0.28, 0.29, 0.27), 0.1, 0.95)
	p["screen"] = _matte(Color(0.10, 0.16, 0.14), 0.2, 0.3)
	p["screen"].emission_enabled = true
	p["screen"].emission = Color(0.30, 0.85, 0.62)
	p["screen"].emission_energy_multiplier = 0.8
	p["accent"] = _matte(accent, 0.0, 0.45)
	p["accent"].emission_enabled = true
	p["accent"].emission = accent
	p["accent"].emission_energy_multiplier = 0.9
	p["hazard"] = _matte(Color(0.78, 0.62, 0.14), 0.1, 0.6)
	p["hazard"].emission_enabled = true
	p["hazard"].emission = Color(0.62, 0.48, 0.08)
	p["hazard"].emission_energy_multiplier = 0.25
	_palettes[key] = p
	return p


## Shared procedural grain. Without a texture every surface is a flat colour
## and the whole facility reads as untextured boxes; a seamless noise map
## applied triplanar costs one texture for the entire level.
static var _albedo_tex: NoiseTexture2D
static var _normal_tex: NoiseTexture2D


static func grain_albedo() -> NoiseTexture2D:
	if _albedo_tex == null:
		_albedo_tex = _make_noise(false)
	return _albedo_tex


static func grain_normal() -> NoiseTexture2D:
	if _normal_tex == null:
		_normal_tex = _make_noise(true)
	return _normal_tex


static func _make_noise(as_normal: bool) -> NoiseTexture2D:
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 1337
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.011
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.5
	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = noise
	tex.as_normal_map = as_normal
	tex.bump_strength = 3.0
	tex.generate_mipmaps = true
	# Raw noise spans black..white, which multiplies albedo into camouflage.
	# Squeezing it into 0.82..1.0 leaves a grain you notice only up close.
	var ramp: Gradient = Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	ramp.colors = PackedColorArray([
		Color(0.82, 0.82, 0.82), Color(0.92, 0.92, 0.92), Color(1.0, 1.0, 1.0),
	])
	tex.color_ramp = ramp
	return tex


## Applies the grain to a material. [param roughness] stays flat on purpose —
## roughening the normal map further would make the lamp pools noisy.
static func apply_grain(m: StandardMaterial3D) -> void:
	m.albedo_texture = grain_albedo()
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.34, 0.34, 0.34)
	m.normal_enabled = true
	m.normal_texture = grain_normal()
	m.normal_scale = 0.3


func _matte(color: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = rough
	apply_grain(m)
	return m


## Decorative mesh: no body, no collision, no navmesh footprint.
func _box(size: Vector3, pos: Vector3, mat: Material, yaw: float = 0.0) -> MeshInstance3D:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	mesh.position = pos
	mesh.rotation.y = yaw
	add_child(mesh)
	return mesh


## Solid prop: blocks the player, stops bullets and reserves a navmesh cell.
func _solid_box(size: Vector3, pos: Vector3, mat: Material, yaw: float = 0.0,
		blocks_nav: bool = true) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.position = pos
	body.rotation.y = yaw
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
	if blocks_nav:
		var rect: Rect2 = _footprint(size, pos, yaw)
		_rects.append(rect)
		# Cover filter: a crate stack, machine, shelf, barrier, pillar or desk
		# qualifies; a 0.1 m trim strip or a floor plate does not. Height and
		# both footprints are checked so the AI never tries to hide behind
		# something it could simply step over.
		if size.y >= 0.62 and minf(size.x, size.z) >= 0.44 \
				and maxf(size.x, size.z) >= 0.95:
			_solids.append({
				"rect": rect,
				"top": pos.y + size.y * 0.5,
				"centre": Vector3(pos.x, 0.0, pos.z),
			})


## Solids of the room built last, as cover candidates.
func cover_solids() -> Array[Dictionary]:
	return _solids


func _footprint(size: Vector3, pos: Vector3, yaw: float) -> Rect2:
	var ex: float = absf(size.x * cos(yaw)) + absf(size.z * sin(yaw))
	var ez: float = absf(size.x * sin(yaw)) + absf(size.z * cos(yaw))
	return Rect2(pos.x - ex * 0.5, pos.z - ez * 0.5, ex, ez)
