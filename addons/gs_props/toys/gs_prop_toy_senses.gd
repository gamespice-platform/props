class_name GSPropBodySenses
extends RefCounted
## Hears every toy of a [GSPropBodyBox] once a step: the knock of a part that stops short and the press
## of a use. With GameSpice Sim loaded its GSSimToyKnocks watches the parts, and a toy costs script only
## when it makes a sound. Otherwise each toy's own [method GSPropBody.sense] runs, as it always does
## for a toy whose script overrides it.

const NATIVE_CLASS := &"GSSimToyKnocks"
const HOOKS: PackedStringArray = ["sense"]

## Off: every toy listens in script.
static var native := true

var _kernel: RefCounted = null
## The toys the kernel was loaded with, by its index.
var _listed: Array[GSPropBody] = []
## The toys among them that listen for themselves.
var _own: Array[GSPropBody] = []
## The toys used or sent home since the last step; each toy adds itself ([method GSPropBody.note_change]).
var _changed: Array[Node3D] = []


## One step of [param delta] seconds: the uses first, then the knocks.
func run(toys: Array[GSPropBody], delta: float) -> void:
	if not _native_ok():
		for t in toys:
			if is_instance_valid(t):
				t.sense(delta)
		return
	if toys != _listed:
		_load(toys)
	if not _changed.is_empty():
		_take_changes()
	for t in _own:
		if is_instance_valid(t):
			t.sense(delta)
	var knocks: PackedFloat64Array = _kernel.call(&"tick", delta)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	for k in range(0, knocks.size(), 5):
		var at := int(knocks[k])
		if is_instance_valid(_listed[at]):
			_listed[at].knocked(Vector3(knocks[k + 1], knocks[k + 2], knocks[k + 3]), knocks[k + 4])


func _native_ok() -> bool:
	if not native:
		if _kernel != null:
			_kernel = null
			_listed.clear()
			_own.clear()
			_changed.clear()
		return false
	if _kernel == null and ClassDB.class_exists(NATIVE_CLASS):
		_kernel = ClassDB.instantiate(NATIVE_CLASS)
	return _kernel != null


func _load(toys: Array[GSPropBody]) -> void:
	_listed.assign(toys)
	_own.clear()
	_changed.clear()
	var bodies: Array = []
	var locals := PackedVector3Array()
	var hears := PackedByteArray()
	for t in _listed:
		var watched: Node3D = null
		var local := Vector3.ZERO
		var hit := false
		if is_instance_valid(t):
			if GSNativeHooks.overridden(t, GSPropBody, HOOKS, "toy knocks"):
				_own.append(t)
			else:
				watched = t.body
				local = t.sense_point()
				hit = t.def.get("sound_hit", &"") != &""
				t.listen_for_changes(_changed)
		bodies.append(watched)
		locals.append(local)
		hears.append(1 if hit else 0)
	_kernel.call(&"load", bodies, locals, hears)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


func _take_changes() -> void:
	var changed := _changed.duplicate()
	_changed.clear()
	for node: Variant in changed:
		if not is_instance_valid(node):
			continue
		var toy: GSPropBody = node
		if toy.take_changes():
			_kernel.call(&"forget", _listed.find(toy))  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
