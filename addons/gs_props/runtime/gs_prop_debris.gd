extends Node3D

## What is left of a barrel that blew up: its lid, its bottom and torn, curled side panels in its own colour, thrown on
## every client from the event's seed. Drawing only: nothing collides with a piece, pieces only with the world. Pooled, moved by the
## physics server, no script per frame.

const PANELS := 4
const COLUMNS := 7
const LINES := 5

## Pieces kept at once; the oldest make way. 0 is no limit.
var pieces_max := 64
## Seconds a piece lies there before it goes.
var keep := 8.0
var walls := 1

var _pieces: Array[RigidBody3D] = []
var _busy := PackedInt64Array()
var _turn := 0
var _next := 0
var _panels: Array[ArrayMesh] = []
var _lid: ArrayMesh = null
var _bottom: ArrayMesh = null
var _metals := {}


## Throws the pieces of a barrel of [param size] at [param from] (its middle and turn). [param along] is where the hit that did it
## went, which the pieces lean to. A [param tint] with no alpha is bare metal.
# hot-script: once per explosion, client effect only
func burst(from: Transform3D, size: Vector3, tint: Color, along: Vector3, seed_value: int) -> void:
	_meshes()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var metal := _metal(tint)
	_turn += 1
	var thrown: Array[RigidBody3D] = []
	var lean := along.normalized() * 2.0
	var up := from.basis.y
	# The lid goes like a shell, along the barrel's own axis.
	var lid := _take(_lid, metal, size, Vector3(size.x, 0.06, size.z))
	_go(lid, from.translated_local(Vector3(0, size.y * 0.5, 0)), up * rng.randf_range(9.0, 15.0) + _any(rng) * 2.0 + lean, rng, 9.0)
	thrown.append(lid)
	var bottom := _take(_bottom, metal, size, Vector3(size.x, size.y * 0.18, size.z))
	_go(bottom, from.translated_local(Vector3(0, size.y * -0.41, 0)), up * rng.randf_range(1.0, 4.0) + _any(rng) * 3.0 + lean, rng, 6.0)
	thrown.append(bottom)
	var start := rng.randf() * TAU
	for i in PANELS:
		var angle := start + TAU * i / PANELS
		var out := from.basis * Vector3(sin(angle), 0, cos(angle))
		var panel := _take(_panels[i], metal, size, Vector3(size.x * 0.62, size.y * 0.7, 0.08))
		var place := from * Transform3D(Basis(Vector3.UP, angle), Vector3(sin(angle) * size.x, 0, cos(angle) * size.z) * 0.5)
		_go(panel, place, out * rng.randf_range(6.0, 13.0) + Vector3.UP * rng.randf_range(2.0, 7.0) + lean, rng, 14.0)
		thrown.append(panel)
	var turn := _turn
	var t := create_tween()
	t.tween_interval(maxf(keep, 0.1))
	t.tween_callback(_park.bind(thrown, turn))


# hot-script: when a map is cleared
func stop() -> void:
	for i in _pieces.size():
		_rest(i)


# hot-script: for tests and a console, never in a tick
## How many pieces are out.
func live_count() -> int:
	var n := 0
	for piece in _pieces:
		n += int(piece.visible)
	return n


func warm_items() -> Array[Resource]:
	_meshes()
	var mesh := _lid.duplicate() as ArrayMesh
	mesh.surface_set_material(0, _metal(Color.TRANSPARENT))
	return [mesh]


# hot-script: once per explosion, when its pieces are done
func _park(thrown: Array[RigidBody3D], turn: int) -> void:
	for piece in thrown:
		var i: int = piece.get_meta(&"slot")
		# Taken for a later burst since.
		if _busy[i] == turn:
			_rest(i)


# hot-script: once per explosion, when its pieces are done
func _rest(i: int) -> void:
	var piece := _pieces[i]
	_busy[i] = 0
	piece.visible = false
	piece.freeze = true
	piece.collision_mask = 0


# hot-script: a few per explosion, client effect only
func _take(mesh: Mesh, material: Material, size: Vector3, solid: Vector3) -> RigidBody3D:
	var i := _busy.find(0)
	if i < 0:
		if pieces_max > 0 and _pieces.size() >= pieces_max:
			i = _next % _pieces.size()
			_next += 1
		else:
			i = _pieces.size()
			_pieces.append(_make(i))
			_busy.append(0)
	_busy[i] = _turn
	var piece := _pieces[i]
	var drawn := piece.get_child(0) as MeshInstance3D
	drawn.mesh = mesh
	drawn.material_override = material
	drawn.scale = size
	((piece.get_child(1) as CollisionShape3D).shape as BoxShape3D).size = solid.max(Vector3.ONE * 0.05)
	return piece


func _make(i: int) -> RigidBody3D:
	var piece := RigidBody3D.new()
	piece.name = "Piece%d" % i
	piece.set_meta(&"slot", i)
	piece.set_meta(&"disaster_immune", true)
	piece.collision_layer = 0
	piece.mass = 3.0
	piece.angular_damp = 0.8
	piece.linear_damp = 0.15
	piece.top_level = true
	var surface := PhysicsMaterial.new()
	surface.bounce = 0.3
	surface.friction = 0.6
	piece.physics_material_override = surface
	piece.add_child(MeshInstance3D.new())
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	piece.add_child(shape)
	add_child(piece)
	return piece


# hot-script: a few per explosion, client effect only
func _go(piece: RigidBody3D, at: Transform3D, velocity: Vector3, rng: RandomNumberGenerator, spin: float) -> void:
	piece.collision_mask = walls
	piece.global_transform = at.orthonormalized()
	piece.freeze = false
	piece.sleeping = false
	piece.linear_velocity = velocity
	piece.angular_velocity = _any(rng) * spin
	piece.visible = true
	piece.reset_physics_interpolation()


# hot-script: a few per explosion, client effect only
func _any(rng: RandomNumberGenerator) -> Vector3:
	return Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))


# hot-script: once per colour of barrel
func _metal(tint: Color) -> StandardMaterial3D:
	var colour := Color(0.42, 0.4, 0.38) if tint.a <= 0.0 else tint
	var key := colour.to_rgba32()
	if not _metals.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = colour
		m.vertex_color_use_as_albedo = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.metallic = 0.35
		m.roughness = 0.6
		_metals[key] = m
	return _metals[key]


# hot-script: once per match, the first time it is drawn
## Unit pieces (a barrel 1 wide, 1 high), scaled to the prop.
func _meshes() -> void:
	if _lid != null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	_lid = _disc(0.03, rng)
	_bottom = _disc(0.18, rng)
	for i in PANELS:
		_panels.append(_panel(rng))


# hot-script: once per match, the first time it is drawn
## A quarter of the wall about its own middle (+Z outward), ragged at every edge and curled open.
func _panel(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := PI / PANELS
	var curl := rng.randf_range(0.12, 0.3)
	for y in LINES:
		for x in COLUMNS:
			var u := x / float(COLUMNS - 1) * 2.0 - 1.0
			var w := y / float(LINES - 1) * 2.0 - 1.0
			var edge := maxf(absf(u), absf(w))
			var torn := rng.randf_range(0.0, 0.2) if edge >= 1.0 else 0.0
			var angle := u * half * (1.0 - torn)
			var bent := curl * w * w + rng.randf_range(-0.012, 0.012)
			st.set_color(_burn(edge, rng))
			st.set_uv(Vector2(u, w) * 0.5 + Vector2.ONE * 0.5)
			st.add_vertex(Vector3(sin(angle) * 0.5, w * 0.5 * (1.0 - torn), cos(angle) * 0.5 - 0.5 + bent))
	for y in LINES - 1:
		for x in COLUMNS - 1:
			var a := y * COLUMNS + x
			for i: int in [a, a + COLUMNS, a + 1, a + 1, a + COLUMNS, a + COLUMNS + 1]:
				st.add_index(i)
	st.generate_normals()
	return st.commit()


# hot-script: once per match, the first time it is drawn
## An end of the barrel: a dented disc about its own middle with a torn rim [param tall] high.
func _disc(tall: float, rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := 18
	st.set_color(_burn(0.3, rng))
	st.add_vertex(Vector3(0, -tall * 0.5 + 0.02, 0))
	for i in sides:
		var way := Vector3(sin(TAU * i / sides), 0, cos(TAU * i / sides))
		st.set_color(_burn(0.7, rng))
		st.add_vertex(way * 0.5 + Vector3.UP * (-tall * 0.5))
		st.set_color(_burn(1.0, rng))
		st.add_vertex(way * rng.randf_range(0.48, 0.53) + Vector3.UP * (tall * rng.randf_range(0.1, 0.5)))
	for i in sides:
		var a := 1 + i * 2
		var b := 1 + (i + 1) % sides * 2
		for k: int in [0, a, b, a, a + 1, b, b, a + 1, b + 1]:
			st.add_index(k)
	st.generate_normals()
	return st.commit()


## The paint is burnt off towards an edge.
func _burn(edge: float, rng: RandomNumberGenerator) -> Color:
	var left := clampf(1.15 - edge * edge * 0.95 + rng.randf_range(-0.12, 0.12), 0.08, 1.0)
	return Color(left, left * 0.97, left * 0.94)
