extends "props_selftest_toy_reuse.gd"

## A roster walking into a box of toys: GameSpice Sim's push against the script's, and the overrides it must keep.


func _test_toy_push() -> void:
	_section("toy pushes: native gives the script's exact answer, a roster in one call, overrides kept")
	var was := GSPropBodyPush.native
	var made := _scatter_box(200)
	var box: GSPropBodyBox = made[1]
	GSPropBodyPush.native = true
	await _step_physics(30)
	var loaded := ClassDB.class_exists(GSPropBodyPush.NATIVE_CLASS)
	var crowd := _crowd(box)
	var singly := _outcome(box, crowd, true, false)
	var before := box._push.pushes()
	var roster := _outcome(box, crowd, true, true)
	var native_pushes := box._push.pushes() - before
	var by_script := _outcome(box, crowd, false, false)
	var script_roster := _outcome(box, crowd, false, true)
	print("COUNT GSSimToyPush: %d native pushes of %d, class loaded %s" % [native_pushes, int(roster[0]), loaded])
	_check(int(by_script[0]) > 20, "the crowd walks into enough toys to compare", "%s pushes" % by_script[0])
	_check(singly == by_script, "a person at a time: the same toys, velocities and sleepers as in script",
		_first_difference(box, singly, by_script))
	_check(roster == by_script and script_roster == by_script, "push_all: the same as each person alone, native or not",
		"%s, %s vs %s pushes" % [roster[0], script_roster[0], by_script[0]])
	_check((native_pushes > 0) == loaded and native_pushes <= int(roster[0]), "the native pushes loose toys when it is loaded",
		"%d of %s" % [native_pushes, roster[0]])

	GSPropBodyPush.native = true
	await _check_settled(box)
	await _check_push_overrides(box)
	GSPropBodyPush.native = was
	made[0].queue_free()
	_done()


## A hundred and twenty people round the toys, moving: `[feet, velocities, radii, heights]`.
func _crowd(box: GSPropBodyBox) -> Array:
	var rng := GSRandomStream.new(41, &"toy_push")
	var feet := PackedVector3Array()
	var velocities := PackedVector3Array()
	for i in 120:
		var at := box.toys[(i * 7) % box.count()].global_position
		if box.toys[(i * 7) % box.count()].body != null:
			at = box.toys[(i * 7) % box.count()].body.global_position
		feet.append(Vector3(at.x + rng.next_range_f(-0.6, 0.6), at.y - 0.4, at.z + rng.next_range_f(-0.6, 0.6)))
		velocities.append(Vector3(rng.next_range_f(-6, 6), 0, rng.next_range_f(-6, 6)))
	return [feet, velocities, PackedFloat64Array([0.35]), PackedFloat64Array([1.8])]


## The box after [param crowd] walked through it once from the same start: pushes, then what each toy came to.
func _outcome(box: GSPropBodyBox, crowd: Array, native: bool, together: bool) -> Array:
	GSPropBodyPush.native = native
	for i in box.count():
		var t := box.toys[i]
		t.touched_at = -1.0
		t._spin = Vector3.ZERO
		if t.body != null and not t._driven:
			t.body.linear_velocity = Vector3(i % 3, 0, i % 5) * 0.3
			t.body.angular_velocity = Vector3.ZERO
			t.body.sleeping = i % 2 == 0
	var n := 0
	if together:
		n = box.push_all(crowd[0], crowd[1], crowd[2], crowd[3])
	else:
		for i in (crowd[0] as PackedVector3Array).size():
			n += box.push_from(crowd[0][i], crowd[1][i], 0.35, 1.8)
	var out: Array = [n]
	for t in box.toys:
		out.append(t.touched_at)
		out.append(t._spin)
		if t.body != null:
			out.append(t.body.sleeping)
			for state: PhysicsServer3D.BodyState in [PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY]:
				out.append(PhysicsServer3D.body_get_state(t.body.get_rid(), state))
	return out


## Where two outcomes of [param box] part: the toy, its kind, which of its values, and both.
func _first_difference(box: GSPropBodyBox, a: Array, b: Array) -> String:
	var at := 1
	for i in box.count():
		var t := box.toys[i]
		for k in 5 if t.body != null else 2:
			if a[at] != b[at]:
				return "toy %d %s driven %s value %d: %s vs %s" % [i, t.kind, t._driven, k, a[at], b[at]]
			at += 1
	return "none"


## A toy left asleep for good is still seen when it is moved out of the map.
func _check_settled(box: GSPropBodyBox) -> void:
	for t in box.toys:
		if t.body != null and not t._driven:
			t.body.linear_velocity = Vector3.ZERO
			t.body.angular_velocity = Vector3.ZERO
			t.body.sleeping = true
	for _i in 40:
		box.advance(1.0 / 60.0)
		await get_tree().physics_frame
	var asleep: GSPropBody = null
	for t in box.toys:
		if t.body != null and t.body.sleeping and box._settled(t):
			asleep = t
	var gone: Array[GSPropBody] = []
	var hear := func(t: GSPropBody) -> void: gone.append(t)
	var _c := box.lost.connect(hear)
	box.advance(1.0 / 60.0)
	var quiet := gone.is_empty()
	if asleep != null:
		asleep.body.global_position = Vector3(0, box.kill_y - 5.0, 0)
		asleep.body.sleeping = true
	box.advance(1.0 / 60.0)
	box.lost.disconnect(hear)
	_check(asleep != null and quiet and gone == [asleep], "a settled sleeper put below the map is lost on the next tick",
		"%d lost" % gone.size())


## A toy that takes its own pushes and bears a person.
class ProudToy extends GSPropBody:
	var pushed := 0
	var stood := 0

	func push_from(_feet: Vector3, _velocity: Vector3, _r: float, _h: float, _scale: float = 1.0) -> bool:
		pushed += 1
		return true

	func stand_on(_feet: Vector3, _mass: float, _gravity: float) -> bool:
		stood += 1
		return true


## A box that takes each person itself.
class ProudBox extends GSPropBodyBox:
	var walked := 0

	func push_from(feet: Vector3, velocity: Vector3, radius: float, height: float) -> int:
		walked += 1
		return super(feet, velocity, radius, height)


func _check_push_overrides(box: GSPropBodyBox) -> void:
	var proud := ProudToy.new()
	box.add_child(proud)
	proud.position = Vector3(300, 0, 300)
	proud.build(box.catalogue.get_def(&"beach_ball"), {"toy": "beach_ball", "at": [300, 0, 300]}, {})
	box.toys.append(proud)
	await _step_physics(1)
	var at := PackedVector3Array([proud.body.global_position])
	var n := box.push_all(at, PackedVector3Array([Vector3.RIGHT]), PackedFloat64Array([0.35]), PackedFloat64Array([1.8]))
	n += box.stand_on(at[0], 80.0)
	_check(proud.pushed == 1 and proud.stood == 1 and n == 2, "a toy that overrides push_from and stand_on is still asked with native on",
		"%d, %d" % [proud.pushed, proud.stood])
	var own := ProudBox.new()
	add_child(own)
	var _n := own.push_all(PackedVector3Array([Vector3.ZERO, Vector3.ONE]), PackedVector3Array([Vector3.ZERO, Vector3.ONE]),
		PackedFloat64Array([0.35]), PackedFloat64Array([1.8]))
	_check(own.walked == 2, "a box that overrides push_from takes each person of push_all", str(own.walked))
	own.queue_free()
