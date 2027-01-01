class_name GSPropBody
extends "gs_prop_toy_parts.gd"

## One toy on a map, built from a [GSPropBodyCatalogue] definition by a [GSPropBodyBox]: its
## bodies, its joints, how it is drawn, and what a push, a use, a shot or a person standing on
## it does to it.
##
## [b]The server's physics, a client's picture.[/b] On the authoritative end the moving part is
## a real [RigidBody3D] (with its joint or its axis locks); on a client it is the same body
## frozen kinematic and posed from the replicated state ([method show_state]), so a person
## standing on a see-saw on a client stands on the plank the server tipped. Godot's rigid-body
## solver is not the same on two machines, so nothing here is predicted (GameSpice Props'
## spawning.md).
##
## [b]A person is not a rigid body.[/b] A character motor slides along a rigid body without
## pushing it, so what a person does to a toy is said by the game every tick, for everybody at once:
## [method GSPropBodyBox.push_all] (walking into it) and [method GSPropBodyBox.stand_all] (weight on a plank), both in
## GameSpice Sim; and as it happens: [method use] (the use key), [method hit] (a shot). A toy whose script defines
## `push_from(feet, velocity, radius, height, scale) -> bool` or `stand_on(feet, mass, gravity) -> bool` is asked that
## instead, and answers whether it moved. The loose kinds are on a layer people do not collide
## with at all, so a ball rolls away from a person's shins instead of being a wall in the way.


## GameSpice Sim's half: what a use, a shot, a throw, a ride and a replicated state do. A toy's script may still define
## `_wake`, `_nudge(point, velocity)`, `_pivot_global`, `_bump_count`, `_set_on(on)`, `_flip_links`, `_spin_by(rim_speed)`,
## `_world_spin` or `_measure_spin(turned, delta)`, and is asked that instead.
static var _native: RefCounted = GSNativeHooks.make(&"GSSimPropToy", "toys are not used, shot, thrown off or posed")


## Builds it under this node, which is already in the tree and placed. [param p_layers] holds
## `loose_layer`, `loose_mask`, `solid_layer`, `solid_mask` (bits; the game's layout's).
func build(p_def: Dictionary, p_placement: Dictionary, p_layers: Dictionary) -> void:
	def = p_def
	placement = p_placement
	layers = p_layers
	kind = StringName(def.get("kind", &"ball"))
	_size = def.get("size", Vector3.ONE)
	_damp = float(def.get("angular_damp", 0.2))
	_mass = float(def.get("mass", 1.0))
	on = bool(placement.get("on", def.get("on", false)))
	for raw: Variant in placement.get("links", []):
		links.append(int(raw))

	if draw:
		_visual = Node3D.new()
		_visual.name = "Look"
		add_child(_visual)

	match kind:
		&"ball": _build_ball()
		&"pin": _build_pin()
		&"barrel": _build_barrel()
		&"crate": _build_crate()
		&"tyre": _build_tyre()
		&"bag": _build_bag()
		&"swing": _build_swing()
		&"seesaw": _build_seesaw()
		&"spinner": _build_spinner()
		&"wobble": _build_wobble()
		&"bouncer": _build_bouncer()
		&"pad": _build_pad()
		&"switch": _build_switch()
		&"lamp": _build_lamp()
		&"fountain": _build_fountain()
		&"horn": _build_horn()
		&"bell": _build_bell()
	pushable = kind == &"spinner" or GSPropBodyCatalogue.LOOSE.has(kind)

	if body != null:
		rest = body.global_transform
		_body_local = global_transform.affine_inverse() * rest
		if kind == &"tyre" and authoritative and not _driven:
			# A map hangs a stood wheel a little above its floor; dropped, it tips and rolls away.
			get_tree().physics_frame.connect(_sleep_at_start, CONNECT_ONE_SHOT)
		if not authoritative and not _driven:
			# Drawn, never simulated: posed from snapshots, still something to stand on.
			body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
			body.freeze = true
	_show_on()


## Which of the angles this kind turns through. Read when it is built.
# hot-script: hook a game may override it: read once when a toy is registered. Per-tick work here: WRITE IT IN RUST.
func _axes() -> Vector3:
	match kind:
		&"swing": return Vector3(1, 0, 0)
		&"seesaw": return Vector3(0, 0, 1)
		&"spinner": return Vector3(0, 1, 0)
		&"bag", &"wobble": return Vector3(1, 0, 1)
	return Vector3.ZERO


func _turn() -> Basis:
	return Basis(Vector3.UP, _angle.y) * Basis(Vector3.RIGHT, _angle.x) * Basis(Vector3.BACK, _angle.z)


func _pose() -> void:
	var turn := _turn()
	body.transform = Transform3D(turn, _pivot + turn * _hang)


func usable() -> bool:
	return str(def.get("use", "")) != ""


## The prompt for the use key: "Kick the beach ball", "Switch off the lamp".
func prompt() -> String:
	var verb := str(def.get("use", ""))
	if verb == "":
		return ""
	var name_of := str(def.get("name", "toy"))
	if kind in [&"lamp", &"fountain"]:
		return "%s %s the %s" % [verb, "off" if on else "on", name_of]
	return "%s the %s" % [verb, name_of]


## The use key on it, by somebody at [param origin] looking along [param direction]. Server
## side. True when it did something.
func use(origin: Vector3, direction: Vector3) -> bool:
	return _native != null and _native.use_toy(self, origin, direction)


## `func(index: int) -> bool`: flips the box's toy [param index] and says whether it is on now.
## The box hands every switch this.
var link_fn: Callable = Callable()
## The definition's angular damping and mass, read once in [method build] for the physics tick.
var _damp: float = 0.2
var _mass: float = 1.0


## Flipped by a switch. Returns whether it is on now.
func flip() -> bool:
	return _native != null and _native.flip(self)


## A shot or a blast: [param impulse] N·s along [param direction] at [param point]. Server side.
func hit(point: Vector3, direction: Vector3, impulse: float) -> bool:
	return _native != null and _native.hit(self, point, direction, impulse)


## A bouncer or a pad under somebody at [param feet] moving at [param velocity]: the velocity it
## throws them at, or [code]Vector3.INF[/code] when it does not. A pure function of where the
## toy stands, so a predicting client throws its own player on the same tick the server does.
func launch_for(feet: Vector3, velocity: Vector3) -> Vector3:
	return _native.launch_for(self, feet, velocity) if _native != null else Vector3.INF


## Its footprint in its own frame: where a bot's walkable mesh should not go. Empty for a
## loose toy, which a person walks through and pushes. At least two metres tall, so a baker
## never takes a low one (a pad, a trampoline) for a step it can climb onto.
func footprint() -> AABB:
	var box := _footprint()
	if box.size != Vector3.ZERO:
		box.size.y = maxf(box.size.y, 2.0)
	return box


func _footprint() -> AABB:
	var s := _size
	match kind:
		&"bag": return AABB(Vector3(-1.0, 0, -0.6), Vector3(1.6, s.y + 1.6, 1.2))
		&"swing": return AABB(Vector3(-s.x * 0.5 - 0.1, 0, -1.4), Vector3(s.x + 0.2, s.y, 2.8))
		&"seesaw": return AABB(Vector3(-s.x * 0.5, 0, -s.z * 0.5 - 0.1), Vector3(s.x, s.y + 0.3, s.z + 0.2))
		&"spinner", &"bouncer", &"fountain": return AABB(Vector3(-s.x * 0.5, 0, -s.z * 0.5), Vector3(s.x, s.y + 0.3, s.z))
		&"wobble", &"pad": return AABB(Vector3(-s.x * 0.5, 0, -s.z * 0.5), Vector3(s.x, s.y + 0.1, s.z))
		&"switch", &"lamp", &"horn": return AABB(Vector3(-0.3, 0, -0.3), Vector3(0.6, s.y, 0.6))
		&"bell": return AABB(Vector3(-s.x * 0.5 - 0.1, 0, -0.3), Vector3(s.x + 0.2, s.y, 0.6))
	return AABB()


# --- State --------------------------------------------------------------------------

## Puts it back where the map has it, still, asleep. Server side; a round's start.
func reset() -> void:
	if _native != null:
		_native.reset(self)


## Where the moving part sits in this node's frame when built, for [method reset_home].
var _body_local: Transform3D = Transform3D.IDENTITY


## Whether [method reset_home] can stand in for a new toy of [param p_def]: one loose body, the same
## definition, no wires, nothing fixed. A driven or fixed kind is rebuilt.
func can_reset_home(p_def: Dictionary) -> bool:  # perf-lint: allow untyped_array compared with the untyped def a toy was built from
	return body != null and fixed == null and not _driven and links.is_empty() \
		and GSPropBodyCatalogue.LOOSE.has(kind) and p_def == def


## The same toy moved to [param p_placement] at [param at] (in the box's frame), home, still and
## asleep, with what it remembered of the last map forgotten: what a box does instead of a free
## and a new toy, which costs a new body in the physics space. Only when [method can_reset_home].
func reset_home(p_placement: Dictionary, at: Transform3D) -> void:  # perf-lint: allow untyped_array the untyped placement build() takes
	placement = p_placement
	count = 0
	touched_at = -INF
	_last_sense = Vector3.INF
	_last_velocity = Vector3.ZERO
	_sound_wait = 0.0
	_heard_count = 0
	_sent_home = true
	note_change()
	_shown_spin = Vector3.ZERO
	_shown_usec = -1
	transform = at
	rest = global_transform * _body_local
	if authoritative:
		reset()
		if kind == &"tyre" and not get_tree().physics_frame.is_connected(_sleep_at_start):
			get_tree().physics_frame.connect(_sleep_at_start, CONNECT_ONE_SHOT)
	else:
		on = bool(placement.get("on", def.get("on", false)))
		_show_on()
		body.global_transform = rest


# hot-script: runs once per loose toy, on its first physics frame
func _sleep_at_start() -> void:
	if body == null or not is_instance_valid(body) or not body.is_inside_tree():
		return
	# Jolt wakes a sleeper with nothing under it, so the wheel is lowered onto the floor first.
	var from := body.global_position
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * (_radius + 0.5), body.collision_mask & ~body.collision_layer)
	query.exclude = [body.get_rid()]
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var spot := body.global_transform
		spot.origin.y = float((hit["position"] as Vector3).y) + _radius * 0.97
		PhysicsServer3D.body_set_state(body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, spot)
		body.global_transform = spot
		rest = spot
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.sleeping = true


## Whether its moving part is simulating now. A driven kind (a swing, a see-saw) is never
## counted: it is an angle, not a body the solver carries.
func awake() -> bool:
	return body != null and not _driven and not body.freeze and not body.sleeping


## Whether a driven kind is moving.
func moving() -> bool:
	return _driven and _spin.length_squared() > 0.0004


## Where its moving part is, in world space: what a server replicates. Its own transform for a
## toy that does not move.
func state_transform() -> Transform3D:
	return body.global_transform if body != null else global_transform


## A replicated state, on a client: the moving part posed, and what is on and how often it was
## used, with the sound and the flourish when that changed.
##
## [param delta] is the time since the last state shown, for the spin a roundabout is measured
## turning at ([method surface_velocity]); left out, the wall clock's.
func show_state(position_now: Vector3, rotation_now: Quaternion, on_now: bool, count_now: int, delta: float = -1.0) -> void:
	if _native != null:
		_native.show_state(self, position_now, rotation_now, on_now, count_now, delta)


## A client's own reading of how fast a driven part is turning (world space, rad/s), from the
## poses it was shown: the spin itself is the server's and is not sent, and a person carried
## round a roundabout on a client is carried at this ([method carry]).
var _shown_spin: Vector3 = Vector3.ZERO
var _shown_basis: Basis = Basis.IDENTITY
var _shown_usec: int = -1


## How fast the moving part's surface moves at [param point] (world space): what a person
## standing on a roundabout is carried at. Zero for a toy that does not turn. On a client it is
## measured from the poses shown.
func surface_velocity(point: Vector3) -> Vector3:
	return _native.surface_velocity(self, point) if _native != null else Vector3.ZERO


## Where a person standing at [param feet] on this roundabout is carried in [param delta]
## seconds, and how far round they turn: `{offset, yaw}`, or empty when it is not a roundabout
## turning under them. A rotation about the hub, not the rim's speed along a tangent, which
## would walk a rider outwards a little every tick until they fell off. Only the roundabout: a
## see-saw's or a platform's tilt is followed by the motor's own ground snap.
func carry(feet: Vector3, delta: float) -> Dictionary:
	return _native.carry(self, feet, delta) if _native != null else {}


## Every frame (or tick) on an end that draws: the knock when the moving part stops short, and the press when the use count moved. [param delta] is the time since the last call.
## A box calls it only on the script path or when a toy's script overrides it: see [GSPropBodySenses].
func sense(delta: float) -> void:
	_hear_use()
	if body == null or delta <= 0.0:
		return
	_sound_wait -= delta
	var at := body.to_global(_sense_local)
	if _last_sense == Vector3.INF:
		_last_sense = at
		return
	var velocity := (at - _last_sense) / delta
	_last_sense = at
	var change := (velocity - _last_velocity).length()
	var before := _last_velocity.length()
	_last_velocity = velocity
	var id_hit: StringName = def.get("sound_hit", &"")
	if id_hit == &"" or _sound_wait > 0.0:
		return
	# A turn as sharp as a bounce, from a part that was moving: a knock. Gravity alone changes a
	# falling ball's speed by a third of a metre a tick, far under this.
	if change > 1.6 and before > 0.9:
		_sound_wait = 0.12
		knocked(at, clampf(change / 8.0, 0.15, 1.0))


func _hear_use() -> void:
	if count == _heard_count:
		return
	_heard_count = count
	var id: StringName = def.get("sound_use", &"")  # perf-lint: allow dynamic_call
	if id != &"":
		sound.emit(id, global_position + Vector3(0, _size.y * 0.6, 0), 1.0)
	_play_flourish()


## The moving part knocked into something at [param at], [param loudness] 0..1: plays the hit sound.
## The native and the script listener both end here, so an override sees every knock.
func knocked(at: Vector3, loudness: float) -> void:
	sound.emit(def.get("sound_hit", &""), at, loudness)  # perf-lint: allow dynamic_call


## The point on the moving part a knock is heard from.
func sense_point() -> Vector3:
	return _sense_local


## A [GSPropBodySenses] now watches this toy: it adds itself to [param changes] when it is used or sent
## home. What [method sense] remembered is dropped, so it starts afresh if it is called again.
func listen_for_changes(changes: Array[Node3D]) -> void:
	_changes = changes
	_changes_wanted = true
	_last_sense = Vector3.INF
	_last_velocity = Vector3.ZERO
	_sound_wait = 0.0
	if _sent_home or count != _heard_count:
		note_change()


## Plays the use heard since the last call. True when the toy was sent home as well.
func take_changes() -> bool:
	_changes_wanted = true
	var home := _sent_home
	_sent_home = false
	_hear_use()
	return home


func _show_on() -> void:
	if _native != null:
		_native.show_on(self)


func _play_flourish() -> void:
	if _flourish == null or not is_inside_tree():
		return
	var tween := create_tween()
	match kind:
		&"bouncer":
			tween.tween_property(_flourish, ^"position:y", _size.y - 0.22, 0.08)
			tween.tween_property(_flourish, ^"position:y", _size.y - 0.02, 0.25).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		&"bell":
			tween.tween_property(_flourish, ^"rotation:x", 0.5, 0.15)
			tween.tween_property(_flourish, ^"rotation:x", 0.0, 0.9).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		_:
			var start := _flourish.scale
			tween.tween_property(_flourish, ^"scale", start * 1.15, 0.08)
			tween.tween_property(_flourish, ^"scale", start, 0.3)


func describe() -> Dictionary:
	return {
		"index": index, "id": String(def.get("id", "")), "kind": String(kind),
		"at": state_transform().origin.snapped(Vector3.ONE * 0.01), "awake": awake(),
		"on": on, "count": count,
	}
