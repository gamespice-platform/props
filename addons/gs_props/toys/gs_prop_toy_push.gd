class_name GSPropBodyPush
extends RefCounted
## People walking into the toys of a [GSPropBodyBox], through GameSpice Sim's GSSimToyPush when that is loaded: the
## loose toys are found and pushed there, and script runs only for a toy that turns on a hinge or whose own script
## overrides the push. The box's script is the reference and what runs without it.

const NATIVE_CLASS := &"GSSimToyPush"
## A box whose script overrides one of these finds its toys in script.
const BOX_HOOKS: PackedStringArray = ["_candidates", "_rebuild_grid", "_grid_put", "_settled"]
const WALK_HOOKS: PackedStringArray = ["push_from"]
const PUSH_HOOKS: PackedStringArray = ["push_from", "_wake"]
const WEIGHT_HOOKS: PackedStringArray = ["stand_on"]

## The kernel's kind bits.
const LOOSE := 1
const SCRIPTED := 2
const BEARS := 4
const LIGHT := 8

## Off: every box pushes in script.
static var native := true

var _kernel: RefCounted = null
## The toys the kernel was loaded with, by its index.
var _listed: Array[GSPropBody] = []
var _asked: bool = false
var _in_script: bool = false
var _own_walk: bool = false


## Whether [param box], whose own class is [param base], is pushed natively. False once the kernel is let go.
func ready_for(box: Node3D, base: Script) -> bool:
	if not native:
		if _kernel != null:
			_kernel = null
			_listed.clear()
		return false
	_ask(box, base)
	if _kernel == null and not _in_script and ClassDB.class_exists(NATIVE_CLASS):
		_kernel = ClassDB.instantiate(NATIVE_CLASS)
	return _kernel != null


## Whether [param box]'s script overrides `push_from`, which then takes each person of a roster itself.
func walks_itself(box: Node3D, base: Script) -> bool:
	_ask(box, base)
	return _own_walk


func _ask(box: Node3D, base: Script) -> void:
	if _asked:
		return
	_asked = true
	_in_script = GSNativeHooks.overridden(box, base, BOX_HOOKS, "toy pushes")
	_own_walk = GSNativeHooks.overridden(box, base, WALK_HOOKS, "a roster's push")


## Pushes given natively since the kernel was made; 0 without one.
func pushes() -> int:
	return int(_kernel.call(&"pushes")) if _kernel != null else 0  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## Looks at where every one of [param toys] is. Once a physics frame, before the people.
func refresh(toys: Array[GSPropBody]) -> void:
	_list(toys)
	_kernel.call(&"refresh")  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## The toys one person reached, by index: pushed already, or [code]-1 - index[/code] for one whose script is to be asked.
func push(feet: Vector3, velocity: Vector3, radius: float, height: float, scale: float) -> PackedInt32Array:
	return _kernel.call(&"push", feet, velocity, radius, height, scale)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## [method push] for everybody: the toy, then the person, for each toy reached.
func push_all(feet: PackedVector3Array, velocities: PackedVector3Array, radii: PackedFloat64Array,
		heights: PackedFloat64Array, scale: float) -> PackedInt32Array:
	return _kernel.call(&"push_all", feet, velocities, radii, heights, scale)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## The toys near [param feet] that take a person's weight, by index.
func bearing(feet: Vector3) -> PackedInt32Array:
	return _kernel.call(&"bearing", feet)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## Those of [param toys] the box's tick has something to do for: all but the ones left asleep by [method settle].
func stirring(toys: Array[GSPropBody], kill_y: float) -> Array[GSPropBody]:
	_list(toys)
	var out: Array[GSPropBody] = []  # perf-lint: allow alloc the box's handlers may remove toys while it walks this
	var found: PackedInt32Array = _kernel.call(&"stirring", kill_y)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	for i in found:
		out.append(_listed[i])
	return out


## [param toy] sleeps where it was found at rest: [method stirring] leaves it out until it wakes or is moved.
func settle(toy: GSPropBody) -> void:
	if _kernel != null:
		_kernel.call(&"settle", _listed.find(toy), toy.body.global_position)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## The box forgot where its toys rested.
func unsettle() -> void:
	if _kernel != null:
		_kernel.call(&"unsettle")  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


func _list(toys: Array[GSPropBody]) -> void:
	if toys == _listed:
		return
	_listed.assign(toys)
	var nodes: Array = []  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	var bodies: Array = []  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	var kinds := PackedByteArray()
	var radii := PackedFloat64Array()
	var tips := PackedFloat64Array()
	for t in _listed:
		var there := is_instance_valid(t)
		nodes.append(t if there else null)
		bodies.append(t.body if there else null)
		kinds.append(_kind_of(t) if there else 0)
		radii.append(t._radius if there else 0.0)
		tips.append(t._size.y * 0.25 if there and (t.kind == &"pin" or t.kind == &"barrel") else 0.0)
	_kernel.call(&"load", nodes, bodies, kinds, radii, tips)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


static func _kind_of(t: GSPropBody) -> int:
	var bits := 0
	if t.pushable:
		var own := GSNativeHooks.overridden(t, GSPropBody, PUSH_HOOKS, "a toy's push")
		bits = SCRIPTED if own or t._driven or t.kind == &"spinner" or not t.authoritative else LOOSE
	if t.kind == &"ball" and float(t.def.get("mass", 1.0)) < 3.0:
		bits |= LIGHT
	if t.kind == &"seesaw" or t.kind == &"wobble" or GSNativeHooks.overridden(t, GSPropBody, WEIGHT_HOOKS, "a toy's load"):
		bits |= BEARS
	return bits
