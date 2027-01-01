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

## GameSpice Sim's half: the clock, the rests, the losses, the pushes and the weights. A game's own native tick calls it
## directly, so [method advance], [method push_all] and the rest only forward to it.
var _native: RefCounted = GSNativeHooks.make(&"GSSimToyBox", "toys are not pushed, stood on, rested or sent home")
## The rules a person, a shot or a blast asks of the box, in GameSpice Sim too.
static var _rules_native: RefCounted = GSNativeHooks.make(&"GSSimPropToys", "toys are not used, shot, blasted, thrown off or ridden")
## The box's clock in seconds, which [member GSPropBody.touched_at] is on.
var _now: float:
	get: return _native.clock() if _native != null else 0.0
var _footprints: StaticBody3D = null
var _rules_connected: bool = false
var _senses := GSPropBodySenses.new()
var _swings: GSPropBodySwings = null
## The bouncers and pads, listed when [method launch_for] is first asked after a change.
var _launchers: Array[GSPropBody] = []
var _launchers_of: int = -1


func _ready() -> void:
	var ticker := _senses.ticker(self)
	if ticker != null:
		add_child(ticker, false, Node.INTERNAL_MODE_BACK)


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
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
func remove_toy(toy: GSPropBody) -> void:
	var at := toys.find(toy)
	if at < 0:
		return
	toys.remove_at(at)
	_launchers_of = -1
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
# hot-script: rules runs on an event: one toy taken away. Per-tick work here: WRITE IT IN RUST.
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
	_launchers_of = -1
	if _native != null:
		_native.forget()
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
	return _native != null and _native.rested(toy)


## One tick on the server: the clock, the toys at rest put to sleep, the lost toys told of ([signal lost]) and sent
## home, and the awake cap.
func advance(delta: float) -> void:
	if _native != null:
		_native.advance(self, delta)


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
	return _native.push_person(self, feet, velocity, radius, height) if _native != null else 0


## [method push_from] for everybody at once, in order: one call a tick for the whole roster. [param radii] and
## [param heights] shorter than the people repeat their last entry, so one entry is everybody's. Returns how many
## pushes it gave. A box that overrides [method push_from] is asked for each person. API 15.
func push_all(feet: PackedVector3Array, velocities: PackedVector3Array, radii: PackedFloat64Array, heights: PackedFloat64Array) -> int:
	return _native.push_people(self, feet, velocities, radii, heights) if _native != null else 0


## [method stand_on] for everybody whose feet are on something, in one call a tick. How many toys took weight.
func stand_all(feet: PackedVector3Array, mass: float) -> int:
	return _native.stand_people(self, feet, mass) if _native != null else 0


## A person of [param mass] kg standing at [param feet] this tick. Server side.
func stand_on(feet: Vector3, mass: float) -> int:
	return stand_all(PackedVector3Array([feet]), mass)


## The velocity a bouncer or pad under [param feet] throws a person at, and which toy:
## `{velocity, index}`, or empty. A pure function of the placements, for both ends' movement.
func launch_for(feet: Vector3, velocity: Vector3) -> Dictionary:
	return _rules_native.launch_for(self, feet, velocity) if _rules_native != null else {}


## A person standing at [param feet] on a turning roundabout this tick: how far it carries them
## and turns them, `{offset, yaw, index}`, or empty. [param ground_id] is the motor's collider
## underfoot (`GSFpsState.ground_id`); 0 looks for a roundabout under the feet instead. Both
## ends, in the movement after the move, like [method launch_for]: a client carries its own
## player at the spin it measured from the server's poses.
func carry_for(feet: Vector3, delta: float, ground_id: int = 0) -> Dictionary:
	return _rules_native.carry_for(self, feet, delta, ground_id) if _rules_native != null else {}


## A person was thrown by toy [param index]: its count goes up, which is what every client hears.
## Server side.
func launched(index: int) -> void:
	if _rules_native != null:
		_rules_native.launched(self, index)


## The usable toy along a ray from [param origin], within [param reach], nothing solid between;
## -1 for none. Works on a client too (the frozen bodies are still there), for the prompt.
func aimed(origin: Vector3, direction: Vector3, reach: float = 2.2) -> int:
	return _rules_native.aimed(self, origin, direction, reach) if _rules_native != null else -1


## The toy a collider belongs to, or null.
static func toy_of(collider: Variant) -> GSPropBody:
	return _rules_native.toy_of(collider) if _rules_native != null else null


## Toy [param index] used by somebody at [param origin] looking along [param direction].
## Server side. True when it did something.
func use(index: int, origin: Vector3, direction: Vector3) -> bool:
	return _rules_native != null and _rules_native.use_toy(self, index, origin, direction)


## A shot or a blast at [param point] hitting [param collider]: the toy it belongs to is pushed.
## Server side. The toy's index, or -1.
func hit(collider: Object, point: Vector3, direction: Vector3, impulse: float) -> int:
	return _rules_native.hit(self, collider, point, direction, impulse) if _rules_native != null else -1


## A shot that did [param damage] hitting [param collider] at [param point] along
## [param direction]: [method hit] with the push its damage is worth: 0.2 m/s a point, 1.5 to 9, for a
## toy of up to 3 kg, so a pistol's 25 sends a beach ball off at 5 m/s and a barrel hardly moves. Server side. The toy's
## index, or -1 when the collider is not a toy's (so a game's hit scan calls it first and falls
## through to its own damage). A shot bell rings.
func shot(collider: Object, point: Vector3, direction: Vector3, damage: float) -> int:
	return _rules_native.shot(self, collider, point, direction, damage) if _rules_native != null else -1


## A shot from [param origin] along [param direction], [param reach] metres: the first toy on it
## is pushed as [method shot] pushes, unless something on [param wall_mask] (the level) stops
## the ray first. For a game whose own hit scan never meets a toy (an analytic trace, or a mask
## without the toys' layers) and which lets the shot go on to whoever is behind the ball, so a
## toy is never cover. Server side. The toy's index, or -1.
func shot_along(origin: Vector3, direction: Vector3, reach: float, damage: float, wall_mask: int = 0) -> int:
	return _rules_native.shot_along(self, origin, direction, reach, damage, wall_mask) if _rules_native != null else -1


## A blast at [param at]: every moving toy within [param radius] is pushed away from it, at up to
## [param speed] m/s at the centre and nothing at the edge, whatever it weighs, unless
## [member blast_sight] says something is in the way. Server side. How many it moved.
func blast(at: Vector3, radius: float, speed: float) -> int:
	return _rules_native.blast(self, at, radius, speed) if _rules_native != null else 0


# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
func _flip(index: int) -> Variant:
	return _rules_native.flip(self, index) if _rules_native != null else null


## Every toy home, still and asleep: a round's start. Server side.
# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
func reset() -> void:
	if _rules_native != null:
		_rules_native.reset(self)


# --- Drawing ------------------------------------------------------------------------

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
