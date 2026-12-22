## Registers all custom input actions at runtime.
## This avoids hand-writing InputEvent resource serialization in project.godot,
## which is error-prone. Called once from Main._ready().
class_name InputSetup
extends RefCounted

static func setup() -> void:
	_add_key("move_forward", KEY_W)
	_add_key("move_back", KEY_S)
	_add_key("move_left", KEY_A)
	_add_key("move_right", KEY_D)
	_add_key("jump", KEY_SPACE)
	_add_key("reload", KEY_R)
	_add_key("inspect", KEY_N)
	_add_key("toggle_fire_mode", KEY_B)
	# Six weapon slots. KEY_1..KEY_6 are contiguous in the Godot enum, so a
	# numeric offset keeps this in sync with Weapon.WEAPON_NAMES automatically.
	for i: int in range(1, 7):
		_add_key("slot_%d" % i, KEY_1 + i - 1)
	_add_key("weapon_wheel", KEY_TAB)          # hold to open weapon wheel (range)
	_add_key("inventory", KEY_TAB)             # toggle backpack (raid); both share TAB, contexts are exclusive
	_add_key("interact", KEY_F)                # ammo box / gun workbench
	_add_key("use_med", KEY_H)                 # legacy alias; med wheel is hold-5
	_add_key("med_wheel", KEY_5)               # hold to open the medical wheel (raid)
	_add_key("draw_knife", KEY_G)              # holster gun / draw the tactical knife
	_add_key("draw_knife", KEY_0)              # alias: 0 = "no gun"
	_add_key("sens_up", KEY_BRACKETRIGHT)      # ] raise sensitivity
	_add_key("sens_down", KEY_BRACKETLEFT)     # [ lower sensitivity
	_add_mouse("fire", MOUSE_BUTTON_LEFT)
	_add_mouse("aim", MOUSE_BUTTON_RIGHT)


static func _add_key(action: String, keycode: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action, event)


static func _add_mouse(action: String, button: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := InputEventMouseButton.new()
	event.button_index = button
	InputMap.action_add_event(action, event)
