class_name GSPropPaneImpacts
extends RefCounted

## Panes struck at speed, as [method GSPropPanes.impact_hits] answers it, kept between ticks so a
## tick with hundreds of props and panes costs almost nothing: pane boxes and normals are read once
## per pane set, and only the movers that ended the last tick above the impact speed are swept (a
## mover can be no faster into a pane than it is at all). The host notes its movers at the end of a
## tick ([method begin], [method note_body], [method note_walker]), places its walkers at the next
## one ([method place_walker]), then asks [method sweep] and reads [member hit_nodes] and [member hit_damage].
##
## The pane x mover sweep runs in GameSpice Sim's `GSSimPaneSweep` when that library is loaded
## and [member native_enabled] is on; [method sweep_script] is the specification and the fallback,
## and [member native_verify] runs both and counts [member native_mismatches].
## Panes are map boxes and must not move; call [method invalidate] after changing a pane set in place.

const NATIVE := &"GSSimPaneSweep"
## At or under this squared speed a mover cannot be into any pane above the impact speed
## (|v . n| <= |v|); 2% under it keeps the f32 rounding of a normal's length on the safe side.
const FAST_SQ := GSPropPanes.IMPACT_SPEED * GSPropPanes.IMPACT_SPEED * 0.98
const KIND_BODY := 0
const KIND_WALKER := 1
## How far a walker reaches past a pane, and its feet and chest above its position.
const WALKER_GROW := 0.7
const FEET_UP := 0.1
const CHEST_UP := 0.8

## Use the native sweep when the library has it (every instance; a game binds a cvar to it, as GSGameNativeCvars does).
static var native_enabled := true
## Run the script beside the native sweep, count disagreements, and keep the script's answer.
var native_verify := false
var native_mismatches := 0

## The panes struck by the last [method sweep] and the damage to each, in [method GSPropPanes.impact_hits]'s order and amounts.
var hit_nodes: Array[Node3D] = []
var hit_damage := PackedFloat64Array()

var _panes: Dictionary = {}  # perf-lint: allow untyped_array GSPropPanes' pane table, kept by identity
var _pane_count := -1
var _pane_keys := PackedInt64Array()
var _pane_nodes: Array[Node3D] = []
var _pane_pos := PackedVector3Array()
var _pane_size := PackedVector3Array()
var _pane_normal := PackedVector3Array()

var _native: Object = null
var _native_looked := false
var _native_fresh := false

var _body_nodes: Array[RigidBody3D] = []
var _body_speed := PackedVector3Array()
var _walker_ids: Array[StringName] = []
var _walker_speed := PackedVector3Array()
var _walker_at := PackedVector3Array()
var _walker_placed := PackedByteArray()

var _m_pos := PackedVector3Array()
var _m_speed := PackedVector3Array()
var _m_grow := PackedFloat32Array()
var _m_kind := PackedByteArray()
var _m_ref := PackedInt32Array()


## Starts noting the movers of the tick that is ending; drops the last tick's.
func begin() -> void:
	_body_nodes.clear()
	_body_speed.resize(0)
	_walker_ids.clear()
	_walker_speed.resize(0)
	_walker_at.resize(0)
	_walker_placed.resize(0)


## Forgets every noted mover (panes off, or no authority).
func forget() -> void:
	begin()


## Notes a body's speed at the end of this tick; only a fast one is kept.
func note_body(body: RigidBody3D) -> void:
	var v := body.linear_velocity
	if v.length_squared() > FAST_SQ:
		_body_nodes.append(body)
		var _ok := _body_speed.push_back(v)


## Notes a walker's speed at the end of this tick; only a fast one is kept.
func note_walker(id: StringName, velocity: Vector3) -> void:
	if velocity.length_squared() > FAST_SQ:
		_walker_ids.append(id)
		var _a := _walker_speed.push_back(velocity)
		var _b := _walker_at.push_back(Vector3.ZERO)
		var _c := _walker_placed.push_back(0)


## Whether any mover was fast at the end of the last tick (the host can skip placing walkers).
func any_fast() -> bool:
	return not _body_nodes.is_empty() or not _walker_ids.is_empty()


## Where walker [param id] is now (its position, the feet are a little above it); ignored unless it was fast.
func place_walker(id: StringName, at: Vector3) -> void:
	var i := _walker_ids.find(id)
	if i >= 0:
		_walker_at[i] = at
		_walker_placed[i] = 1


## Rereads the pane set at the next sweep.
func invalidate() -> void:
	_pane_count = -1


## Sweeps the panes against the movers noted at the end of the last tick and returns how many
## were struck: [member hit_nodes] and [member hit_damage] hold them until the next call.
func sweep(panes: Dictionary) -> int:  # perf-lint: allow untyped_array GSPropPanes' pane table
	hit_nodes.clear()
	hit_damage.resize(0)
	if not any_fast() or panes.is_empty():
		return 0
	_refresh(panes)
	_movers()
	if _m_kind.is_empty():
		return 0
	var pairs := _pairs()
	for k in range(0, pairs.size(), 2):
		var p := pairs[k]
		var m := pairs[k + 1]
		var node := _pane_nodes[p]
		if node == null or not is_instance_valid(node) or not panes.has(_pane_keys[p]):
			continue
		var damage := 0.0
		if _m_kind[m] == KIND_BODY:
			damage = _body_nodes[_m_ref[m]].mass * absf(_m_speed[m].dot(_pane_normal[p])) * 0.5
		else:
			damage = float((panes[_pane_keys[p]] as Dictionary)["health"])
		hit_nodes.append(node)
		var _ok := hit_damage.push_back(damage)
	return hit_nodes.size()


## The sweep in script: `(pane, mover)` index pairs, pane-major, for movers at [param pos] with last
## tick's [param speed]; a body (kind 0) is near a pane inside its box grown by [param grow], a
## walker (kind 1) with its feet or chest inside it grown by 0.7.
static func sweep_script(pane_pos: PackedVector3Array, pane_size: PackedVector3Array, pane_normal: PackedVector3Array,
		pos: PackedVector3Array, speed: PackedVector3Array, grow: PackedFloat32Array, kind: PackedByteArray) -> PackedInt32Array:
	var out := PackedInt32Array()
	for p in pane_pos.size():
		var bounds := AABB(pane_pos[p], pane_size[p])
		var normal := pane_normal[p]
		for m in pos.size():
			if absf(speed[m].dot(normal)) <= GSPropPanes.IMPACT_SPEED:
				continue
			var hit := false
			if kind[m] == KIND_WALKER:
				var feet := pos[m] + Vector3.UP * FEET_UP
				var near := bounds.grow(WALKER_GROW)
				hit = near.has_point(feet + Vector3.UP * CHEST_UP) or near.has_point(feet)
			else:
				hit = bounds.grow(grow[m]).has_point(pos[m])
			if hit:
				var _a := out.push_back(p)
				var _b := out.push_back(m)
	return out


func _refresh(panes: Dictionary) -> void:  # perf-lint: allow untyped_array GSPropPanes' pane table
	if is_same(panes, _panes) and panes.size() == _pane_count:
		return
	_panes = panes
	_pane_count = panes.size()
	_pane_keys.resize(0)
	_pane_nodes.clear()
	_pane_pos.resize(0)
	_pane_size.resize(0)
	_pane_normal.resize(0)
	for index: int in panes:
		var _k := _pane_keys.push_back(index)
		var node := (panes[index] as Dictionary)["node"] as Node3D
		var bounds := AABB()
		var normal := Vector3.UP
		if node != null and is_instance_valid(node):
			bounds = GSPropPanes.bounds_of(node)
			normal = GSPropPanes.normal_of(node)
		_pane_nodes.append(node)
		var _a := _pane_pos.push_back(bounds.position)
		var _b := _pane_size.push_back(bounds.size)
		var _c := _pane_normal.push_back(normal)
	_native_fresh = false


func _movers() -> void:
	_m_pos.resize(0)
	_m_speed.resize(0)
	_m_grow.resize(0)
	_m_kind.resize(0)
	_m_ref.resize(0)
	for i in _body_nodes.size():
		var body := _body_nodes[i]
		if body == null or not is_instance_valid(body) or not body.is_inside_tree():
			continue
		_mover(body.global_position, _body_speed[i], 0.5 + GSPropPanes.reach_of(body), KIND_BODY, i)
	for i in _walker_ids.size():
		if _walker_placed[i] == 1:
			_mover(_walker_at[i], _walker_speed[i], 0.0, KIND_WALKER, i)


func _mover(at: Vector3, speed: Vector3, grow: float, kind: int, ref: int) -> void:
	var _a := _m_pos.push_back(at)
	var _b := _m_speed.push_back(speed)
	var _c := _m_grow.push_back(grow)
	var _d := _m_kind.push_back(kind)
	var _e := _m_ref.push_back(ref)


func _pairs() -> PackedInt32Array:
	var native := _native_sweep()
	if native == null:
		return sweep_script(_pane_pos, _pane_size, _pane_normal, _m_pos, _m_speed, _m_grow, _m_kind)
	if not _native_fresh:
		native.call(&"set_panes", _pane_pos, _pane_size, _pane_normal)  # perf-lint: allow dynamic_call once per pane set; GSSimPaneSweep is optional, so named
		_native_fresh = true
	var pairs: PackedInt32Array = native.call(&"sweep", _m_pos, _m_speed, _m_grow, _m_kind)  # perf-lint: allow dynamic_call once per tick, not per pane or mover
	if native_verify:
		var script := sweep_script(_pane_pos, _pane_size, _pane_normal, _m_pos, _m_speed, _m_grow, _m_kind)
		if script != pairs:
			native_mismatches += 1
		return script
	return pairs


func _native_sweep() -> Object:
	if not native_enabled:
		return null
	if not _native_looked:
		_native_looked = true
		if ClassDB.class_exists(NATIVE):
			_native = ClassDB.instantiate(NATIVE)
	return _native
