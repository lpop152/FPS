## Shared ammunition pools keyed by calibre. Rifles/sniper share rifle ammo,
## the M1911/Desert Eagle share pistol ammo, and the M870 uses its own shells.
## The active Weapon reads its reserve from here and spends from it on reload;
## ammo boxes top it back up. RefCounted + signals keeps it decoupled.
class_name AmmoInventory
extends RefCounted

signal changed(ammo_type: int, amount: int)

const TYPE_RIFLE: int = 0
const TYPE_PISTOL: int = 1
const TYPE_SHOTGUN: int = 2
const TYPE_NAMES: Array[String] = ["步枪弹", "手枪弹", "霰弹"]

## Boxes top up to these caps (a few magazines' worth).
const MAX_RIFLE: int = 360
const MAX_PISTOL: int = 160
const MAX_SHOTGUN: int = 80

var rifle_ammo: int = 180
var pistol_ammo: int = 80
var shotgun_ammo: int = 40


func get_ammo(ammo_type: int) -> int:
	match ammo_type:
		TYPE_PISTOL:
			return pistol_ammo
		TYPE_SHOTGUN:
			return shotgun_ammo
		_:
			return rifle_ammo


func _cap(ammo_type: int) -> int:
	match ammo_type:
		TYPE_PISTOL:
			return MAX_PISTOL
		TYPE_SHOTGUN:
			return MAX_SHOTGUN
		_:
			return MAX_RIFLE


func _set_ammo(ammo_type: int, amount: int) -> void:
	match ammo_type:
		TYPE_PISTOL:
			pistol_ammo = amount
		TYPE_SHOTGUN:
			shotgun_ammo = amount
		_:
			rifle_ammo = amount


## Overwrites every pool in one go. The raid scene calls this with the rounds
## actually carried in (ammo boxes the player packed), plus one loaded magazine
## as a floor so nobody deploys with an empty gun.
func set_all(rifle: int, pistol: int, shotgun: int) -> void:
	rifle_ammo = clampi(rifle, 0, MAX_RIFLE)
	pistol_ammo = clampi(pistol, 0, MAX_PISTOL)
	shotgun_ammo = clampi(shotgun, 0, MAX_SHOTGUN)


## Adds up to the cap. Returns the amount actually added; emits only on change.
func add_ammo(ammo_type: int, amount: int) -> int:
	var before: int = get_ammo(ammo_type)
	var after: int = mini(_cap(ammo_type), before + maxi(0, amount))
	_set_ammo(ammo_type, after)
	var added: int = after - before
	if added > 0:
		changed.emit(ammo_type, after)
	return added


## Spends up to `amount`. Returns the amount actually consumed.
func consume_ammo(ammo_type: int, amount: int) -> int:
	var before: int = get_ammo(ammo_type)
	var taken: int = mini(before, maxi(0, amount))
	_set_ammo(ammo_type, before - taken)
	if taken > 0:
		changed.emit(ammo_type, get_ammo(ammo_type))
	return taken
