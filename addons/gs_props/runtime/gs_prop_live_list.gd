extends RefCounted

## [method GSPropSpawner.live_props]'s list: the spawner's live props as one shared, read-only array, rebuilt only after a
## spawn, a removal or a prop's node leaving the tree. Rebuilt as a new array, never in place, so a caller still walking the
## old one is not disturbed by a removal its own walk caused.

var _list: Array[GSPropInstance] = []
var _stale := true
## Live props per [member GSPropDef.id], counted in the same rebuild: [method GSPropSpawner.live_count_of].
var _counts: Dictionary[StringName, int] = {}


## The live props of [param props] (instance id -> [GSPropInstance]); the same array until [method mark_stale].
func of(props: Dictionary[int, GSPropInstance]) -> Array[GSPropInstance]:
	if _stale:
		_rebuild_live(props)
	return _list


## How many live props of [param props] have the def [param def_id]: a lookup, not a walk; rebuilt with the list.
func count_of(props: Dictionary[int, GSPropInstance], def_id: StringName) -> int:
	if _stale:
		_rebuild_live(props)
	return _counts.get(def_id, 0)


func mark_stale() -> void:
	_stale = true


## Marks the list stale and again whenever [param body] leaves the tree: a node freed by something other than the spawner
## (a kill plane, a map change) leaves it first. Both ends: a listener that rebuilt the list while it was leaving held it again.
func watch(body: Node) -> void:
	_stale = true
	if not body.tree_exiting.is_connected(mark_stale):
		var _exiting := body.tree_exiting.connect(mark_stale)
		var _exited := body.tree_exited.connect(mark_stale)


## Cold: once after a change, never per frame on a still pile.
func _rebuild_live(props: Dictionary[int, GSPropInstance]) -> void:
	var out: Array[GSPropInstance] = []
	_counts.clear()
	for id: int in props:
		var prop: GSPropInstance = props[id]
		if prop.is_alive():
			out.append(prop)
			if prop.def != null:
				_counts[prop.def.id] = _counts.get(prop.def.id, 0) + 1
	out.make_read_only()
	_list = out
	_stale = false
