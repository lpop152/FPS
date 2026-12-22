## A single bullet-hole decal stuck to a surface.
##
## A small unlit quad oriented to the impact normal, textured with a
## procedurally generated scorch/crack pattern. It holds before fading out and
## freeing itself, so impacts accumulate briefly without leaking nodes.
class_name BulletHole
extends MeshInstance3D

## Emitted at the end of the fade, BEFORE queue_free(), so the owning manager
## can drop its reference while the instance is still valid.
signal expired(hole: BulletHole)

const HOLD_TIME: float = 3.0     # seconds fully visible
const FADE_TIME: float = 1.5     # seconds fading to transparent

## Shared by all holes — built lazily once.
static var _hole_texture: ImageTexture = null
static var _hole_material_template: StandardMaterial3D = null


func _init() -> void:
	_ensure_assets()
	# PlaneMesh faces +Y by default; we rotate it to face the surface normal.
	var plane: QuadMesh = QuadMesh.new()
	plane.size = Vector2(0.20, 0.20)
	mesh = plane
	# Each hole needs its own material instance so it can fade independently.
	var mat: StandardMaterial3D = _hole_material_template.duplicate() as StandardMaterial3D
	material_override = mat
	# Avoid z-fighting with the surface; draw slightly in front and ignore depth
	# writes so overlapping decals don't punch holes in each other.
	mat.render_priority = 10


## Place the decal on a surface at `point` facing `normal`.
func place(point: Vector3, normal: Vector3) -> void:
	var n: Vector3 = normal.normalized()
	if n.length_squared() < 0.5:
		n = Vector3.UP
	# looking_at() needs an up vector that is NOT parallel to the target. When a
	# bullet hits a floor/ceiling the normal is ~+Y/-Y, so the default UP is
	# colinear and Godot emits "Target and up vectors are colinear" plus a
	# degenerate rotation. Swap in FORWARD for near-vertical surfaces.
	var up: Vector3 = Vector3.UP
	if absf(n.dot(up)) > 0.99:
		up = Vector3.FORWARD
	# QuadMesh's front is +Z after we build the basis from the normal.
	global_transform.basis = Basis().looking_at(n, up)
	# Nudge off the surface so the quad never z-fights with the wall.
	global_position = point + n * 0.006
	# Tiny random in-plane roll so repeated holes don't look stamped.
	rotate_object_local(Vector3.FORWARD, randf_range(-PI, PI))
	_fade()


func _fade() -> void:
	var mat: StandardMaterial3D = material_override as StandardMaterial3D
	var tw: Tween = create_tween()
	tw.tween_interval(HOLD_TIME)
	tw.tween_property(mat, "albedo_color:a", 0.0, FADE_TIME).set_ease(Tween.EASE_IN)
	tw.finished.connect(_on_fade_finished)


func _on_fade_finished() -> void:
	# Tell the manager while our reference is still valid, then free ourselves.
	# Using emitted signal (not a direct manager call) keeps the decal decoupled.
	expired.emit(self)
	queue_free()


static func _ensure_assets() -> void:
	if _hole_texture != null:
		return
	_hole_texture = _build_hole_texture()
	_hole_material_template = StandardMaterial3D.new()
	var mat: StandardMaterial3D = _hole_material_template
	mat.albedo_texture = _hole_texture
	mat.albedo_color = Color(1, 1, 1, 0.95)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# z-fighting is avoided by nudging the decal 0.006 along the normal in
	# place(), so no depth-bias hacks (and no version warnings) are needed.


## 64x64 RGBA: a dark scorched centre, ragged alpha edge and radial cracks.
static func _build_hole_texture() -> ImageTexture:
	const S: int = 64
	var img: Image = Image.create(S, S, false, Image.FORMAT_RGBA8)
	var centre: Vector2 = Vector2(S * 0.5, S * 0.5)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 1337
	# Pre-pick crack angles so they're stable across the whole image.
	var cracks: Array[float] = []
	for i: int in range(7):
		cracks.append(rng.randf_range(-PI, PI))
	for y: int in range(S):
		for x: int in range(S):
			var p: Vector2 = Vector2(float(x) + 0.5, float(y) + 0.5)
			var offset: Vector2 = p - centre
			var r: float = offset.length() / (S * 0.5)
			var ang: float = offset.angle()
			# Base scorch: near-black core fading into a ragged ring.
			var alpha: float = 0.0
			if r < 0.34:
				alpha = 1.0
			elif r < 0.5:
				alpha = clampf(1.0 - (r - 0.34) / 0.16, 0.0, 1.0)
			# Jagged edge noise.
			var edge: float = rng.randf_range(-0.06, 0.06)
			alpha = clampf(alpha + edge, 0.0, 1.0)
			# Radial cracks extending past the core.
			if r >= 0.3 and r < 0.95:
				for ca: float in cracks:
					var da: float = absf(ang - ca)
					da = minf(da, TAU - da)
					var width: float = 0.055 * (1.0 - r)
					if da < width:
						alpha = maxf(alpha, clampf((0.95 - r) * 1.6, 0.0, 0.75))
			# Colour: charred black centre, slightly warm soot on the ring.
			var col: Color = Color(0.03, 0.028, 0.026, 1.0)
			if r > 0.3:
				col = col.lerp(Color(0.12, 0.09, 0.07, 1.0), clampf((r - 0.3) / 0.5, 0.0, 1.0))
			img.set_pixel(x, y, Color(col.r, col.g, col.b, alpha))
	return ImageTexture.create_from_image(img)
