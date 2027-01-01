class_name GSPropBodySwings
extends Node
## The hinged toys of a [GSPropBodyBox] (swings, bags, see-saws, wobbly platforms, roundabouts), swung by GameSpice Sim's GSSimToySwings in one call a tick, given by a GSSimToyTicker node this one holds.
## A toy's own `_axes` is read when it is taken on and its own `_turn` or `_pose` poses it; one with its own `_physics_process` is left to it. The box adds this node after its toys, so all move at the same point of the tick.

const NATIVE_CLASS := &"GSSimToySwings"
const TICKER_CLASS := &"GSSimToyTicker"
## A toy whose script has this swings itself.
const TICK: PackedStringArray = ["_physics_process"]
## A toy whose script overrides one of these is posed by it.
const POSE: PackedStringArray = ["_turn", "_pose"]

var _kernel: RefCounted = null
var _toys: Array[GSPropBody] = []


## Takes on [param toy], a driven toy just built. Its size, mass and gravity are read now.
func take(toy: GSPropBody) -> void:
	if toy.body == null or GSNativeHooks.overridden(toy, GSPropBody, TICK, "a hinged toy"):
		return
	_toys.append(toy)
	if _kernel == null:
		_kernel = GSNativeHooks.make(NATIVE_CLASS, "swings, see-saws and roundabouts stand still")
		_start_ticking()
	if _kernel != null:
		_hand_over(toy)


func _start_ticking() -> void:
	if _kernel == null or not ClassDB.class_exists(TICKER_CLASS):
		return
	var ticker: Node = ClassDB.instantiate(TICKER_CLASS)
	ticker.call(&"drive", _kernel)
	add_child(ticker)


## Lets [param toy] go; it stands still until it is taken on again.
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
func drop(toy: GSPropBody) -> void:
	_toys.erase(toy)
	_hand_back(toy)


## How many toys are swung natively.
func native_count() -> int:
	var n := 0
	for i in _toys.size():
		if is_instance_valid(_toys[i]) and _toys[i]._row >= 0:
			n += 1
	return n


# hot-script: rules runs once per hinged toy, when it is built. Per-tick work here: WRITE IT IN RUST.
func _hand_over(toy: GSPropBody) -> void:
	if toy._row >= 0:
		return
	var row: int = _kernel.call(&"add", toy, toy.body, toy.kind, PackedVector3Array([toy._size, toy._pivot, toy._hang, toy._axes()]),
		PackedFloat64Array([toy._damp, toy._mass, toy._limit, toy.gravity]),
		GSNativeHooks.overridden(toy, GSPropBody, POSE, "a hinged toy's pose"))  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	if row < 0:
		return
	var angle := toy._angle
	var spin := toy._spin
	var torque := toy._torque
	toy._swings = _kernel
	toy._row = row
	toy._angle = angle
	toy._spin = spin
	toy._torque = torque


# hot-script: rules runs once per hinged toy, when it is freed. Per-tick work here: WRITE IT IN RUST.
func _hand_back(toy: GSPropBody) -> void:
	if toy._row < 0:
		return
	var angle := toy._angle
	var spin := toy._spin
	var torque := toy._torque
	_kernel.call(&"remove", toy._row)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	toy._row = -1
	toy._swings = null
	toy._angle = angle
	toy._spin = spin
	toy._torque = torque
