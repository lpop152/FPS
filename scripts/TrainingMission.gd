## Timed target-shooting mission state machine. Pure logic (RefCounted): the UI
## reads its state and Main drives update()/register_hit(). No scene ownership,
## so it can be reset cleanly between runs and never leaks nodes.
class_name TrainingMission
extends RefCounted

enum State { IDLE, RUNNING, FINISHED }

## Emitted whenever the mission state or live numbers change. UI binds to these.
signal state_changed(state: int)
signal tick(remaining: float, hits: int, target: int)
signal finished(success: bool, hits: int, target: int, score: int, grade: String)

## Three difficulties: (label, duration seconds, hits needed, score multiplier).
const LEVELS: Array = [
	{"name": "新兵 · 校准", "desc": "30 秒内命中 8 次", "duration": 30.0, "target": 8, "mult": 1.0},
	{"name": "射手 · 进阶", "desc": "45 秒内命中 16 次", "duration": 45.0, "target": 16, "mult": 1.5},
	{"name": "精英 · 考核", "desc": "60 秒内命中 28 次", "duration": 60.0, "target": 28, "mult": 2.2},
]

var state: int = State.IDLE
var level_index: int = 0
var remaining: float = 0.0
var hits: int = 0
var shots: int = 0

var _duration: float = 0.0
var _target: int = 0
var _streak: int = 0
var _best_streak: int = 0


func get_level_count() -> int:
	return LEVELS.size()


func level_name(i: int) -> String:
	return str(LEVELS[i].get("name", ""))


func level_desc(i: int) -> String:
	return str(LEVELS[i].get("desc", ""))


func is_running() -> bool:
	return state == State.RUNNING


func start(index: int) -> void:
	index = clampi(index, 0, LEVELS.size() - 1)
	level_index = index
	var level: Dictionary = LEVELS[index]
	_duration = float(level.get("duration", 30.0))
	_target = int(level.get("target", 8))
	remaining = _duration
	hits = 0
	shots = 0
	_streak = 0
	_best_streak = 0
	state = State.RUNNING
	state_changed.emit(state)
	_emit_tick()


func update(delta: float) -> void:
	if state != State.RUNNING:
		return
	remaining = maxf(0.0, remaining - delta)
	_emit_tick()
	if remaining <= 0.0:
		_finish(hits >= _target)


## Call for every confirmed TARGET hit (Weapon.hit_confirmed). Misses do not
## count, so accuracy is derived from shots vs hits tracked by Main.
func register_hit() -> void:
	if state != State.RUNNING:
		return
	hits += 1
	_streak += 1
	_best_streak = maxi(_best_streak, _streak)
	_emit_tick()
	if hits >= _target:
		_finish(true)


func register_shot() -> void:
	if state == State.RUNNING:
		shots += 1


func cancel() -> void:
	if state == State.IDLE:
		return
	state = State.IDLE
	state_changed.emit(state)


func get_target() -> int:
	return _target


func get_duration() -> float:
	return _duration


func _emit_tick() -> void:
	tick.emit(remaining, hits, _target)


func _finish(success: bool) -> void:
	if state != State.RUNNING:
		return
	state = State.FINISHED
	var time_used: float = _duration - remaining
	var mult: float = float(LEVELS[level_index].get("mult", 1.0))
	var score: int = 0
	var grade: String = "D"
	if success:
		# Score rewards hits, leftover time and accuracy; streak adds a bonus.
		var accuracy: float = float(hits) / maxf(1.0, float(shots))
		var time_bonus: float = remaining / maxf(1.0, _duration)
		score = int(round((float(hits) * 100.0
				+ time_bonus * 500.0
				+ accuracy * 300.0
				+ float(_best_streak) * 25.0) * mult))
		if accuracy >= 0.75 and time_bonus >= 0.35:
			grade = "S"
		elif accuracy >= 0.55:
			grade = "A"
		elif accuracy >= 0.35:
			grade = "B"
		else:
			grade = "C"
		# Round leftover time does not matter analytically; kept for clarity.
		var _unused: float = time_used
	else:
		score = hits * 40
		grade = "F"
	state_changed.emit(state)
	tick.emit(remaining, hits, _target)
	finished.emit(success, hits, _target, score, grade)
