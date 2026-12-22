## First-person view bob — a pure motion-to-offset component.
##
## It owns no camera and reads no player state: the controller feeds it how far
## the body moved this frame plus a 0..1 pace ratio, and reads back a small
## LOCAL position offset to apply to the camera. Keeping it position-only is
## deliberate — Weapon builds its ray from `_camera.global_transform.basis`, so
## any rotation here would bend every shot. A few centimetres of translation
## move the ray origin imperceptibly; rotation would move the whole cone.
##
## Phase is driven by travelled distance, not wall time, so the bob stays in
## lock-step with footsteps (`step_distance`) and never "runs in place".
class_name HeadBob
extends Node

## Vertical peak at a walk, metres. Small enough to read as footfall, not sea-sickness.
@export var walk_amplitude: float = 0.010
## Vertical peak at a full sprint, metres.
@export var run_amplitude: float = 0.030
## Lateral sway as a fraction of the vertical amplitude (figure-eight path).
@export var lateral_ratio: float = 0.55
## Complete cycles per metre travelled. 0.24 ≈ one cycle per two steps, since
## the controller emits a footstep every 2.1 m.
@export var cycles_per_meter: float = 0.24
## How fast the bob fades in on starting and out on stopping.
@export var blend_speed: float = 7.0

## Offset to add to the camera's local position. Read by the owning controller.
var offset: Vector3 = Vector3.ZERO

var _phase: float = 0.0
## Smoothed 0..1 "are we moving" factor; drives the fade at rest.
var _active: float = 0.0
## Smoothed 0..1 pace; interpolates between walk and run amplitude.
var _pace: float = 0.0

## Advance one rendered frame.
## [param delta] frame time in seconds.
## [param distance] horizontal distance travelled this frame, in metres.
## [param moving] true while grounded and actually translating.
## [param pace] 0..1 pace ratio (0 = walk, 1 = full sprint).
func advance(delta: float, distance: float, moving: bool, pace: float) -> void:
	var k: float = clampf(delta * blend_speed, 0.0, 1.0)
	_active = lerpf(_active, 1.0 if moving else 0.0, k)
	_pace = lerpf(_pace, clampf(pace, 0.0, 1.0), k)

	if _active < 0.001:
		offset = Vector3.ZERO
		return

	_phase += distance * cycles_per_meter * TAU
	var amp: float = lerpf(walk_amplitude, run_amplitude, _pace) * _active
	# Vertical at the footfall frequency; lateral at half that gives the
	# classic figure-eight instead of a mechanical up-down bounce.
	offset = Vector3(
			sin(_phase * 0.5) * amp * lateral_ratio,
			sin(_phase) * amp,
			0.0)
