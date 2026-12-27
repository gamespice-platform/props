extends "props_selftest_toy_push.gd"

## A map's physics props through [GSPropPhysField]: the bodies a row makes, people, shots and blasts, and a client's copy.
## Without GameSpice Sim's GSSimPropField the field must be off and leave nothing behind.

const FAR := Vector3(0.0, 300.0, 0.0)
const BARREL := {"kind": "barrel", "mass": 40.0, "health": 30.0, "material": "metal",
		"explode": {"damage": 150.0, "radius": 6.0, "force": 12.0}}
const CRATE := {"kind": "crate", "mass": 20.0, "health": 40.0, "material": "wood"}

var _news: Array[String] = []
var _packets: Array[PackedByteArray] = []


func _test_phys() -> void:
	_test_phys_rows()
	await _test_phys_field()


func _test_phys_rows() -> void:
	_section("physics prop rows: the body of a row")
	var rows := GSPropPhysField.Rows
	var row := {"at": [1.0, 2.0, 3.0], "yaw": 90.0, "size": [2.0, 1.0, 0.5], "phys": CRATE}
	var plain := rows.solid_of(row, {})
	_check(plain["size"].is_equal_approx(Vector3(2.0, 1.0, 0.5)) and plain["transform"].origin.is_equal_approx(Vector3(1.0, 2.5, 3.0)),
		"a row with no stand-in stands on its place", str(plain))
	var side := rows.solid_of({"at": [1.0, 2.0, 3.0], "size": 0.8, "scale": 1.5}, {})
	_check(side["size"].is_equal_approx(Vector3.ONE * 1.2) and side["transform"].origin.is_equal_approx(Vector3(1.0, 2.6, 3.0)),
		"a size of one number is the longest side, times the scale", str(side))
	var tipped := rows.basis_of({"yaw": 90.0, "angles": [90.0, 90.0, 0.0]})
	_check((tipped * Vector3.RIGHT).is_equal_approx(Vector3.DOWN) and rows.basis_of({"angles": 3}).is_equal_approx(Basis.IDENTITY),
		"a tilted row's pitch tips its front down", str(tipped))
	var mid := rows.solid_of({"at": [1.0, 2.0, 3.0], "middle": [1.0, 5.0, 3.0], "size": [1.0, 2.0, 1.0]}, {})
	_check(mid["transform"].origin.is_equal_approx(Vector3(1.0, 5.0, 3.0)), "a row's middle is where its box is", str(mid))
	var boxes := GSPropPhysField.boxes_of([[9, 9, 9, 1, 1, 1], [4, 1, 0, 1, 2, 1, 30]], [1, 7])
	var solid := rows.solid_of(row, {"boxes": boxes})
	_check(boxes.size() == 1 and solid["size"].is_equal_approx(Vector3(1.0, 2.0, 1.0))
		and solid["transform"].origin.is_equal_approx(Vector3(4.0, 1.0, 0.0)),
		"the dropped boxes make the body, turned as they are; an index out of the list is left", str(solid))
	var hull := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.BACK])
	var part: Dictionary = rows.solid_of(row, {"hulls": [hull]})["shapes"][0]
	var points: PackedVector3Array = (part["shape"] as ConvexPolygonShape3D).points
	var home: Transform3D = rows.solid_of(row, {"hulls": [hull]})["transform"]
	_check((home * points[1]).is_equal_approx(Vector3.RIGHT), "a hull stays where the map has it", str(home * points[1]))
	var def := rows.def_of({"phys": {"material": "stone"}}, Vector3.ONE)
	_check(is_equal_approx(def["mass"], 900.0) and not def.has("explode"), "a row with no mass is weighed by its size", str(def))
	_done()


func _test_phys_field() -> void:
	_section("physics props: people, shots, blasts, chains and a client's copy")
	var on := GSPropPhysField.available()
	print("COUNT GSSimPropField: class loaded %s" % on)
	var floor_body := StaticBody3D.new()
	var slab := CollisionShape3D.new()
	slab.shape = BoxShape3D.new()
	(slab.shape as BoxShape3D).size = Vector3(80.0, 1.0, 80.0)
	floor_body.add_child(slab)
	floor_body.position = FAR + Vector3(0.0, -0.5, 0.0)
	_world.add_child(floor_body)
	var host := _phys_field(true)
	var copy := _phys_field(false)
	var rows := [_phys_row(0.0, CRATE), _phys_row(8.0, BARREL), _phys_row(11.0, BARREL), _phys_row(-20.0, CRATE)]
	_check(host.build(rows) == (4 if on else 0), "every row is a body with the library, none without", str(host.bodies().size()))
	copy.build(rows)
	if on:
		await _check_phys_play(host, copy)
	else:
		_check(host.get_child_count() == 0 and host.snapshot().is_empty(), "off: no node, no packet")
		for i in 9:
			_check(true, "off: nothing to play (%d)" % i)
	host.clear()
	copy.clear()
	for node: Node in [host, copy, floor_body]:
		node.queue_free()
	await _step_physics(2)
	_done()


func _check_phys_play(host: GSPropPhysField, copy: GSPropPhysField) -> void:
	await _phys_ticks(host, 10, PackedVector3Array(), PackedVector3Array())
	_check(_check_late_tint(copy), "a barrel drawn after build colours its pieces, a crate and the flames do not", str(copy.tint_of(1)))
	var crate := host.body_of(0)
	var start := crate.global_position
	for i in 40:
		var feet := FAR + Vector3(-1.2 + i / 30.0, 0.0, 0.0)
		await _phys_ticks(host, 1, PackedVector3Array([feet]), PackedVector3Array([Vector3(2.0, 0.0, 0.0)]))
	_check(crate.global_position.x > start.x + 0.2, "somebody walks a crate along", str(crate.global_position - start))
	await _phys_ticks(host, 60, PackedVector3Array(), PackedVector3Array())  # until it has come to rest
	host.send = func(bytes: PackedByteArray, _reliable: bool) -> void: _packets.append(bytes)
	_check(copy.receive(host.snapshot()), "a joiner takes the snapshot")
	var pushed := copy.body_of(0)
	for i in 30:
		await get_tree().process_frame
	_check(pushed.global_position.distance_to(crate.global_position) < 0.1 and pushed.freeze,
		"and has the crate where it was pushed, moved and not solved", "%s vs %s" % [pushed.global_position, crate.global_position])

	var far := host.body_of(3)
	far.call(&"shot", 10.0, far.global_position + Vector3(0.0, 0.2, 0.4), Vector3.FORWARD, 7)
	await _phys_ticks(host, 6, PackedVector3Array(), PackedVector3Array())
	_check(far.linear_velocity.z < -0.05 or far.global_position.z < -0.02, "a shot knocks a prop along its way", str(far.linear_velocity))
	far.call(&"hurt", 100.0, far.global_position, &"bullet", 7)
	_news.clear()
	await _phys_ticks(host, 1, PackedVector3Array(), PackedVector3Array())
	_check(_news == ["broke 3 by 7"] and far.call(&"is_broken") and not far.visible, "a crate out of health breaks and is gone", str(_news))

	_news.clear()
	host.body_of(1).call(&"hurt", 200.0, Vector3.ZERO, &"bullet", 9)
	await _phys_ticks(host, 60, PackedVector3Array(), PackedVector3Array())
	_check(_news.has("exploded 1 by 9") and _news.has("exploded 2 by 9"),
		"a barrel blows up, sets off the next, and both are the shooter's", str(_news))
	var bad := PackedByteArray([250, 1, 2])
	_check(not copy.receive(bad), "a packet that is not one is refused")
	_news.clear()
	host.publish()
	for bytes in _packets:
		copy.receive(bytes)
	for i in 20:
		await get_tree().process_frame
	_check(_news.has("exploded 1 by 0") and copy.body_of(1).call(&"is_broken") and not copy.body_of(1).visible,
		"a client is told and loses the barrel too", str(_news))
	host.reset()
	await _phys_ticks(host, 2, PackedVector3Array(), PackedVector3Array())
	_check(not host.body_of(1).call(&"is_broken") and host.body_of(1).visible and crate.global_position.distance_to(start) < 0.1,
		"a new round has every prop back", str(crate.global_position - start))


func _check_late_tint(copy: GSPropPhysField) -> bool:
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.8, 0.1, 0.1)
	for id in [0, 1]:
		var drawn := MeshInstance3D.new()
		drawn.mesh = BoxMesh.new()
		(drawn.mesh as BoxMesh).material = paint
		copy.body_of(id).add_child(drawn)
	return copy.tint_of(1).is_equal_approx(paint.albedo_color) and copy.tint_of(0).a == 0.0 and copy.tint_of(2).a == 0.0 \
		and copy.row_of(1).get("model") == "crate"


func _phys_field(authoritative: bool) -> GSPropPhysField:
	var field := GSPropPhysField.new()
	field.authoritative = authoritative
	field.draw = not authoritative
	if not authoritative:
		field.prop_layer = 1 << 20
		field.prop_mask = 0
	field.broke.connect(func(id: int, _at: Vector3, by: int) -> void: _news.append("broke %d by %d" % [id, by]))
	field.exploded.connect(func(id: int, _at: Vector3, _damage: float, _radius: float, _force: float, by: int) -> void:
		_news.append("exploded %d by %d" % [id, by]))
	_world.add_child(field)
	return field


func _phys_row(x: float, phys: Dictionary) -> Dictionary:
	return {"model": "crate", "at": [FAR.x + x, FAR.y, FAR.z], "yaw": 0.0, "size": [0.8, 0.8, 0.8], "phys": phys}


func _phys_ticks(field: GSPropPhysField, ticks: int, feet: PackedVector3Array, velocities: PackedVector3Array) -> void:
	for i in ticks:
		await get_tree().physics_frame
		field.step(1.0 / Engine.physics_ticks_per_second, feet, velocities, PackedFloat64Array([0.4]), PackedFloat64Array([1.8]))
