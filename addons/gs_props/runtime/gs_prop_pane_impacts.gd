class_name GSPropPaneImpacts
extends RefCounted

## Panes struck at speed, swept by GameSpice Sim's `GSSimPaneSweep` over last tick's fast movers only (without it, movers strike no pane).
## A tick: [method begin], [method note_body], [method note_walker]; next tick [method place_walker], [method sweep], then read [member hit_nodes] and [member hit_damage].
## Panes are map boxes and must not move; call [method invalidate] after changing a pane set in place.

## At or under this squared speed a mover cannot be into any pane above the impact speed
## (|v . n| <= |v|); 2% under it keeps the f32 rounding of a normal's length on the safe side.
const FAST_SQ := GSPropPanes.IMPACT_SPEED * GSPropPanes.IMPACT_SPEED * 0.98

## The panes struck by the last [method sweep], and the damage to each: a body does mass * speed / 2, a walker the pane's whole health.
var hit_nodes: Array[Node3D]:
	get: return _native.hit_nodes() if _native != null else ([] as Array[Node3D])
var hit_damage: PackedFloat64Array:
	get: return _native.hit_damage() if _native != null else PackedFloat64Array()

var _native: RefCounted = GSNativeHooks.make(&"GSSimPaneSweep", "movers strike no pane")
var _walker_ids: Array[StringName]:
	get: return _native.walker_ids() if _native != null else ([] as Array[StringName])


## Starts noting the movers of the tick that is ending; drops the last tick's.
func begin() -> void:
	if _native != null:
		_native.begin()


## Forgets every noted mover (panes off, or no authority).
func forget() -> void:
	begin()


## Notes a body's speed at the end of this tick; only a fast one is kept.
func note_body(body: RigidBody3D) -> void:
	if _native != null:
		_native.note_body(body)


## Notes a walker's speed at the end of this tick; only a fast one is kept.
func note_walker(id: StringName, velocity: Vector3) -> void:
	if _native != null:
		_native.note_walker(id, velocity)


## Whether any mover was fast at the end of the last tick (the host can skip placing walkers).
func any_fast() -> bool:
	return _native != null and _native.any_fast()


## Where walker [param id] is now (its position, the feet are a little above it); ignored unless it was fast.
func place_walker(id: StringName, at: Vector3) -> void:
	if _native != null:
		_native.place_walker(id, at)


## Rereads the pane set at the next sweep.
# hot-script: rules runs when the pane set changes. Per-tick work here: WRITE IT IN RUST.
func invalidate() -> void:
	if _native != null:
		_native.invalidate()


## Sweeps the panes against the movers noted at the end of the last tick and returns how many
## were struck: [member hit_nodes] and [member hit_damage] hold them until the next call.
func sweep(panes: Dictionary) -> int:  # perf-lint: allow untyped_array GSPropPanes' pane table
	return _native.sweep(panes) if _native != null else 0
