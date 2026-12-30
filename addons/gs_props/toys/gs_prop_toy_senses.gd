class_name GSPropBodySenses
extends RefCounted
## Hears every toy of a [GSPropBodyBox] once a step: the knock of a part that stops short and the press
## of a use. GameSpice Sim's GSSimToyKnocks watches the parts, and a toy costs script only when it makes a
## sound. A toy whose script overrides [method GSPropBody.sense] runs that. Without GameSpice Sim no toy is heard.

const NATIVE_CLASS := &"GSSimToyKnocks"
const HOOKS: PackedStringArray = ["sense"]

var _kernel: RefCounted = null
## The toys the kernel was loaded with, by its index.
var _listed: Array[GSPropBody] = []
## The toys among them that listen for themselves.
var _own: Array[GSPropBody] = []
## The toys used or sent home since the last step; each toy adds itself ([method GSPropBody.note_change]).
var _changed: Array[Node3D] = []


## The node that runs [method run] for [param box] on its own ticks; null without GameSpice Sim.
func ticker(box: Node) -> Node:
	return _kernel.ticker(box, self) if _start() else null


## One step of [param delta] seconds: the uses first, then the knocks.
# native-twin: GSSimToyKnocks.run
func run(toys: Array[GSPropBody], delta: float) -> void:
	if _start():
		_kernel.run(self, toys, delta)


func _start() -> bool:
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
