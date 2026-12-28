extends "props_selftest_toy_reuse.gd"

## A roster walking into a box of toys: GameSpice Sim's push against a plain walk over every toy, and the overrides it must keep.


func _test_toy_push() -> void:
	_section("toy pushes: the same as asking every toy, a roster in one call, overrides kept")
	var made := _scatter_box(200)
	var box: GSPropBodyBox = made[1]
	await _step_physics(30)
	var crowd := _crowd(box)
	var singly := _outcome(box, crowd, Walk.SINGLY)
	var before := box._push.pushes()
	var roster := _outcome(box, crowd, Walk.TOGETHER)
	var native_pushes := box._push.pushes() - before
	var by_script := _outcome(box, crowd, Walk.EVERY_TOY)
	print("COUNT GSSimToyPush: %d native pushes of %d" % [native_pushes, int(roster[0])])
	_check(int(by_script[0]) > 20, "the crowd walks into enough toys to compare", "%s pushes" % by_script[0])
	_check(singly == by_script, "a person at a time: the same toys, velocities and sleepers as every toy asked",
		_first_difference(box, singly, by_script))
	_check(roster == by_script, "push_all: the same as each person alone",
		"%s vs %s pushes" % [roster[0], by_script[0]])
	_check(native_pushes > 0 and native_pushes <= int(roster[0]), "loose toys are pushed in GameSpice Sim",
		"%d of %s" % [native_pushes, roster[0]])

	await _check_settled(box)
	_check_swings(box)
	_check_tend(box)
	_check_tick_overrides(box)
	await _check_push_overrides(box)
	made[0].queue_free()
	_done()


enum Walk { SINGLY, TOGETHER, EVERY_TOY }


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
func _outcome(box: GSPropBodyBox, crowd: Array, how: Walk) -> Array:
	for i in box.count():
		var t := box.toys[i]
		t.touched_at = -1.0
		t._spin = Vector3.ZERO
		if t.body != null and not t._driven:
			t.body.linear_velocity = Vector3(i % 3, 0, i % 5) * 0.3
			t.body.angular_velocity = Vector3.ZERO
			t.body.sleeping = i % 2 == 0
	var n := 0
	if how == Walk.TOGETHER:
		n = box.push_all(crowd[0], crowd[1], crowd[2], crowd[3])
	else:
		for i in (crowd[0] as PackedVector3Array).size():
			if how == Walk.SINGLY:
				n += box.push_from(crowd[0][i], crowd[1][i], 0.35, 1.8)
			else:
				n += box.push_from_unfiltered(crowd[0][i], crowd[1][i], 0.35, 1.8)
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


## The hinged toys after two seconds of the same shoves: they move, the same again once taken back, and not when dropped.
func _check_swings(box: GSPropBodyBox) -> void:
	var hinged: Array[GSPropBody] = []
	for t in box.toys:
		if t._driven:
			hinged.append(t)
	var first := _swung(box, hinged)
	var held := box._swings.native_count()
	var hung: Array[Transform3D] = []
	for t in hinged:
		hung.append(t.body.transform)
		box._swings.drop(t)
	box._swings._physics_process(1.0 / 60.0)
	var still := true
	for i in hinged.size():
		still = still and hinged[i].body.transform == hung[i]
	var left := box._swings.native_count()
	for t in hinged:
		box._swings.take(t)
	var again := _swung(box, hinged)
	print("COUNT GSSimToySwings: %d toys" % held)
	_check(first.size() > 5 and first == again and first[2] != first[-1],
		"hinged toys swing in GameSpice Sim, and the same again once taken back", "%d values" % first.size())
	_check(held == hinged.size() and left == 0 and still, "every hinged toy is held in GameSpice Sim, none once dropped",
		"%d, %d" % [held, left])


func _swung(box: GSPropBodyBox, hinged: Array[GSPropBody]) -> Array:
	for t in hinged:
		t._angle = Vector3.ZERO
		t._spin = Vector3(0.7, 1.9, -0.4) * t._axes()
		t._torque = Vector3.ZERO
	var out: Array = []
	for tick in 120:
		for t in hinged:
			if tick % 40 < 15:
				t._torque += Vector3(60, 0, 90) * t._axes()
		box._swings._physics_process(1.0 / 60.0)
		if tick % 30 == 29:
			for t in hinged:
				out.append_array([t._angle, t._spin, t.body.transform])
	return out


## The box's own tick, in GameSpice Sim and as a box that decides its losses itself: who rests, sleeps, stays awake past the cap, and is lost.
func _check_tend(box: GSPropBodyBox) -> void:
	var by_kernel := _tended(box, true)
	var held := box._push.holds_rests()
	var by_script := _tended(box, false)
	_check(by_kernel == by_script and int(by_script[0]) == 1, "the box's tick is the same in GameSpice Sim as toy by toy",
		"%s and %s lost, first apart at %d" % [by_kernel[0], by_script[0], _first_apart(by_kernel, by_script)])
	_check(held and not box._push.holds_rests(), "the rests are held in GameSpice Sim, and handed back", str(held))
	box._push._own_tend = false


func _first_apart(a: Array, b: Array) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())


func _tended(box: GSPropBodyBox, native: bool) -> Array:
	box._push.take_back()
	box._push.unsettle()
	box._calm.clear()
	box._rested.clear()
	box._push._own_tend = not native
	var loose: Array[GSPropBody] = []
	for t in box.toys:
		if t.body != null and not t._driven:
			t.still_for = 0.0
			t.touched_at = float(loose.size() % 7)
			t.body.sleeping = false
			loose.append(t)
	loose[3].body.global_position = loose[3].rest.origin
	var out: Array = [0]
	var hear := func(_t: GSPropBody) -> void: out[0] += 1
	var _c := box.lost.connect(hear)
	for tick in 120:
		for i in loose.size():
			if tick % 45 == 0:
				loose[i].body.sleeping = false
				loose[i].body.linear_velocity = Vector3(i % 4, 0, 0) * 0.04 * float(1 + i % 5)
				loose[i].body.angular_velocity = Vector3.ZERO
		if tick == 70:
			loose[3].body.global_position = Vector3(0, box.kill_y - 5.0, 0)
		box.advance(1.0 / 60.0)
		if tick % 10 == 9:
			for t in box.toys:
				out.append(box.has_rested(t))
				if t.body != null:
					out.append_array([t.body.sleeping, t.body.linear_velocity, t.body.global_position])
	box.lost.disconnect(hear)
	return out


## A box that decides itself what is lost.
class KeepingBox extends GSPropBodyBox:
	var asked := 0

	func _lost(_t: GSPropBody, _delta: float) -> bool:
		asked += 1
		return false


## A hinged toy that turns its own way.
class OwnHinge extends GSPropBody:
	func _axes() -> Vector3:
		return Vector3.UP


func _check_tick_overrides(box: GSPropBodyBox) -> void:
	var own := KeepingBox.new()
	own.catalogue = box.catalogue
	add_child(own)
	var _t := own.add_toy(&"beach_ball", Vector3(0, 400, 0))
	own.advance(1.0 / 60.0)
	_check(own.asked == 1, "a box that overrides _lost is still asked with native on", str(own.asked))
	var hinge := OwnHinge.new()
	own.add_child(hinge)
	hinge.build(box.catalogue.get_def(&"seesaw"), {"toy": "seesaw", "at": [0, 0, 0]}, {})
	own._swing(hinge)
	hinge._spin = Vector3.ONE
	own._swings._physics_process(1.0 / 60.0)
	_check(hinge._row >= 0 and hinge._angle.y > 0.0 and hinge._angle.x == 0.0 and hinge._angle.z == 0.0,
		"a hinged toy with its own axes turns about them", "row %d, %s" % [hinge._row, hinge._angle])
	own.queue_free()
