## Single source of truth for the damage model.
##
## Both sides of the fight run on a 100 HP pool, so every number below is
## "how many clean hits does this take" rather than an abstract tick. Anything
## that deals damage should read its numbers from here instead of inventing a
## local constant — the old 6 HP sentinel / 1-damage rifle pair is exactly the
## kind of mismatch this file exists to prevent.
class_name Combat
extends RefCounted

## --- Health pools -------------------------------------------------------- #
const ENEMY_MAX_HEALTH: int = 100
const PLAYER_MAX_HEALTH: int = 100

## --- Headshots ----------------------------------------------------------- #
## A head hit doubles damage. Applied identically to the player and to hostiles.
const HEADSHOT_MULT: float = 2.0
## World height above an actor's origin that counts as its head. Both the
## sentinel and the operator stand 1.8 m tall with the head box starting at
## ~1.57 m, so 1.5 cleanly separates a head hit from a chest hit.
const PLAYER_HEAD_HEIGHT: float = 1.50
const ENEMY_HEAD_HEIGHT: float = 1.50

## --- Weapon damage (body) ------------------------------------------------ #
## Tuned against a 100 HP sentinel:
##   AR-15   24  -> 5 body / 3 head (2 headshots + 1 body)
##   M1911   20  -> 5 body / 3 head
##   AK-47   30  -> 4 body / 2 head
##   M870    13 per pellet x8 (104 point-blank, needs 8 of 8 to one-shot)
##   Deagle  55  -> 2 body / 1 head
##   M24     85  -> 2 body / 1 head
const AR_DAMAGE: int = 24
const PISTOL_DAMAGE: int = 20
const AK_DAMAGE: int = 30
const SHOTGUN_PELLET_DAMAGE: int = 13
const DEAGLE_DAMAGE: int = 55
const SNIPER_DAMAGE: int = 85

## --- Melee --------------------------------------------------------------- #
## The knife is a 4-cut body kill (20+30+20+30) and a 3-cut head kill. Never a
## one-shot — closing to knife range is a commitment, not a free kill.
const KNIFE_DAMAGE: int = 20
const KNIFE_FINISHER_DAMAGE: int = 30

## --- Hostile damage ------------------------------------------------------ #
## 16 body / 32 head against a 100 HP operator: six clean body hits or four
## head hits, and armour soaks its share on top. Roughly 7 seconds of standing
## in the open at the sentinel's 1.15 s cadence.
const ENEMY_DAMAGE: int = 16
## Chance a shot is aimed at the head instead of the chest.
const ENEMY_HEAD_AIM_CHANCE: float = 0.3

## --- Noise --------------------------------------------------------------- #
## How far the player's actions carry, in metres. These are the only dials the
## sentinel's hearing needs: anything the player does that would make a noise
## picks one of these radii, and every hostile within it may come to look.
## A suppressor is not silent — it shortens the reach from "next room" to
## "same room", which is exactly the trade the attachment should buy.
const NOISE_GUNSHOT: float = 30.0
const NOISE_GUNSHOT_SUPPRESSED: float = 11.0
const NOISE_MELEE: float = 8.0
const NOISE_RELOAD: float = 10.0
const NOISE_STEP_WALK: float = 9.0
const NOISE_STEP_RUN: float = 14.0

## --- Helpers ------------------------------------------------------------- #
## True when `point` (world space) is at or above the actor's head line.
static func is_head_hit(actor: Node3D, point: Vector3, head_height: float) -> bool:
	if actor == null:
		return false
	return point.y >= actor.global_position.y + head_height

## Scales a weapon's base damage for the hit that just landed.
static func damage_for(base: int, headshot: bool) -> int:
	if not headshot:
		return base
	return maxi(base + 1, int(round(float(base) * HEADSHOT_MULT)))
