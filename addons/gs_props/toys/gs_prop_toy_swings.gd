class_name GSPropBodySwings
extends Node
## The hinged toys of a [GSPropBodyBox] (swings, bags, see-saws, wobbly platforms, roundabouts), swung by GameSpice
## Sim's GSSimToySwings in one call a tick when that is loaded. [method GSPropBody._physics_process] is the reference and
## what runs without it. The box adds this node after its toys, so they move at the same point of the tick either way.

const NATIVE_CLASS := &"GSSimToySwings"
## A toy whose script overrides one of these swings itself.
const HOOKS: PackedStringArray = ["_physics_process", "_axes", "_turn", "_pose"]

## Off: every toy swings in script.
static var native := true

var _kernel: RefCounted = null
var _toys: Array[GSPropBody] = []


## Takes on [param toy], a driven toy just built. Its size, mass and gravity are read now.
func take(toy: GSPropBody) -> void:
	if toy.body == null or GSNativeHooks.overridden(toy, GSPropBody, HOOKS, "a hinged toy"):
		return
	_toys.append(toy)
	if _kernel == null and native and ClassDB.class_exists(NATIVE_CLASS):
		_kernel = ClassDB.instantiate(NATIVE_CLASS)
		for other in _toys:
			_hand_over(other)
	elif _kernel != null:
		_hand_over(toy)


## Lets [param toy] go; it swings itself again.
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


# native-twin: GSSimToySwings.step
func _physics_process(delta: float) -> void:
	if native == (_kernel != null):
		if _kernel != null:
			_kernel.call(&"step", delta)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	elif not native:
		_to_script(delta)
	elif ClassDB.class_exists(NATIVE_CLASS):
		# The toys have had this tick in script already.
		_kernel = ClassDB.instantiate(NATIVE_CLASS)
		for i in _toys.size():
			if is_instance_valid(_toys[i]):
				_hand_over(_toys[i])


# hot-script: runs on the one tick the native path is switched off
func _to_script(delta: float) -> void:
	for i in _toys.size():
		if is_instance_valid(_toys[i]):
			_hand_back(_toys[i])
			if _toys[i].can_process():
				_toys[i]._physics_process(delta)
	_kernel = null


# hot-script: runs once per hinged toy, when it is built or the native path comes on
func _hand_over(toy: GSPropBody) -> void:
	if toy._row >= 0:
		return
	var row: int = _kernel.call(&"add", toy, toy.body, toy.kind, PackedVector3Array([toy._size, toy._pivot, toy._hang]),
		PackedFloat64Array([toy._damp, toy._mass, toy._limit, toy.gravity]))  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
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
	toy.set_physics_process(false)


# hot-script: runs once per hinged toy, when it is freed or the native path goes off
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
	toy.set_physics_process(true)
