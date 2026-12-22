## Explicit per-raid state. Keeps input/UI gating in one place instead of
## sprinkling booleans through RaidLevel. Transitions that matter for gameplay:
##   DEPLOY -> ACTIVE -> DRAFT -> ACTIVE -> EXTRACTING -> RESULT
class_name RaidFlow
extends RefCounted

enum State { DEPLOY, ACTIVE, DRAFT, EXTRACTING, RESULT }

var state: State = State.DEPLOY


func enter(next_state: State) -> void:
	state = next_state


func is_playable() -> bool:
	return state == State.ACTIVE or state == State.EXTRACTING


func can_open_backpack() -> bool:
	return is_playable()


func is_terminal() -> bool:
	return state == State.RESULT
