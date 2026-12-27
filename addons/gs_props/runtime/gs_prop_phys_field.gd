class_name GSPropPhysField
extends Node3D

## The physics props of a map: solid to people and shots, pushed, thrown by blasts, and barrels that blow up. One node a map,
## its space the map's. GameSpice Sim (GSSimPropField) does the work of a tick; without it [method available] is false and
## a game leaves its props static. See docs/phys-props.md.

## Prop [param id] blew up. The other props are dealt with already: the game harms people with its own explosion (credit
## [param by]) and shakes its camera. Told on a server and on a client, where [param by] is 0.
signal exploded(id: int, at: Vector3, damage: float, radius: float, force: float, by: int)
signal broke(id: int, at: Vector3, by: int)
## An explosive prop burns and will blow up.
signal ignited(id: int, at: Vector3, by: int)
## A client's prop burns no more.
signal fire_out(id: int)
## A prop fell out of the world.
signal lost(id: int)

const NATIVE := &"GSSimPropField"
## The group GameSpice Natural Disasters takes loose bodies from.
const DISASTERS := &"disaster_bodies"
const FIRE := "res://addons/gs_fx/runtime/gs_fx_fire.gd"
const BANG := "res://addons/gs_audio/stock/weapons/explosion_0.ogg"
const Rows := preload("gs_prop_phys_rows.gd")
const Body := preload("gs_prop_phys_body.gd")
const Look := preload("gs_prop_blast_look.gd")
const Debris := preload("gs_prop_debris.gd")

## False on a client: the props go where [method receive] says. Set before [method build].
@export var authoritative := true
## Draws blasts, flames and pieces, and plays their sound; off on a dedicated server.
@export var draw := true
@export_flags_3d_physics var prop_layer := 1
@export_flags_3d_physics var prop_mask := 1
## What stops a blast and the wind, and what pieces land on.
@export_flags_3d_physics var walls := 1
## The limits and the feel by name, as GSSimPropField.configure takes them. Set before [method build].
var rules := {}
## The weather's wind, m/s; a host sets it once a tick: [code]field.wind = weather.wind()[/code].
var wind := Vector3.ZERO
## A GSSimTraceMirror that has to know the props where they are now. Set before [method build].
var mirror: Object = null
## A GSFxBreak (or anything with its [code]burst[/code]) for props that break.
var breaker: Object = null
## [code]func(at: Vector3, radius: float)[/code]: a game's own explosion, drawn in place of this one's.
var draw_blast := Callable()
var blast_sound: AudioStream = null
## [code]func(bytes: PackedByteArray, reliable: bool)[/code]: the game's transport, for [method publish].
var send := Callable()
## The most bytes of moves in one [method publish]; 0 for no limit.
var send_bytes := 1100
var look: Look = null
var debris: Debris = null

var _native: Object = null
var _bodies: Array[Body] = []
var _rows: Array[Dictionary] = []
var _tints := PackedColorArray()
var _fires := {}
var _seen := {}
var _fire: Script = null
var _telling := false


# hot-script: while a map loads
## Whether this build of GameSpice Sim can run physics props. If not, a game keeps them static and drops no static box.
static func available() -> bool:
	return ClassDB.class_exists(NATIVE) and ClassDB.can_instantiate(NATIVE)


## The boxes that a row's `drop` names in a game's own list ([code][x, y, z, sx, sy, sz, yaw][/code]), as a stand-in has them.
static func boxes_of(solid: Array, drop: Array) -> Array[Dictionary]:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	return Rows.boxes_of(solid, drop)


## Builds every row of `phys_props` in its order, which is the network id on both ends. [param stand_ins] goes with it row
## by row: {node: the drawn prop (this takes it), boxes: [{size, transform}], hulls: [points]}, in the map's space (see
## GSMapBspMesh.prop_stand_ins). The node is in the tree. Returns how many there are.
func build(rows: Array, stand_ins: Array = []) -> int:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	for i in rows.size():
		add_prop(rows[i], stand_ins[i] if i < stand_ins.size() else {})
	return _bodies.size()


## One more prop; its id, or -1 with no library. A game that builds over some frames calls this in the rows' order.
func add_prop(row: Dictionary, stand_in: Dictionary = {}) -> int:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	if not _start():
		return -1
	var solid := Rows.solid_of(row, stand_in)
	var body := Body.new()
	body.name = "Prop%d" % _bodies.size()
	body.collision_layer = prop_layer
	body.collision_mask = prop_mask
	body.physics_material_override = Rows.surface_of(row)
	body.linear_damp = 0.1
	body.angular_damp = 0.5
	body.native = _native
	body.extent = solid["size"]
	body.set_meta(&"phys_prop", true)
	body.add_to_group(DISASTERS)
	for part: Dictionary in solid["shapes"]:
		var shape := CollisionShape3D.new()
		shape.shape = part["shape"]
		shape.transform = part["transform"]
		body.add_child(shape)
	body.transform = solid["transform"]
	var node := stand_in.get("node") as Node3D
	if node != null:
		var place := body.transform.affine_inverse() * node.transform
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		body.add_child(node)
		node.transform = place
	add_child(body)
	body.id = _native.call(&"add", body, Rows.def_of(row, body.extent))
	_bodies.append(body)
	_rows.append(row)
	_tints.append(Rows.tint_of(node, _seen) if draw and Rows.phys_of(row).get("explode") is Dictionary else Color.TRANSPARENT)
	if draw and _tints[-1].a == 0.0 and Rows.phys_of(row).get("explode") is Dictionary:
		body.child_entered_tree.connect(_take_tint.bind(body))
	if mirror != null and mirror.has_method(&"add_mover"):
		mirror.call(&"add_mover", body)
	return body.id


# hot-script: once per explosive prop, as its model is hung on it; never in a tick
## A game may hang the drawn prop on its body after [method build] (a world that arrives later): its pieces have its colour too.
func _take_tint(child: Node, body: Body) -> void:
	var id := body.id
	if child is Node3D and id >= 0 and id < _tints.size() and _bodies[id] == body and _tints[id].a == 0.0 and _fires.get(id) != child:
		_tints[id] = Rows.tint_of(child as Node3D, _seen)


# hot-script: one call a tick for the whole field, the work is GSSimPropField's
## One tick of a server. A row per person in the way (players, bots, zombies): feet, velocity, radius and height; one radius or
## height is everybody's.
func step(delta: float, feet: PackedVector3Array, velocities: PackedVector3Array, radii: PackedFloat64Array,
		heights: PackedFloat64Array) -> void:
	if _native == null or not authoritative:
		return
	var waiting: int = _native.call(&"step", delta, feet, velocities, radii, heights, wind)  # perf-lint: allow dynamic_call one call per tick; the class is optional, so named
	if waiting > 0:
		_tell()


# hot-script: one call a tick for the whole field, the work is GSSimPropField's
## Hands [member send] what every client needs: what happened (reliable) and the props that moved. Call it at the game's
## send rate.
func publish() -> void:
	if _native == null or not authoritative or not send.is_valid():
		return
	var news: PackedByteArray = _native.call(&"pack_events")  # perf-lint: allow dynamic_call one call per send; the class is optional, so named
	if not news.is_empty():
		send.call(news, true)  # perf-lint: allow dynamic_call the game's transport, once per send
	var moves: PackedByteArray = _native.call(&"pack", send_bytes)  # perf-lint: allow dynamic_call one call per send; the class is optional, so named
	if not moves.is_empty():
		send.call(moves, false)  # perf-lint: allow dynamic_call the game's transport, once per send


## For somebody who joins: send it reliably once their map is up.
func snapshot() -> PackedByteArray:
	return _native.call(&"snapshot") if _native != null else PackedByteArray()


# hot-script: one call a packet, GSSimPropField reads it
## A client takes whatever [method publish] or [method snapshot] made. False for a packet that is bad or late.
func receive(bytes: PackedByteArray) -> bool:
	if _native == null:
		return false
	var waiting: int = _native.call(&"receive", bytes)  # perf-lint: allow dynamic_call one call per packet; the class is optional, so named
	if waiting > 0:
		_tell()
	return waiting >= 0


## An explosion of the game's own (a grenade, a rocket) pushes, damages and sets off the props it can see. One that a game
## makes out of [signal exploded] is ignored: those props are dealt with.
func blast(at: Vector3, radius: float, damage: float, force: float = 12.0, by: int = 0) -> void:
	if _native != null and not _telling:
		_native.call(&"blast", at, radius, damage, force, by)


## Sets an explosive prop burning for [param seconds]; 0 is the rules' time.
func ignite(id: int, by: int = 0, seconds: float = 0.0) -> void:
	if _native != null:
		_native.call(&"ignite", id, by, seconds)


# hot-script: per hit on a prop, hands it to GSSimPropField
func hurt(id: int, damage: float, by: int = 0) -> void:
	if _native != null:
		_native.call(&"hurt", id, damage, by)  # perf-lint: allow dynamic_call one per hit; the class is optional, so named


# hot-script: per event, hands it to GSSimPropField
func push(id: int, impulse: Vector3, offset: Vector3 = Vector3.ZERO) -> void:
	if _native != null:
		_native.call(&"push", id, impulse, offset)  # perf-lint: allow dynamic_call one per hit; the class is optional, so named


# hot-script: for a game's setup, never in a tick
## The bodies by id.
func bodies() -> Array[Body]:
	return _bodies


# hot-script: for a game's setup, never in a tick
func body_of(id: int) -> RigidBody3D:
	return _bodies[id] if id >= 0 and id < _bodies.size() else null


# hot-script: for a game's setup, never in a tick
## The row prop [param id] was built from.
func row_of(id: int) -> Dictionary:  # perf-lint: allow untyped_array rows as JSON gives them
	return _rows[id] if id >= 0 and id < _rows.size() else {}


# hot-script: for a game's setup, never in a tick
## The colour the pieces of prop [param id] have; transparent while nothing is drawn on it.
func tint_of(id: int) -> Color:
	return _tints[id] if id >= 0 and id < _tints.size() else Color.TRANSPARENT


# hot-script: for a game's setup, never in a tick
## The GSSimPropField itself: health_of, is_gone, is_burning, awake.
func native() -> Object:
	return _native


## Every prop back where the map has it (a new round), and nothing burning or flying. Call it on both ends.
func reset() -> void:
	if _native != null:
		_native.call(&"reset")
	_quiet()


## Takes the props away.
func clear() -> void:
	_quiet()
	for body in _bodies:
		if mirror != null and is_instance_valid(mirror) and mirror.has_method(&"remove_mover"):
			mirror.call(&"remove_mover", body)
		body.native = null
		body.queue_free()
	_bodies.clear()
	_rows.clear()
	_tints.clear()
	_native = null


## What a first explosion would compile, to be drawn once under a loading cover (GSLoadGate.warm_up).
func warm_items() -> Array[Resource]:
	var out: Array[Resource] = []
	if draw and _drawn():
		out.append_array(look.warm_items())
		out.append_array(debris.warm_items())
	return out


func _exit_tree() -> void:
	if mirror == null or not is_instance_valid(mirror) or not mirror.has_method(&"remove_mover"):
		return
	for body in _bodies:
		mirror.call(&"remove_mover", body)


# hot-script: one call a frame for the whole field, GSSimPropField moves the copies
func _process(delta: float) -> void:
	if _native == null or authoritative:
		return
	var waiting: int = _native.call(&"play", delta)  # perf-lint: allow dynamic_call one call per frame; the class is optional, so named
	if waiting > 0:
		_tell()


# hot-script: while a map loads
func _start() -> bool:
	if _native != null:
		return true
	if not available():
		return false
	_native = ClassDB.instantiate(NATIVE)
	_native.set(&"walls", walls)  # perf-lint: allow dynamic_call once per map
	_native.call(&"configure", rules)  # perf-lint: allow dynamic_call once per map
	if not authoritative:
		_native.call(&"follow")  # perf-lint: allow dynamic_call once per map
	set_process(not authoritative)
	if draw:
		_load_looks()
	return true


## With the map, not at the first bang.
func _load_looks() -> void:
	if blast_sound == null and ResourceLoader.exists(BANG):
		blast_sound = load(BANG)
	if _fire == null and ResourceLoader.exists(FIRE):
		_fire = load(FIRE)


## Runs only for what happened, never for a tick with nothing in it.
func _tell() -> void:
	if _telling:
		return
	_telling = true
	var events: Array[Dictionary] = _native.call(&"events")
	for e: Dictionary in events:
		var id: int = e["id"]
		if id < 0 or id >= _bodies.size():
			continue
		var at: Vector3 = e["at"]
		var by: int = e["by"]
		match e["what"]:
			&"exploded":
				_explode(id, at, by, e["along"], e["seed"])
			&"broke":
				_put_out(id)
				if draw and is_instance_valid(breaker):
					breaker.call(&"burst", Rows.material_of(_rows[id]), at, e["along"], _bodies[id].extent.length() * 0.6)
				broke.emit(id, at, by)
			&"ignited":
				_burn(id)
				ignited.emit(id, at, by)
			&"out":
				_put_out(id)
				fire_out.emit(id)
			&"lost":
				_put_out(id)
				lost.emit(id)
	_telling = false


func _explode(id: int, at: Vector3, by: int, along: Vector3, seed_value: int) -> void:
	_put_out(id)
	var row := _rows[id]
	var how: Dictionary = Rows.phys_of(row).get("explode", {})  # perf-lint: allow untyped_array rows as JSON gives them
	var radius := float(how.get("radius", 6.0))
	if draw and _drawn():
		if draw_blast.is_valid():
			draw_blast.call(at, radius)
		else:
			look.play(at, radius, blast_sound)
		if Rows.material_of(row) in ["metal", "other"]:
			debris.burst(Transform3D(_bodies[id].global_basis.orthonormalized(), at), _bodies[id].extent, _tints[id], along, seed_value)
		elif is_instance_valid(breaker):
			breaker.call(&"burst", Rows.material_of(row), at, Vector3.UP, _bodies[id].extent.length())
	exploded.emit(id, at, float(how.get("damage", 150.0)), radius, float(how.get("force", 12.0)), by)


# hot-script: per event, before a client effect
func _drawn() -> bool:
	if not is_inside_tree():
		return false
	if look == null:
		look = Look.new()
		look.name = "BlastLook"
		look.walls = walls
		add_child(look)
	if debris == null:
		debris = Debris.new()
		debris.name = "Debris"
		debris.walls = walls
		add_child(debris)
	return true


func _burn(id: int) -> void:
	if not draw or _fires.has(id):
		return
	if _fire == null:
		return
	var size := _bodies[id].extent
	var fire: Node3D = _fire.call(&"area", maxf(size.x, size.z) * 0.45, size.y * 1.4)
	_fires[id] = fire
	_bodies[id].add_child(fire)


func _put_out(id: int) -> void:
	var fire: Variant = _fires.get(id)
	_fires.erase(id)
	if is_instance_valid(fire):
		(fire as Node).call(&"put_out")


# hot-script: when a map is cleared
func _quiet() -> void:
	for id: int in _fires.keys():
		_put_out(id)
	if look != null:
		look.stop()
	if debris != null:
		debris.stop()
