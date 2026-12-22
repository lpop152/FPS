## Global event bus for events that genuinely cross scene boundaries.
## Autoload singleton. Signals are typed and snake_case; components communicate
## upward through these instead of reaching into sibling/parent nodes.
extends Node

## A hostile projectile connected with the player. Listeners apply it to health.
## `headshot` is already folded into `amount`; it is carried separately so the
## HUD can explain a 32-point chunk instead of showing a mystery spike.
signal player_damaged(amount: int, headshot: bool)

## A hostile combatant was killed. Carries a stable id and world position so
## objective/loot systems can react without holding a reference to the actor.
signal enemy_killed(enemy_id: StringName, world_position: Vector3)

## A loot container finished its search animation and yielded an item.
signal loot_collected(item_id: StringName, value: int)

## Something made a sound the enemy can hear. `world_position` is where it
## happened, `radius` how far it carries in metres, and `kind` lets a listener
## weigh it ("gunshot" pulls far harder than "step"). Emitted by the raid level
## on behalf of the player — the weapon itself knows nothing about enemies.
signal noise_emitted(world_position: Vector3, radius: float, kind: StringName)

## The player entered/left an extraction zone (zone id, required dwell seconds).
signal extraction_changed(active: bool, zone_id: StringName, dwell: float)

## A raid reached a terminal state. reason: "extracted" | "killed".
signal raid_finished(extracted: bool, reason: StringName, loot_value: int)

## How many modal UIs currently own the mouse cursor. The player reads this so
## it never recaptures the cursor mid drag-and-drop; the pause menu reads it so
## closing itself while another screen is still open keeps the cursor visible.
var modal_ui_count: int = 0

## A screen gave the pointer back. Emitted synchronously by pop_modal(), so
## listeners still run while the tree is paused — the weapon uses it to disarm
## the trigger for the click that closed the panel.
signal modal_released

func push_modal() -> void:
	modal_ui_count += 1

func pop_modal() -> void:
	modal_ui_count = maxi(0, modal_ui_count - 1)
	modal_released.emit()
