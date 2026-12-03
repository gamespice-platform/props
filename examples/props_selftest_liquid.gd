extends "props_selftest_break.gd"

## The liquid index: the same first liquid and the same push as the plain walk of every box.


func _test_liquid_index() -> void:
	_section("liquids on a grid: the same answers as the walk")

	var water := _Liquid.new()
	var surface := func(material: Variant) -> Variant: return water if material == &"water" else null
	var liquids := [{"box": AABB(Vector3(-5, -5, -5), Vector3(10, 5, 10)), "material": &"water"}]

	var many: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 14832
	for i: int in 300:
		var corner := Vector3(rng.randf_range(-200.0, 200.0), rng.randf_range(-10.0, 0.0), rng.randf_range(-200.0, 200.0))
		var size := Vector3(rng.randf_range(0.5, 40.0), rng.randf_range(0.5, 6.0), rng.randf_range(0.5, 40.0))
		if i == 7:
			size = Vector3(900.0, 2.0, 900.0)
		many.append({"box": AABB(corner, size), "material": &"water" if i % 3 != 0 else &"oil"})
	var index := GSLiquidIndex.new(many, 2.0)
	_check(index.is_for(many) and not index.is_for(many.duplicate()), "an index knows the list it was built from")
	var mismatches := 0
	var hits := 0
	for n: int in 4000:
		var at := Vector3(rng.randf_range(-260.0, 260.0), rng.randf_range(-14.0, 4.0), rng.randf_range(-260.0, 260.0))
		var linear := -1
		for i: int in many.size():
			if (many[i]["box"] as AABB).grow(2.0).has_point(at):
				linear = i
				break
		var indexed := index.first_near(at, 2.0)
		if indexed != linear:
			mismatches += 1
		if linear >= 0:
			hits += 1
		if GSPropBuoyancy.near_liquid_in(at, index) != GSPropBuoyancy.near_liquid(at, many):
			mismatches += 1
	_check(mismatches == 0 and hits > 100, "the index finds the same first liquid as the walk, for 4000 seeded points", "%d mismatches, %d hits" % [mismatches, hits])
	var crowded := 0
	for n: int in 50:
		crowded = maxi(crowded, index.candidates(Vector3(rng.randf_range(-200.0, 200.0), 0.0, rng.randf_range(-200.0, 200.0))).size())
	_check(index.candidates(Vector3(5000, 0, 5000)).is_empty() and crowded < 40, "a cell holds only the boxes near it", "far %d, most %d" % [index.candidates(Vector3(5000, 0, 5000)).size(), crowded])
	var few := GSLiquidIndex.new(liquids, 2.0)
	_check(few.first_near(Vector3(0, -1, 0), 2.0) == 0 and few.first_near(Vector3(0, 9, 0), 2.0) == -1, "a short list is walked directly")

	var walked := RigidBody3D.new()
	var indexed_body := RigidBody3D.new()
	for each: RigidBody3D in [walked, indexed_body]:
		each.mass = 1.0
		each.gravity_scale = 0.0
		each.add_child(_unit_shape())
		_world.add_child(each)
	# Apart, and clear of the floater, so neither is pushed by a neighbour; at one depth, so the liquid pushes both alike.
	walked.global_position = Vector3(3.0, -1.0, 3.0)
	indexed_body.global_position = Vector3(-3.0, -1.0, -3.0)
	var big := [{"box": AABB(Vector3(50, -5, 50), Vector3(4, 5, 4)), "material": &"water"}]
	big.append_array(liquids)
	for i: int in 12:
		big.append({"box": AABB(Vector3(100 + i * 10, -5, 0), Vector3(4, 5, 4)), "material": &"water"})
	var big_index := GSLiquidIndex.new(big, 2.0)
	var acted_walk := GSPropBuoyancy.apply(walked, 1.0, 0.25, 100.0, big, surface, 1.0 / 60.0, 9.8)
	var acted_index := GSPropBuoyancy.apply_indexed(indexed_body, 1.0, 0.25, 100.0, big_index, surface, 1.0 / 60.0, 9.8)
	await get_tree().physics_frame
	_check(acted_walk and acted_index and walked.linear_velocity.is_equal_approx(indexed_body.linear_velocity), "apply_indexed pushes as apply does", "%s vs %s" % [walked.linear_velocity, indexed_body.linear_velocity])
	walked.queue_free()
	indexed_body.queue_free()
	_done()
