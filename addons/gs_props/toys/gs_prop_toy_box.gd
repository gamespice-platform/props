class_name GSPropBodyBox
extends "gs_prop_toy_box_setup.gd"

## A map's toys: built from its placements, simulated on the server under a cap on how many are
## awake, pushed, stood on, used and shot through calls the game makes, and drawn on a client
## from replicated states.
##
## [b]Placed by data[/b]: a map lists `{"toy": "<catalogue id>", "at": [x, y, z], "yaw": deg}`
## (plus `links` for a switch and `on` for a lamp or a fountain), and both ends build the same
## toys in the same order from it, so a toy's index is the same on every machine and is all a
## game needs to pair a replicated entity with it ([method normal_placement] is the format).
##
## [b]What the game wires[/b], because this addon depends on GameSpice Core alone:
## - the collision bits ([member loose_layer] and the rest), from its own layout;
## - every tick on the server: [method advance], [method push_all] for the people (or
##   [method push_from] for each) and [method stand_on] for each, [method use] when the use key goes down on one ([method aimed] finds it);
## - in its movement code on every end: [method launch_for], for the bouncers and pads, and
##   [method carry_for] after the move, for a roundabout's riders (or [GSPropCarry] with
##   [member GSPropCarry.toys] set, which does it for a game already riding props);
## - on a client: [member authoritative] false, and [method GSPropBody.show_state] from its own
##   replicated entity per toy (the state is [method GSPropBody.state_transform], `on`, `count`);
## - [signal sound] into its audio, with [GSPropBodySounds]' rows in its catalogue.

var _now: float = 0.0
var _rested: Dictionary = {}
var _calm: Dictionary = {}
var _footprints: StaticBody3D = null
var _grid: Dictionary = {}
var _grid_cell: float = 8.0
var _grid_frame: int = -1
## Whether [member _grid_frame] is of the kernel's look at the toys rather than of [member _grid].
var _grid_in_kernel: bool = false
var _rules_connected: bool = false
var _senses := GSPropBodySenses.new()
var _push := GSPropBodyPush.new(_calm, _rested)
var _swings: GSPropBodySwings = null
## The bouncers and pads, listed when [method launch_for] is first asked after a change.
var _launchers: Array[GSPropBody] = []
var _launchers_of: int = -1


## The placement format, normalised: `{toy, at, yaw, links, on?}`, or empty when it is not one.
static func normal_placement(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var p := raw as Dictionary
	if not p.has("toy") or not p.has("at"):
		return {}
	var at: Variant = p["at"]
	if not (at is Array) or (at as Array).size() < 3:
		return {}
	var out := {
		"toy": str(p["toy"]),
		"at": [snappedf(float(at[0]), 0.001), snappedf(float(at[1]), 0.001), snappedf(float(at[2]), 0.001)],
		"yaw": snappedf(float(p.get("yaw", 0.0)), 0.01),
	}
	var links: Array = []
	for raw_link: Variant in p.get("links", []):
		links.append(int(raw_link))
	if not links.is_empty():
		out["links"] = links
	if p.has("on"):
		out["on"] = bool(p["on"])
	return out


## Builds every toy in [param placements] (normalised or not). Clears what was there, unless
## [member reuse_toys]: then each loose toy whose index and definition match is moved home
## instead ([method GSPropBody.reset_home]).
func build(placements: Array) -> GSResult:
	var keep: Array[GSPropBody] = []
	if reuse_toys:
		keep = toys.duplicate()
		toys.clear()
	clear()
	if catalogue == null:
		catalogue = GSPropBodyCatalogue.stock()
	if not _rules_connected and rules != null:
		var _c := rules.changed.connect(_on_rules_changed)
		_rules_connected = true
	if not is_inside_tree():
		for left in keep:
			_free_toy(left)
		return GSResult.fail(GSError.CODE_STATE, "a toy box builds in the tree")

	for raw: Variant in placements:
		var placement := normal_placement(raw)
		if placement.is_empty():
			continue
		var def := catalogue.get_def(StringName(placement["toy"]))
		if def.is_empty():
			if not missing.has(placement["toy"]):
				missing.append(placement["toy"])
			continue
		var at: Array = placement["at"]
		var home := Transform3D(Basis(Vector3.UP, deg_to_rad(float(placement["yaw"]))), Vector3(float(at[0]), float(at[1]), float(at[2])))
		var i := toys.size()
		if i < keep.size() and not placement.has("links") and _reusable(keep[i], def):
			keep[i].reset_home(placement, home)
			toys.append(keep[i])
			keep[i] = null
			_grid_frame = -1
			_launchers_of = -1
			continue
		var toy := GSPropBody.new()
		toy.name = "Toy%d" % i
		toy.index = i
		toy.authoritative = authoritative
		toy.draw = draw
		toy.gravity = gravity
		toy.transform = home
		_free_toy(keep[i] if i < keep.size() else null)
		add_child(toy)
		toy.build(def, placement, _layers())
		_swing(toy)
		toy.link_fn = _flip
		var _s := toy.sound.connect(_on_toy_sound)
		toys.append(toy)
		_grid_frame = -1
		_launchers_of = -1

	for left in keep:
		_free_toy(left)
	_build_footprints()
	_on_rules_changed()
	if not missing.is_empty():
		GSLog.warn(CHANNEL, "a map names toys this catalogue does not have; they are left out", {"missing": ", ".join(missing)})
	return GSResult.success(toys.size())


const CHANNEL := "gs_props.toys"


## Adds one toy of catalogue [param id] at [param at] while the map runs. Its index is past
## the built ones, so index-paired clients keep such toys apart. Null when the id is unknown
## or the box is not in the tree.
func add_toy(id: StringName, at: Vector3, yaw: float = 0.0, p_def: Dictionary = {}) -> GSPropBody:
	if catalogue == null:
		catalogue = GSPropBodyCatalogue.stock()
	var def := p_def if not p_def.is_empty() else catalogue.get_def(id)
	if def.is_empty() or not is_inside_tree():
		return null
	var placement := {"toy": str(id), "at": [at.x, at.y, at.z], "yaw": yaw}
	var toy := GSPropBody.new()
	toy.name = "Toy%d" % toys.size()
	toy.index = toys.size()
	toy.authoritative = authoritative
	toy.draw = draw
	toy.gravity = gravity
	toy.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), at)
	add_child(toy)
	toy.build(def, placement, _layers())
	_swing(toy)
	var _s := toy.sound.connect(_on_toy_sound)
	toys.append(toy)
	_launchers_of = -1
	return toy


## Takes [param toy] out of the box and frees it. The indexes of the toys after it move down.
func remove_toy(toy: GSPropBody) -> void:
	var at := toys.find(toy)
	if at < 0:
		return
	_push.take_back()
	toys.remove_at(at)
	_grid_frame = -1
	_launchers_of = -1
	_rested.erase(toy)
	_calm.erase(toy)
	for i in range(at, toys.size()):
		if is_instance_valid(toys[i]):
			toys[i].index = i
	_free_toy(toy)


## Whether [param t], built for this box before, can be [param def]'s toy again: the box's
## ends and layers unchanged, and the toy one [method GSPropBody.can_reset_home] moves.
func _reusable(t: GSPropBody, def: Dictionary) -> bool:
	return t != null and is_instance_valid(t) and t.get_parent() == self and t.authoritative == authoritative \
		and t.draw == draw and t.gravity == gravity and t.layers == _layers() and t.can_reset_home(def)


## A toy on a hinge is swung by [GSPropBodySwings], after the toys in the tree.
func _swing(t: GSPropBody) -> void:
	if not t._driven or not authoritative:
		return
	if _swings == null:
		_swings = GSPropBodySwings.new()
		add_child(_swings, false, Node.INTERNAL_MODE_BACK)
	_swings.take(t)


func _layers() -> Dictionary:
	return {
		"loose_layer": loose_layer, "loose_mask": loose_mask,
		"solid_layer": solid_layer, "solid_mask": solid_mask,
	}


## Out of the tree now (its name is free for the next toy), freed at the end of the frame. A Variant
## parameter: a toy the game freed itself is a freed object, which a typed parameter refuses.
func _free_toy(toy_ref: Variant) -> void:
	if toy_ref == null or not is_instance_valid(toy_ref):
		return
	var t := toy_ref as GSPropBody
	if t != null and _swings != null:
		_swings.drop(t)
	if t != null and t.get_parent() == self:
		remove_child(t)
		t.queue_free()


func clear() -> void:
	for toy in toys:
		_free_toy(toy)
	toys.clear()
	_grid_frame = -1
	_launchers_of = -1
	_push.unsettle()
	_rested.clear()
	_calm.clear()
	missing.clear()
	if _footprints != null:
		remove_child(_footprints)
		_footprints.queue_free()
		_footprints = null


func count() -> int:
	return toys.size()


func toy(index: int) -> GSPropBody:
	if index < 0 or index >= toys.size() or not is_instance_valid(toys[index]):
		return null
	return toys[index]


func _build_footprints() -> void:
	if footprint_layer == 0:
		return
	_footprints = StaticBody3D.new()
	_footprints.name = "Footprints"
	_footprints.collision_layer = footprint_layer
	_footprints.collision_mask = 0
	# Never in the physics space: a baker parses the shapes off the nodes, and a game's shot
	# with every bit in its mask would otherwise stop on a two-metre box nobody can see.
	_footprints.disable_mode = CollisionObject3D.DISABLE_MODE_REMOVE
	_footprints.process_mode = Node.PROCESS_MODE_DISABLED
	add_child(_footprints)
	for t in toys:
		if not is_instance_valid(t):
			continue
		var box := t.footprint()
		if box.size == Vector3.ZERO:
			continue
		var shape := BoxShape3D.new()
		shape.size = box.size
		var node := CollisionShape3D.new()
		node.shape = shape
		node.transform = t.transform * Transform3D(Basis.IDENTITY, box.get_center())
		_footprints.add_child(node)


## The bodies a bot's walkable mesh should be baked round: one static body of boxes, one per
## toy that stands in the way (a swing's sweep, a see-saw, a roundabout, a trampoline). Never
## the loose toys, which a person walks through and pushes. Out of the physics space, so no
## ray or body ever meets them; none while `sv_physprops` is 0.
func nav_bodies() -> Array:
	return [_footprints] if _footprints != null and (rules == null or rules.enabled) else []


# --- The server's tick ------------------------------------------------------------

## Whether [param toy] has lain still anywhere since it was added (a drop over a pit has not).
func has_rested(toy: GSPropBody) -> bool:
	return _push.has_rested(toy) if _push.holds_rests() else _rested.has(toy)


## Whether [param t] is lost this tick, and the lost mode applied to it if so. A toy that has
## been nearly still for 0.3 s counts as resting where it is.
func _lost(t: GSPropBody, delta: float) -> bool:
	var at := t.body.global_position
	var rested: Variant = _rested.get(t)
	var below := at.y < kill_y or not at.is_finite()
	if fall_limit > 0.0:
		var floor_y: float = (rested as Vector3).y if rested is Vector3 else t.rest.origin.y
		below = below or at.y < floor_y - fall_limit
	if not below:
		var slow := t.body.linear_velocity.length_squared() < 0.04
		var calm: float = (float(_calm.get(t, 0.0)) + delta) if slow else 0.0
		_calm[t] = calm
		if calm >= 0.3:
			_rested[t] = at
		return false
	lost.emit(t)
	if not is_instance_valid(t) or toys.find(t) < 0:
		return true
	if lost_mode == LostMode.REMOVE:
		remove_toy(t)
		return true
	_calm.erase(t)
	if lost_mode == LostMode.LAST_REST and rested is Vector3:
		var spot := Transform3D(t.rest.basis, rested as Vector3)
		t.body.linear_velocity = Vector3.ZERO
		t.body.angular_velocity = Vector3.ZERO
		PhysicsServer3D.body_set_state(t.body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, spot)
		t.body.global_transform = spot
		t.body.sleeping = true
	else:
		t.reset()
		_rested.erase(t)
	return true

## Whether [param t] sleeps where it was recorded at rest, so _lost and the awake cap would do
## nothing for it this tick.
func _settled(t: GSPropBody) -> bool:
	_push.take_back()
	if t._driven or float(_calm.get(t, 0.0)) < 0.3:
		return false
	var at := t.body.global_position
	return at.y >= kill_y and _rested.get(t) == at


## One tick on the server: the clock, the lost toys sent home, and the awake cap.
func advance(delta: float) -> void:
	_now += delta
	_grid_frame = -1
	if not authoritative or not rules.enabled:
		return
	var cap := rules.cap()
	var awake := _tend(delta, cap)
	if awake.size() <= cap:
		return
	# The longest untouched sleep first, and among those the slowest, so a ball in flight is
	# the last to be stopped.
	awake.sort_custom(func(a: GSPropBody, b: GSPropBody) -> bool:
		if a.touched_at != b.touched_at:
			return a.touched_at < b.touched_at
		return a.body.linear_velocity.length_squared() < b.body.linear_velocity.length_squared())
	for i in range(awake.size() - cap):
		var t := awake[i]
		t.body.linear_velocity = Vector3.ZERO
		t.body.angular_velocity = Vector3.ZERO
		t.body.sleeping = true


## Every toy's rest and sleep this tick, and the lost ones sent home. The toys awake after it, or none when GameSpice
## Sim counts no more than [param cap].
func _tend(delta: float, cap: int) -> Array[GSPropBody]:
	var awake: Array[GSPropBody] = []
	var by_kernel := _push.ready_for(self, GSPropBodyBox)
	if by_kernel and _push.tend(toys, delta, kill_y, fall_limit, sleep_after, cap, awake):
		return awake
	for node: Variant in (_push.stirring(toys, kill_y) if by_kernel else toys.duplicate()):
		if not is_instance_valid(node):
			continue
		var t: GSPropBody = node
		if t.body == null:
			continue
		if t.body.sleeping and _settled(t):
			if by_kernel:
				_push.settle(t)
			continue
		if _lost(t, delta):
			if by_kernel:
				_push.stir(node)
			continue
		if t.awake():
			if sleep_after > 0.0:
				var slow := t.body.linear_velocity.length_squared() < 0.0025 and t.body.angular_velocity.length_squared() < 0.01
				t.still_for = t.still_for + delta if slow else 0.0
				if t.still_for >= sleep_after:
					t.still_for = 0.0
					t.body.linear_velocity = Vector3.ZERO
					t.body.angular_velocity = Vector3.ZERO
					t.body.sleeping = true
					continue
			awake.append(t)
	return awake


## Toys simulating now.
func awake_count() -> int:
	var n := 0
	for t in toys:
		if not is_instance_valid(t):
			continue
		if t.awake():
			n += 1
	return n


## A person's capsule this tick: whatever loose toy it walks into is pushed, a roundabout's rim
## turned. Server side. Returns how many it moved.
func push_from(feet: Vector3, velocity: Vector3, radius: float, height: float) -> int:
	if not authoritative or not rules.enabled:
		return 0
	var n := 0
	var push_scale := rules.push_scale
	if _kernel_ready():
		for found in _push.push(feet, velocity, radius, height, push_scale):
			if _reached(found, feet, velocity, radius, height):
				n += 1
		return n
	for i in _candidates(feet):
		var t: GSPropBody = toys[i]
		if not is_instance_valid(t) or not t.pushable or t.body == null:
			continue
		var reach := 4.0 + t._radius
		var r2 := reach * reach
		var d := t.global_position - feet
		if d.length_squared() >= r2:
			d = t.body.global_position - feet
			if d.length_squared() >= r2:
				continue
		if t.push_from(feet, velocity, radius, height, push_scale):
			t.touched_at = _now
			n += 1
	return n


## [method push_from] for everybody at once, in order: one call a tick for the whole roster. [param radii] and
## [param heights] shorter than the people repeat their last entry, so one entry is everybody's. Returns how many
## pushes it gave. API 15.
func push_all(feet: PackedVector3Array, velocities: PackedVector3Array, radii: PackedFloat64Array, heights: PackedFloat64Array) -> int:
	if not authoritative or not rules.enabled or radii.is_empty() or heights.is_empty():
		return 0
	var n := 0
	if not _push.walks_itself(self, GSPropBodyBox) and _kernel_ready():
		var found := _push.push_all(feet, velocities, radii, heights, rules.push_scale)
		for k in range(0, found.size(), 2):
			var who := found[k + 1]
			if _reached(found[k], feet[who], velocities[who], radii[mini(who, radii.size() - 1)], heights[mini(who, heights.size() - 1)]):
				n += 1
		return n
	for i in mini(feet.size(), velocities.size()):
		n += push_from(feet[i], velocities[i], radii[mini(i, radii.size() - 1)], heights[mini(i, heights.size() - 1)])
	return n


## Whether GameSpice Sim finds the toys, looked at once this physics frame.
func _kernel_ready() -> bool:
	var by_kernel := _push.ready_for(self, GSPropBodyBox)
	if by_kernel != _grid_in_kernel:
		_grid_in_kernel = by_kernel
		_grid_frame = -1
	if not by_kernel:
		return false
	var frame := Engine.get_physics_frames()
	if frame != _grid_frame:
		_push.refresh(toys)
		_grid_frame = frame
	return true


## A toy the kernel [param found] for a person: pushed there, or (below 0) by its own script now. Whether it moved.
func _reached(found: int, feet: Vector3, velocity: Vector3, radius: float, height: float) -> bool:
	var i := found if found >= 0 else -1 - found
	if i >= toys.size() or not is_instance_valid(toys[i]):
		return found >= 0
	var t := toys[i]
	if found < 0 and not (t.pushable and t.body != null and _near(t, feet, 4.0) and t.push_from(feet, velocity, radius, height, rules.push_scale)):
		return false
	t.touched_at = _now
	return true


## Toy indices (ascending) whose node or body lies in the 3x3 cells round [param at]. The grid is
## rebuilt once per physics frame, so its cost is per tick, not per player.
func _candidates(at: Vector3) -> Array:
	var frame := Engine.get_physics_frames()
	if frame != _grid_frame:
		_rebuild_grid()
		_grid_frame = frame
	var cx := floori(at.x / _grid_cell)
	var cz := floori(at.z / _grid_cell)
	var out: Array = []
	for x in range(cx - 1, cx + 2):
		for z in range(cz - 1, cz + 2):
			var cell: Variant = _grid.get(Vector2i(x, z))
			if cell != null:
				out.append_array(cell)
	if out.size() > 1:
		out.sort()
		var w := 1
		for r in range(1, out.size()):
			if out[r] != out[w - 1]:
				out[w] = out[r]
				w += 1
		out.resize(w)
	return out


func _rebuild_grid() -> void:
	var cell := 8.0
	for t in toys:
		if is_instance_valid(t):
			cell = maxf(cell, 4.0 + t._radius)
	_grid_cell = cell
	_grid.clear()
	for i in range(toys.size()):
		var t := toys[i]
		if not is_instance_valid(t) or t.body == null:
			continue
		var a := Vector2i(floori(t.global_position.x / cell), floori(t.global_position.z / cell))
		var b := Vector2i(floori(t.body.global_position.x / cell), floori(t.body.global_position.z / cell))
		_grid_put(a, i)
		if b != a:
			_grid_put(b, i)


func _grid_put(key: Vector2i, i: int) -> void:
	var cell: Variant = _grid.get(key)
	if cell == null:
		_grid[key] = [i]
	else:
		cell.append(i)


## [method push_from] without the prefilter, the reference the suite compares it with.
func push_from_unfiltered(feet: Vector3, velocity: Vector3, radius: float, height: float) -> int:
	if not authoritative or not rules.enabled:
		return 0
	var n := 0
	for t in toys:
		if not is_instance_valid(t):
			continue
		if t.body != null and _near(t, feet, 4.0) and t.push_from(feet, velocity, radius, height, rules.push_scale):
			t.touched_at = _now
			n += 1
	return n


## [method stand_on] for everybody whose feet are on something, in one call a tick. How many toys took weight.
func stand_all(feet: PackedVector3Array, mass: float) -> int:
	if not authoritative or not rules.enabled or feet.is_empty() or not _kernel_ready():
		return 0
	var n := 0
	var found := _push.bearing_all(feet)
	for k in range(0, found.size(), 2):
		var t: GSPropBody = toys[found[k]]
		var at := feet[found[k + 1]]
		if is_instance_valid(t) and t.body != null and _near(t, at, 3.0) and t.stand_on(at, mass, gravity):
			t.touched_at = _now
			n += 1
	return n


## A person of [param mass] kg standing at [param feet] this tick. Server side.
func stand_on(feet: Vector3, mass: float) -> int:
	if not authoritative or not rules.enabled:
		return 0
	var n := 0
	var near: Array = Array(_push.bearing(feet)) if _kernel_ready() else _candidates(feet)
	for i: int in near:
		var t: GSPropBody = toys[i]
		if is_instance_valid(t) and t.body != null and _near(t, feet, 3.0) and t.stand_on(feet, mass, gravity):
			t.touched_at = _now
			n += 1
	return n


## [method stand_on] without the grid, the reference the suite compares it with.
func stand_on_unfiltered(feet: Vector3, mass: float) -> int:
	if not authoritative or not rules.enabled:
		return 0
	var n := 0
	for t in toys:
		if is_instance_valid(t) and t.body != null and _near(t, feet, 3.0) and t.stand_on(feet, mass, gravity):
			t.touched_at = _now
			n += 1
	return n


static func _near(t: GSPropBody, at: Vector3, reach: float) -> bool:
	return t.global_position.distance_squared_to(at) < (reach + t._radius) * (reach + t._radius) \
		or t.body.global_position.distance_squared_to(at) < (reach + t._radius) * (reach + t._radius)


## The velocity a bouncer or pad under [param feet] throws a person at, and which toy:
## `{velocity, index}`, or empty. A pure function of the placements, for both ends' movement.
func launch_for(feet: Vector3, velocity: Vector3) -> Dictionary:
	if not rules.enabled:
		return {}
	if _launchers_of != toys.size():
		_launchers.assign(toys.filter(func(t: Variant) -> bool:
			return is_instance_valid(t) and ((t as GSPropBody).kind == &"bouncer" or (t as GSPropBody).kind == &"pad")))
		_launchers_of = toys.size()
	for t in _launchers:
		if not is_instance_valid(t):
			continue
		if t.global_position.distance_squared_to(feet) > 9.0:
			continue
		var out := t.launch_for(feet, velocity)
		if out != Vector3.INF:
			return {"velocity": out, "index": t.index}
	return {}


## A person standing at [param feet] on a turning roundabout this tick: how far it carries them
## and turns them, `{offset, yaw, index}`, or empty. [param ground_id] is the motor's collider
## underfoot (`GSFpsState.ground_id`); 0 looks for a roundabout under the feet instead. Both
## ends, in the movement after the move, like [method launch_for]: a client carries its own
## player at the spin it measured from the server's poses.
func carry_for(feet: Vector3, delta: float, ground_id: int = 0) -> Dictionary:
	if not rules.enabled or toys.is_empty():
		return {}
	if ground_id != 0:
		var t := toy_of(instance_from_id(ground_id))
		if t == null or t.kind != &"spinner":
			return {}
		return _carried(t, feet, delta)
	for t in toys:
		if not is_instance_valid(t):
			continue
		if t.kind == &"spinner" and t.global_position.distance_squared_to(feet) < 9.0:
			var out := _carried(t, feet, delta)
			if not out.is_empty():
				return out
	return {}


static func _carried(t: GSPropBody, feet: Vector3, delta: float) -> Dictionary:
	var out := t.carry(feet, delta)
	if not out.is_empty():
		out["index"] = t.index
	return out


## A person was thrown by toy [param index]: its count goes up, which is what every client hears.
## Server side.
func launched(index: int) -> void:
	var t := toy(index)
	if t != null and authoritative:
		t._bump_count()
		t.touched_at = _now


## The usable toy along a ray from [param origin], within [param reach], nothing solid between;
## -1 for none. Works on a client too (the frozen bodies are still there), for the prompt.
func aimed(origin: Vector3, direction: Vector3, reach: float = 2.2) -> int:
	if not rules.enabled or toys.is_empty() or not is_inside_tree():
		return -1
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction.normalized() * reach, aim_mask)
	query.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return -1
	var t := toy_of(hit.get("collider"))
	return t.index if t != null and t.usable() else -1


## The toy a collider belongs to, or null.
static func toy_of(collider: Variant) -> GSPropBody:
	if collider is Object and is_instance_valid(collider) and (collider as Object).has_meta(&"gs_prop_toy"):
		var t: Variant = (collider as Object).get_meta(&"gs_prop_toy")
		return t as GSPropBody if t is GSPropBody else null
	return null


## Toy [param index] used by somebody at [param origin] looking along [param direction].
## Server side. True when it did something.
func use(index: int, origin: Vector3, direction: Vector3) -> bool:
	var t := toy(index)
	if t == null or not authoritative or not rules.enabled:
		return false
	if not t.use(origin, direction):
		return false
	t.touched_at = _now
	used.emit(index)
	return true


## A shot or a blast at [param point] hitting [param collider]: the toy it belongs to is pushed.
## Server side. The toy's index, or -1.
func hit(collider: Object, point: Vector3, direction: Vector3, impulse: float) -> int:
	var t := toy_of(collider)
	if t == null or not authoritative or not rules.enabled or not t.hit(point, direction, impulse):
		return -1
	t.touched_at = _now
	return t.index


## How hard a shot pushes a toy, from its damage: the speed it would give a toy of up to
## [constant SHOT_MASS_CAP] kg. A pistol's 25 sends a beach ball off at 5 m/s, a heavy rifle's
## 60 at the 9 m/s cap; a barrel, at the mass cap, takes a quarter of that. A bullet's real
## momentum would barely move a ball, and a damage-sized impulse sent one off at 40 m/s.
const SHOT_SPEED_PER_DAMAGE := 0.2
const SHOT_SPEED_MIN := 1.5
const SHOT_SPEED_MAX := 9.0
const SHOT_MASS_CAP := 3.0


## A shot that did [param damage] hitting [param collider] at [param point] along
## [param direction]: [method hit] with the push its damage is worth. Server side. The toy's
## index, or -1 when the collider is not a toy's (so a game's hit scan calls it first and falls
## through to its own damage). A shot bell rings.
func shot(collider: Object, point: Vector3, direction: Vector3, damage: float) -> int:
	var t := toy_of(collider)
	if t == null or damage <= 0.0:
		return -1
	var speed := clampf(damage * SHOT_SPEED_PER_DAMAGE, SHOT_SPEED_MIN, SHOT_SPEED_MAX)
	return hit(collider, point, direction, speed * _shot_mass(t))


## A shot from [param origin] along [param direction], [param reach] metres: the first toy on it
## is pushed as [method shot] pushes, unless something on [param wall_mask] (the level) stops
## the ray first. For a game whose own hit scan never meets a toy (an analytic trace, or a mask
## without the toys' layers) and which lets the shot go on to whoever is behind the ball, so a
## toy is never cover. Server side. The toy's index, or -1.
func shot_along(origin: Vector3, direction: Vector3, reach: float, damage: float, wall_mask: int = 0) -> int:
	if not authoritative or not rules.enabled or toys.is_empty() or not is_inside_tree() or reach <= 0.0:
		return -1
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction.normalized() * reach, wall_mask | loose_layer | solid_layer)
	query.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return -1
	return shot(hit.get("collider"), hit.get("position"), direction, damage)


## The mass a push is reckoned for: the toy's, up to the cap, and something for a fixed toy
## (a bell weighs nothing in the catalogue, and a push of nothing is refused).
static func _shot_mass(t: GSPropBody) -> float:
	return clampf(float(t.def.get("mass", 1.0)), 0.25, SHOT_MASS_CAP)


## A blast at [param at]: every moving toy within [param radius] is pushed away from it, at up to
## [param speed] m/s at the centre and nothing at the edge, whatever it weighs, unless
## [member blast_sight] says something is in the way. Server side. How many it moved.
func blast(at: Vector3, radius: float, speed: float) -> int:
	if not authoritative or not rules.enabled or radius <= 0.0:
		return 0
	var n := 0
	for t in toys:
		if not is_instance_valid(t):
			continue
		if t.body == null:
			continue
		var from := t.body.global_position - at
		var dist := from.length()
		if dist > radius:
			continue
		var away := (from / dist) if dist > 0.01 else Vector3.UP
		# Up a little as well, or a blast on the ground slides a ball along it.
		away = (away + Vector3(0, 0.35, 0)).normalized()
		# The whole speed whatever the toy weighs: a blast throws a barrel as it throws a ball,
		# where a bullet (the mass cap in [method shot]) barely moves one.
		var push := speed * (1.0 - dist / radius) * maxf(float(t.def.get("mass", 1.0)), 0.25)
		if push <= 0.0 or (blast_sight.is_valid() and not blast_sight.call(at, t.body.global_position)):
			continue
		if t.hit(t.body.global_position, away, push):
			t.touched_at = _now
			n += 1
	return n


func _flip(index: int) -> Variant:
	var t := toy(index)
	return t.flip() if t != null else null


## Every toy home, still and asleep: a round's start. Server side.
func reset() -> void:
	for t in toys:
		if not is_instance_valid(t):
			continue
		t.reset()


# --- Drawing ------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if draw and authoritative and rules.enabled:
		_senses.run(toys, delta)


func _process(delta: float) -> void:
	if draw and not authoritative and rules.enabled:
		_senses.run(toys, delta)


func _on_toy_sound(id: StringName, at: Vector3, strength: float) -> void:
	sound.emit(id, at, strength)


## `sv_physprops 0` takes every toy out of the world (no body, nothing drawn) on every end that
## follows the rules, and 1 puts them back where they were.
func _on_rules_changed() -> void:
	var on := rules == null or rules.enabled
	for t in toys:
		if not is_instance_valid(t):
			continue
		t.visible = on
		t.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


func describe() -> Dictionary:
	return {
		"toys": toys.size(), "awake": awake_count(), "cap": rules.cap() if rules != null else 0,
		"enabled": rules.enabled if rules != null else true, "authoritative": authoritative,
		"missing": ", ".join(missing),
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	for t in toys:
		if not is_instance_valid(t):
			continue
		var d := t.describe()
		out.append("%d %s %s%s%s" % [t.index, d["id"], d["at"], " awake" if d["awake"] else "", " on" if d["on"] else ""])
	return out
