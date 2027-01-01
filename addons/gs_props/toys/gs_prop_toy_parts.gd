extends Node3D

## The half of [GSPropBody] that builds it: the state it keeps and the bodies, joints and looks each
## kind is made of. No class_name, so [GSPropBody] reaches it by relative path.

## A sound to play at a point: a bounce, a knock, a press. [param strength] is 0..1.
signal sound(id: StringName, at: Vector3, strength: float)

## The definition this was built from ([method GSPropBodyCatalogue.get_def]).
var def: Dictionary = {}
var kind: StringName = &""

## Where it is in its box, and what its placement said.
var index: int = -1
var placement: Dictionary = {}

## Whether this end simulates it (a server, an offline game) or draws a replicated state.
var authoritative: bool = true

## Whether to build meshes, lights and particles. False on a dedicated server.
var draw: bool = true

## The toys a switch turns on and off with itself, by index in the box.
var links: PackedInt32Array = PackedInt32Array()

## A switchable toy's state: a lamp lit, a fountain running, a switch down.
var on: bool = false

## Uses so far, wrapping at 256: a press, a honk, a bounce. What a client hears change.
var count: int = 0:
	set(value):
		if value != count:
			count = value
			note_change()

## The moving part, or null for a toy that does not move (a pad, a lamp).
var body: RigidBody3D = null

## The parts that never move (a frame, a base, a basin), or null.
var fixed: StaticBody3D = null

## The moving part's transform at rest, in world space: where a reset puts it.
var rest: Transform3D = Transform3D.IDENTITY

## The box's clock when somebody last pushed, used or hit it: the sleep cap puts the longest
## untouched to sleep first.
var touched_at: float = -INF

## Collision: loose kinds go on `loose`, everything else (and every fixed part) on `solid`.
var layers: Dictionary = {}

## Whether a person can push this kind at all (a loose kind or a roundabout); the box skips the rest.
var pushable: bool = false

var _size: Vector3 = Vector3.ONE
var _radius: float = 0.25
## Where on the moving part a knock is heard from (a see-saw's end, not its pivot).
var _sense_local: Vector3 = Vector3.ZERO
var _last_sense: Vector3 = Vector3.INF
var _last_velocity: Vector3 = Vector3.ZERO
var _sound_wait: float = 0.0
var _heard_count: int = 0
## Where to say that this toy was used or sent home, when a [GSPropBodySenses] listens for it.
var _changes: Array[Node3D] = []
var _changes_wanted: bool = false
var _sent_home: bool = false

var _visual: Node3D = null
var _cap: MeshInstance3D = null
var _bulb: MeshInstance3D = null
var _light: OmniLight3D = null
var _jets: CPUParticles3D = null
var _water: MeshInstance3D = null
var _flourish: Node3D = null

func _colour(i: int) -> Color:
	var list: Array = def.get("colours", [])
	return list[i % list.size()] if not list.is_empty() else Color.WHITE


func _mat(i: int, rough: float = 0.75) -> StandardMaterial3D:
	return GSPropBodyLook.material(_colour(i), rough)


## The moving part: a rigid body at [param at] (this toy's frame), on the loose or the solid
## layer, its mass and material from the definition before it enters the tree.
## Half the toy's width: how far from its middle it can touch.
func radius() -> float:
	return _radius


func _make_body(at: Transform3D, loose: bool) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.name = "Body"
	b.mass = maxf(float(def.get("mass", 1.0)), 0.05)
	b.linear_damp = float(def.get("damp", 0.1))
	b.angular_damp = float(def.get("angular_damp", 0.2))
	var surface := PhysicsMaterial.new()
	surface.bounce = float(def.get("bounce", 0.3))
	surface.friction = float(def.get("friction", 0.6))
	b.physics_material_override = surface
	b.can_sleep = true
	b.collision_layer = int(layers.get("loose_layer" if loose else "solid_layer", 1))
	b.collision_mask = int(layers.get("loose_mask" if loose else "solid_mask", 1))
	b.transform = at
	b.set_meta(&"gs_prop_toy", self)
	add_child(b)
	body = b
	return b


func _make_fixed() -> StaticBody3D:
	if fixed == null:
		fixed = StaticBody3D.new()
		fixed.name = "Fixed"
		fixed.collision_layer = int(layers.get("solid_layer", 1))
		fixed.collision_mask = 0
		fixed.set_meta(&"gs_prop_toy", self)
		add_child(fixed)
	return fixed


# hot-script: rules built once per toy. Per-tick work here: WRITE IT IN RUST.
static func _shape(owner_body: CollisionObject3D, shape: Shape3D, at: Transform3D = Transform3D.IDENTITY) -> CollisionShape3D:
	var node := CollisionShape3D.new()
	node.shape = shape
	node.transform = at
	owner_body.add_child(node)
	return node


static func _box_shape(size: Vector3) -> BoxShape3D:
	var s := BoxShape3D.new()
	s.size = size
	return s


## A loose cylinder (a pin, a barrel, a tyre) collides as a twelve-sided hull: Godot's own
## cylinder shape let a tyre stood at an angle sink through a floor in its first second.
static func _hull_cylinder(radius: float, height: float) -> ConvexPolygonShape3D:
	var points := PackedVector3Array()
	for i in 12:
		var a := TAU * float(i) / 12.0
		for y: float in [-height * 0.5, height * 0.5]:
			points.append(Vector3(cos(a) * radius, y, sin(a) * radius))
	var s := ConvexPolygonShape3D.new()
	s.points = points
	return s


static func _cyl_shape(radius: float, height: float) -> CylinderShape3D:
	var s := CylinderShape3D.new()
	s.radius = radius
	s.height = height
	return s


## Meshes for a part: under the body when it moves (so they move with it), else the look.
func _look_on(part: Node3D) -> Node3D:
	if not draw:
		return null
	var holder := Node3D.new()
	holder.name = "Look"
	part.add_child(holder)
	return holder


func _build_ball() -> void:
	var r := _size.x * 0.5
	_radius = r
	var b := _make_body(Transform3D(Basis.IDENTITY, Vector3(0, r, 0)), true)
	var shape := SphereShape3D.new()
	shape.radius = r
	var _s := _shape(b, shape)
	# A small fast ball would pass through a thin wall between two ticks.
	b.continuous_cd = r < 0.2
	var look := _look_on(b)
	if look == null:
		return
	var colours: Array = def.get("colours", [])
	var diameter := Vector3.ONE * r * 2.0
	if colours.size() < 3 and GSPropBodyLook.add_model(look, "ball_bowling" if float(def.get("mass", 1.0)) > 3.0 else "ball", diameter, colours) != null:
		return
	if colours.size() >= 3:
		var _m := GSPropBodyLook.add(look, GSPropBodyLook.painted_sphere(r, colours), GSPropBodyLook.painted())
	elif float(def.get("mass", 1.0)) > 3.0:
		# Heavy and polished, with its three holes.
		var _m := GSPropBodyLook.add(look, GSPropBodyLook.sphere(r, 20), _mat(0, 0.2))
		for i in 3:
			var at := Vector3(0.22 * (i - 1) * r, 0.55 * r, 0.8 * r + (0.05 * r if i == 1 else 0.0))
			var _h := GSPropBodyLook.add(look, GSPropBodyLook.sphere(r * 0.13, 8), _mat(1), Transform3D(Basis.IDENTITY, at))
	else:
		var _m := GSPropBodyLook.add(look, GSPropBodyLook.painted_sphere(r, colours if colours.size() >= 2 else [_colour(0), _colour(0)], true), GSPropBodyLook.painted())


func _build_pin() -> void:
	var r := _size.x * 0.5
	var h := _size.y
	_radius = r
	var b := _make_body(Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)), true)
	var _s := _shape(b, _hull_cylinder(r, h))
	b.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	b.center_of_mass = Vector3(0, -h * 0.15, 0)
	var look := _look_on(b)
	if look == null:
		return
	if GSPropBodyLook.add_model(look, "pin", Vector3(r * 2.0, h, r * 2.0), def.get("colours", [])) != null:
		return
	var _belly := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 0.6, h * 0.55, r), _mat(0, 0.3), Transform3D(Basis.IDENTITY, Vector3(0, -h * 0.22, 0)))
	var _neck := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 0.45, h * 0.3, r * 0.95), _mat(0, 0.3), Transform3D(Basis.IDENTITY, Vector3(0, h * 0.18, 0)))
	var _band := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 0.5, h * 0.06), _mat(1, 0.3), Transform3D(Basis.IDENTITY, Vector3(0, h * 0.14, 0)))
	var _head := GSPropBodyLook.add(look, GSPropBodyLook.sphere(r * 0.6, 12), _mat(0, 0.3), Transform3D(Basis.IDENTITY, Vector3(0, h * 0.38, 0)))


func _build_barrel() -> void:
	var r := _size.x * 0.5
	var h := _size.y
	_radius = r
	var b := _make_body(Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)), true)
	var _s := _shape(b, _hull_cylinder(r, h))
	var look := _look_on(b)
	if look == null:
		return
	if GSPropBodyLook.add_model(look, "barrel", Vector3(r * 2.0, h, r * 2.0), def.get("colours", [])) != null:
		return
	var _staves := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r, h, -1.0, 14), _mat(0))
	for y: float in [-0.32, 0.32]:
		var _hoop := GSPropBodyLook.add(look, GSPropBodyLook.torus(r * 0.97, r * 1.04), _mat(1, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, h * y, 0)))
	var _lid := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 0.92, 0.01), GSPropBodyLook.material(_colour(0).darkened(0.25)), Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)))


func _build_crate() -> void:
	_radius = maxf(_size.x, _size.z) * 0.5
	var b := _make_body(Transform3D(Basis.IDENTITY, Vector3(0, _size.y * 0.5, 0)), true)
	var _s := _shape(b, _box_shape(_size))
	var look := _look_on(b)
	if look == null:
		return
	if GSPropBodyLook.add_model(look, "crate", _size, def.get("colours", [])) != null:
		return
	var _planks := GSPropBodyLook.add(look, GSPropBodyLook.box(_size), _mat(0))
	var _band := GSPropBodyLook.add(look, GSPropBodyLook.box(Vector3(_size.x + 0.01, _size.y * 0.18, _size.z + 0.01)), _mat(1, 0.9))


func _build_tyre() -> void:
	var r := _size.x * 0.5
	var w := _size.y
	_radius = r
	var b := _make_body(Transform3D(Basis.IDENTITY, Vector3(0, r, 0)), true)
	# The axle along the toy's x: stood on its tread, it rolls along z.
	var axle := Basis(Vector3.BACK, PI * 0.5)
	var _s := _shape(b, _hull_cylinder(r, w), Transform3D(axle, Vector3.ZERO))
	var look := _look_on(b)
	if look == null:
		return
	if GSPropBodyLook.add_model(look, "tyre", Vector3(w, r * 2.0, r * 2.0), def.get("colours", [])) != null:
		return
	var _rubber := GSPropBodyLook.add(look, GSPropBodyLook.torus(r * 0.5, r), _mat(0, 0.9), Transform3D(axle.scaled(Vector3(1.0, w / (r * 0.5), 1.0)), Vector3.ZERO))
	var _hub := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 0.5, w * 0.5), _mat(1, 0.4), Transform3D(axle, Vector3.ZERO))


func _build_bag() -> void:
	var r := _size.x * 0.5
	var h := _size.y
	_radius = r
	var top := h + 1.55
	var f := _make_fixed()
	var post_at := Vector3(-0.85, 0, 0)
	var _post := _shape(f, _box_shape(Vector3(0.14, top + 0.1, 0.14)), Transform3D(Basis.IDENTITY, post_at + Vector3(0, (top + 0.1) * 0.5, 0)))
	var _foot := _shape(f, _box_shape(Vector3(0.7, 0.08, 0.7)), Transform3D(Basis.IDENTITY, post_at + Vector3(0, 0.04, 0)))
	var chain := 0.35
	var hang := chain + h * 0.5
	var b := _make_driven(Vector3(0, top, 0), Vector3(0, -hang, 0), true)
	var capsule := CapsuleShape3D.new()
	capsule.radius = r
	capsule.height = h
	var _s := _shape(b, capsule)
	if draw:
		var steel := _mat(1, 0.4)
		var _p := GSPropBodyLook.rod(_visual, post_at, post_at + Vector3(0, top + 0.1, 0), 0.07, steel)
		var _a := GSPropBodyLook.rod(_visual, post_at + Vector3(0, top + 0.05, 0), Vector3(0.05, top + 0.05, 0), 0.05, steel)
		var _ft := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(0.7, 0.08, 0.7)), steel, Transform3D(Basis.IDENTITY, post_at + Vector3(0, 0.04, 0)))
		var look := _look_on(b)
		var _c := GSPropBodyLook.rod(look, Vector3(0, h * 0.5, 0), Vector3(0, hang, 0), 0.015, steel)
		if GSPropBodyLook.add_model(look, "bag", Vector3(r * 2.2, h, r * 2.2), def.get("colours", [])) != null:
			return
		var _bag := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r, h, -1.0, 14), _mat(0, 0.6))
		var _cap := GSPropBodyLook.add(look, GSPropBodyLook.cylinder(r * 1.02, 0.12), steel, Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5 - 0.06, 0)))


func _build_swing() -> void:
	var w := _size.x
	var top := _size.y
	var seat := Vector3(0.6, 0.06, _size.z * 0.5)
	var rope := top - 0.5
	var f := _make_fixed()
	for side: float in [-1.0, 1.0]:
		for leg: float in [-1.0, 1.0]:
			var foot := Vector3(side * w * 0.5, 0, leg * 0.75)
			var head := Vector3(side * w * 0.5, top, 0)
			var mid := (foot + head) * 0.5
			var _leg := _shape(f, _box_shape(Vector3(0.1, foot.distance_to(head), 0.1)),
				Transform3D(Basis(Vector3.RIGHT, -leg * atan2(0.75, top)), mid))
	var _bar := _shape(f, _box_shape(Vector3(w + 0.1, 0.1, 0.1)), Transform3D(Basis.IDENTITY, Vector3(0, top, 0)))
	var b := _make_driven(Vector3(0, top, 0), Vector3(0, -rope, 0), true)
	_radius = 0.32
	var _s := _shape(b, _box_shape(seat))
	if draw:
		var colours: Array = def.get("colours", [])
		var framed := GSPropBodyLook.add_model(_visual, "swing_frame", Vector3(w + 0.1, top + 0.06, 1.6), colours, Vector3(0, (top + 0.06) * 0.5, 0)) != null
		var seated := GSPropBodyLook.add_model(_look_on(b), "swing_seat", Vector3(seat.x, rope + 0.03, seat.z), colours, Vector3(0, (rope - 0.03) * 0.5, 0)) != null
		if not framed:
			var frame := _mat(0, 0.5)
			for side: float in [-1.0, 1.0]:
				for leg: float in [-1.0, 1.0]:
					var _l := GSPropBodyLook.rod(_visual, Vector3(side * w * 0.5, 0, leg * 0.75), Vector3(side * w * 0.5, top, 0), 0.05, frame)
			var _b := GSPropBodyLook.rod(_visual, Vector3(-w * 0.5 - 0.05, top, 0), Vector3(w * 0.5 + 0.05, top, 0), 0.06, frame)
		if not seated:
			var look := _look_on(b)
			var _seat := GSPropBodyLook.add(look, GSPropBodyLook.box(seat), _mat(1, 0.6))
			for side: float in [-1.0, 1.0]:
				var _r := GSPropBodyLook.rod(look, Vector3(side * seat.x * 0.45, 0, 0), Vector3(side * seat.x * 0.45, rope, 0), 0.012, _mat(2))


func _build_seesaw() -> void:
	var length := _size.x
	var pivot := _size.y
	var width := _size.z
	var f := _make_fixed()
	var _base := _shape(f, _box_shape(Vector3(0.3, pivot - 0.05, width * 0.6)), Transform3D(Basis.IDENTITY, Vector3(0, (pivot - 0.05) * 0.5, 0)))
	var b := _make_driven(Vector3(0, pivot, 0), Vector3.ZERO, false)
	var _s := _shape(b, _box_shape(Vector3(length, 0.1, width)), Transform3D(Basis.IDENTITY, Vector3(0, 0.06, 0)))
	_radius = length * 0.5
	_sense_local = Vector3(length * 0.5, 0, 0)
	# An end on the ground: the plank's half-length over the pivot's height, less the plank.
	_limit = asin(clampf((pivot - 0.02) / (length * 0.5), 0.0, 1.0))
	if draw:
		var colours: Array = def.get("colours", [])
		if GSPropBodyLook.add_model(_visual, "seesaw_base", Vector3(0.64, pivot, width * 0.85), colours, Vector3(0, pivot * 0.5, 0)) == null:
			var _pv := GSPropBodyLook.add(_visual, _prism(Vector3(0.6, pivot, width * 0.7)), _mat(1), Transform3D(Basis.IDENTITY, Vector3(0, pivot * 0.5, 0)))
		var look := _look_on(b)
		if GSPropBodyLook.add_model(look, "seesaw_plank", Vector3(length, 0.465, width), colours, Vector3(0, 0.2425, 0)) != null:
			return
		var _p := GSPropBodyLook.add(look, GSPropBodyLook.box(Vector3(length, 0.1, width)), _mat(0, 0.6), Transform3D(Basis.IDENTITY, Vector3(0, 0.06, 0)))
		for side: float in [-1.0, 1.0]:
			var x := side * (length * 0.5 - 0.45)
			var _h := GSPropBodyLook.rod(look, Vector3(x, 0.1, -width * 0.35), Vector3(x, 0.45, -width * 0.35), 0.025, _mat(1, 0.4))
			var _h2 := GSPropBodyLook.rod(look, Vector3(x, 0.1, width * 0.35), Vector3(x, 0.45, width * 0.35), 0.025, _mat(1, 0.4))
			var _t := GSPropBodyLook.rod(look, Vector3(x, 0.45, -width * 0.35), Vector3(x, 0.45, width * 0.35), 0.025, _mat(1, 0.4))


static func _prism(size: Vector3) -> PrismMesh:
	var m := PrismMesh.new()
	m.size = size
	return m


func _build_spinner() -> void:
	var r := _size.x * 0.5
	var deck := _size.y
	var f := _make_fixed()
	var _hub := _shape(f, _cyl_shape(0.15, deck - 0.06), Transform3D(Basis.IDENTITY, Vector3(0, (deck - 0.06) * 0.5, 0)))
	var b := _make_driven(Vector3(0, deck, 0), Vector3.ZERO, false)
	var _s := _shape(b, _cyl_shape(r, 0.1), Transform3D(Basis.IDENTITY, Vector3(0, -0.05, 0)))
	_radius = r
	_sense_local = Vector3(r, 0, 0)
	if draw:
		var look := _look_on(b)
		var _hub0 := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(0.15, deck - 0.06), _mat(2, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, (deck - 0.06) * 0.5, 0)))
		if GSPropBodyLook.add_model(look, "roundabout", Vector3(r * 2.0, 1.13, r * 2.0), def.get("colours", []), Vector3(0, 0.465, 0)) != null:
			return
		# Eight sectors in the first two colours, painted on one disc.
		var _deck := GSPropBodyLook.add(look, GSPropBodyLook.painted_disc(r, 0.1, [_colour(0), _colour(1)], 8), GSPropBodyLook.painted(), Transform3D(Basis.IDENTITY, Vector3(0, -0.05, 0)))
		var rail := _mat(2, 0.4)
		for i in 4:
			var a := TAU * float(i) / 4.0 + PI * 0.25
			var foot := Vector3(cos(a), 0, sin(a)) * r * 0.8
			var _u := GSPropBodyLook.rod(look, foot, foot + Vector3(0, 0.75, 0), 0.03, rail)
			var _i := GSPropBodyLook.rod(look, foot + Vector3(0, 0.75, 0), Vector3(0, 0.95, 0), 0.025, rail)
		var _top := GSPropBodyLook.add(look, GSPropBodyLook.sphere(0.08, 8), rail, Transform3D(Basis.IDENTITY, Vector3(0, 0.95, 0)))


func _build_wobble() -> void:
	var height := _size.y
	var f := _make_fixed()
	var _post := _shape(f, _cyl_shape(0.12, height - 0.12), Transform3D(Basis.IDENTITY, Vector3(0, (height - 0.12) * 0.5, 0)))
	var b := _make_driven(Vector3(0, height, 0), Vector3.ZERO, false)
	var _s := _shape(b, _box_shape(Vector3(_size.x, 0.15, _size.z)))
	_radius = maxf(_size.x, _size.z) * 0.5
	_sense_local = Vector3(_size.x * 0.5, 0, 0)
	_limit = WOBBLE_MOST
	if draw:
		var _p := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(0.12, height - 0.12), _mat(1, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, (height - 0.12) * 0.5, 0)))
		var look := _look_on(b)
		var _top := GSPropBodyLook.add(look, GSPropBodyLook.box(Vector3(_size.x, 0.15, _size.z)), _mat(0, 0.6))
		var _edge := GSPropBodyLook.add(look, GSPropBodyLook.box(Vector3(_size.x * 1.02, 0.05, _size.z * 1.02)), _mat(1, 0.5), Transform3D(Basis.IDENTITY, Vector3(0, -0.07, 0)))


# Driven kinds are an angle or two integrated by [GSPropBodySwings] and a kinematic body posed from them, not
# joints: a hinge between a static frame and a body flung a swing away, and costs the server a
# solver iteration per tick.

## The most a wobbly platform tilts.
const WOBBLE_MOST := 0.3

## The pivot in this toy's frame, and the body's origin from it at rest.
var _pivot: Vector3 = Vector3.ZERO
var _hang: Vector3 = Vector3.ZERO
## Angles about this toy's own x, y and z (radians), and how fast each turns.
var _angle: Vector3 = Vector3.ZERO:
	get: return _angle if _row < 0 else _swung(0)
	set(value):
		if _row < 0: _angle = value
		else: _swing(0, value)
var _spin: Vector3 = Vector3.ZERO:
	get: return _spin if _row < 0 else _swung(1)
	set(value):
		if _row < 0: _spin = value
		else: _swing(1, value)
## Torque from people's weight this tick, in this toy's frame; used and cleared each tick.
var _torque: Vector3 = Vector3.ZERO:
	get: return _torque if _row < 0 else _swung(2)
	set(value):
		if _row < 0: _torque = value
		else: _swing(2, value)
## Where GameSpice Sim holds those three ([GSPropBodySwings]); -1 is here.
var _row: int = -1
var _swings: RefCounted = null
## The most an angle goes (a see-saw's end on the ground, a platform's tilt). 0 is none.
var _limit: float = 0.0
var _driven: bool = false

## Gravity a pendulum swings under, m/s²; the box sets it.
var gravity: float = 20.0


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _swung(which: int) -> Vector3:
	return _swings.call(&"read", _row, which)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


# hot-script: rules runs when its definition is built or on an event. Per-tick work here: WRITE IT IN RUST.
func _swing(which: int, value: Vector3) -> void:
	_swings.call(&"write", _row, which, value)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


func _make_driven(pivot: Vector3, hang: Vector3, loose: bool) -> RigidBody3D:
	_pivot = pivot
	_hang = hang
	_driven = true
	var b := _make_body(Transform3D(Basis.IDENTITY, pivot + hang), loose)
	# Moved by this script on every end, never by the solver.
	b.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	b.freeze = true
	return b


func _build_bouncer() -> void:
	var r := _size.x * 0.5
	var top := _size.y
	var f := _make_fixed()
	var _bed := _shape(f, _cyl_shape(r, 0.08), Transform3D(Basis.IDENTITY, Vector3(0, top - 0.04, 0)))
	for i in 4:
		var a := TAU * float(i) / 4.0 + PI * 0.25
		var _leg := _shape(f, _box_shape(Vector3(0.08, top, 0.08)), Transform3D(Basis.IDENTITY, Vector3(cos(a) * r * 0.9, top * 0.5, sin(a) * r * 0.9)))
	if draw:
		if GSPropBodyLook.add_model(_visual, "trampoline", Vector3(r * 2.0, top + 0.084, r * 2.0), def.get("colours", []), Vector3(0, (top + 0.084) * 0.5, 0)) == null:
			for i in 4:
				var a := TAU * float(i) / 4.0 + PI * 0.25
				var _l := GSPropBodyLook.rod(_visual, Vector3(cos(a) * r * 0.9, 0, sin(a) * r * 0.9), Vector3(cos(a) * r * 0.9, top, sin(a) * r * 0.9), 0.04, _mat(0, 0.4))
			var _rim := GSPropBodyLook.add(_visual, GSPropBodyLook.torus(r * 0.86, r), _mat(1, 0.6), Transform3D(Basis.IDENTITY, Vector3(0, top, 0)))
		_flourish = GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(r * 0.87, 0.03, -1.0, 24), _mat(0, 0.9), Transform3D(Basis.IDENTITY, Vector3(0, top - 0.02, 0)))


func _build_pad() -> void:
	var f := _make_fixed()
	var _slab := _shape(f, _box_shape(_size), Transform3D(Basis.IDENTITY, Vector3(0, _size.y * 0.5, 0)))
	if draw:
		if GSPropBodyLook.add_model(_visual, "pad", Vector3(_size.x, _size.y + 0.007, _size.z), def.get("colours", []), Vector3(0, (_size.y + 0.007) * 0.5, 0)) == null:
			var _base := GSPropBodyLook.add(_visual, GSPropBodyLook.box(_size), _mat(0, 0.5), Transform3D(Basis.IDENTITY, Vector3(0, _size.y * 0.5, 0)))
		# An arrow along the way it throws (+z), lying on the top.
		var arrow := GSPropBodyLook.material(_colour(1), 0.5, 0.6)
		var _shaft := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(_size.x * 0.18, 0.02, _size.z * 0.45)), arrow, Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.01, -_size.z * 0.12)))
		_flourish = GSPropBodyLook.add(_visual, _prism(Vector3(_size.x * 0.55, _size.z * 0.3, 0.02)), arrow,
			Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, _size.y + 0.01, _size.z * 0.22)))


func _build_post(height: float, width: float, hidden: bool = false) -> void:
	var f := _make_fixed()
	var _post := _shape(f, _box_shape(Vector3(width, height, width)), Transform3D(Basis.IDENTITY, Vector3(0, height * 0.5, 0)))
	if draw and not hidden:
		var _p := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(width, height, width)), _mat(0, 0.5), Transform3D(Basis.IDENTITY, Vector3(0, height * 0.5, 0)))


func _build_switch() -> void:
	var modelled := draw and GSPropBodyLook.add_model(_visual, "switch", Vector3(_size.x * 1.82, _size.y + 0.05, _size.z * 1.82), def.get("colours", []), Vector3(0, (_size.y + 0.05) * 0.5, 0)) != null
	_build_post(_size.y, _size.x, modelled)
	# The button is what a person aims the use key at: solid, over the post's top.
	var _button := _shape(fixed, _box_shape(Vector3(_size.x * 1.3, 0.16, _size.z * 1.3)), Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.08, 0)))
	if draw and not modelled:
		var _plate := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(_size.x * 1.3, 0.04, _size.z * 1.3)), _mat(0, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.02, 0)))
	if draw:
		_cap = GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(_size.x * 0.4, 0.08), _mat(1, 0.3), Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.08, 0)))


func _build_lamp() -> void:
	var f := _make_fixed()
	var _post := _shape(f, _box_shape(Vector3(0.14, _size.y, 0.14)), Transform3D(Basis.IDENTITY, Vector3(0, _size.y * 0.5, 0)))
	if draw:
		var tall := _size.y + 0.2
		if GSPropBodyLook.add_model(_visual, "lamp", Vector3(0.34, tall, 0.34), def.get("colours", []), Vector3(0, tall * 0.5, 0)) == null:
			var _p := GSPropBodyLook.rod(_visual, Vector3.ZERO, Vector3(0, _size.y, 0), 0.06, _mat(0, 0.4))
			var _foot := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(0.16, 0.12), _mat(0, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, 0.06, 0)))
			var _hood := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(0.08, 0.16, 0.24), _mat(0, 0.4), Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.1, 0)))
		_bulb = GSPropBodyLook.add(_visual, GSPropBodyLook.sphere(0.13, 12), _mat(1), Transform3D(Basis.IDENTITY, Vector3(0, _size.y - 0.04, 0)))
		_light = OmniLight3D.new()
		_light.light_color = _colour(1)
		_light.omni_range = 7.0
		_light.light_energy = 1.4
		_light.shadow_enabled = false
		_light.position = Vector3(0, _size.y - 0.15, 0)
		_visual.add_child(_light)


func _build_fountain() -> void:
	var r := _size.x * 0.5
	var h := _size.y
	var f := _make_fixed()
	var _basin := _shape(f, _cyl_shape(r, h), Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)))
	var _spout := _shape(f, _cyl_shape(0.1, 0.6), Transform3D(Basis.IDENTITY, Vector3(0, h + 0.3, 0)))
	if draw:
		var stone := _mat(0, 0.9)
		var modelled := GSPropBodyLook.add_model(_visual, "fountain_basin", Vector3(r * 2.0, h, r * 2.0), def.get("colours", []), Vector3(0, h * 0.5, 0)) != null
		if not modelled:
			var _wall := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(r, h, -1.0, 24), stone, Transform3D(Basis.IDENTITY, Vector3(0, h * 0.5, 0)))
		_water = GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(r * 0.88, 0.02, -1.0, 24), GSPropBodyLook.material(_colour(1), 0.1), Transform3D(Basis.IDENTITY, Vector3(0, h + 0.005, 0)))
		if not modelled or GSPropBodyLook.add_model(_visual, "fountain_column", Vector3(0.5, 0.6, 0.5), def.get("colours", []), Vector3(0, h + 0.3, 0)) == null:
			var _col := GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(0.1, 0.6, 0.07), stone, Transform3D(Basis.IDENTITY, Vector3(0, h + 0.3, 0)))
		_jets = CPUParticles3D.new()
		_jets.amount = 90
		_jets.lifetime = 1.0
		_jets.position = Vector3(0, h + 0.62, 0)
		_jets.direction = Vector3.UP
		_jets.spread = 14.0
		_jets.initial_velocity_min = 3.2
		_jets.initial_velocity_max = 3.8
		_jets.gravity = Vector3(0, -9.8, 0)
		_jets.scale_amount_min = 0.6
		_jets.scale_amount_max = 1.0
		var drop := GSPropBodyLook.sphere(0.035, 6)
		drop.material = GSPropBodyLook.material(_colour(1).lightened(0.35), 0.1, 0.4)
		_jets.mesh = drop
		_visual.add_child(_jets)


func _build_horn() -> void:
	_build_post(_size.y, 0.14)
	if draw:
		var brass := _mat(1, 0.3)
		_flourish = GSPropBodyLook.add_model(_visual, "horn", Vector3(_size.x * 0.9, _size.x * 0.9, _size.z * 1.1), def.get("colours", []),
			Vector3(0, _size.y + 0.05, _size.z * 0.4), Basis(Vector3.RIGHT, -PI * 0.5))
		if _flourish == null:
			_flourish = GSPropBodyLook.add(_visual, GSPropBodyLook.cylinder(_size.x * 0.45, _size.z * 1.1, 0.05, 16), brass,
				Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, _size.y + 0.05, _size.z * 0.4)))
		var _bulb_ := GSPropBodyLook.add(_visual, GSPropBodyLook.sphere(0.12, 10), GSPropBodyLook.material(Color(0.12, 0.12, 0.12)), Transform3D(Basis.IDENTITY, Vector3(0, _size.y + 0.05, -0.18)))


func _build_bell() -> void:
	var w := _size.x
	var top := _size.y
	var f := _make_fixed()
	for side: float in [-1.0, 1.0]:
		var _p := _shape(f, _box_shape(Vector3(0.14, top, 0.14)), Transform3D(Basis.IDENTITY, Vector3(side * w * 0.5, top * 0.5, 0)))
	var _bar := _shape(f, _box_shape(Vector3(w + 0.14, 0.14, 0.14)), Transform3D(Basis.IDENTITY, Vector3(0, top, 0)))
	if draw:
		var wood := _mat(0, 0.8)
		for side: float in [-1.0, 1.0]:
			var _p := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(0.14, top, 0.14)), wood, Transform3D(Basis.IDENTITY, Vector3(side * w * 0.5, top * 0.5, 0)))
		var _b := GSPropBodyLook.add(_visual, GSPropBodyLook.box(Vector3(w + 0.14, 0.14, 0.14)), wood, Transform3D(Basis.IDENTITY, Vector3(0, top, 0)))
		_flourish = Node3D.new()
		_flourish.position = Vector3(0, top - 0.07, 0)
		_visual.add_child(_flourish)
		if GSPropBodyLook.add_model(_flourish, "bell", Vector3(0.62, 0.52, 0.62), def.get("colours", []), Vector3(0, -0.28, 0)) == null:
			var _bell := GSPropBodyLook.add(_flourish, GSPropBodyLook.cylinder(0.3, 0.42, 0.13, 16), _mat(1, 0.25), Transform3D(Basis.IDENTITY, Vector3(0, -0.3, 0)))
		var _rope := GSPropBodyLook.rod(_flourish, Vector3(0, -0.5, 0), Vector3(0, -1.2, 0), 0.015, GSPropBodyLook.material(Color(0.8, 0.75, 0.6)))


## Tells the listening [GSPropBodySenses], once a step, that this toy was used or sent home.
func note_change() -> void:
	if _changes_wanted:
		_changes_wanted = false
		_changes.append(self)
