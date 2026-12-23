extends "props_selftest_toys.gd"

## A rebuild with `reuse_toys`: the loose toys moved home, the rest made anew, and the painted
## meshes shared.


func _test_toy_reuse() -> void:
	_section("a rebuild with reuse_toys moves the loose toys home instead of making new ones")
	var made := _toy_world(true)
	var holder: Node3D = made[0]
	var toys: GSPropBodyBox = made[1]
	var ids := toys.catalogue.ids()
	var ball_index := ids.find("beach_ball")
	var lamp_index := ids.find("lamp_post")
	var ball := toys.toy(ball_index)
	var lamp := toys.toy(lamp_index)
	var ball_rid := ball.body.get_rid()
	var others := GSPropBody.new()
	toys.add_child(others)
	others.build(toys.catalogue.get_def(&"beach_ball"), {"toy": "beach_ball", "at": [0, 0, 0]}, {})
	_check(_mesh_of(others) == _mesh_of(ball) and _mesh_of(ball) != null,
		"two beach balls share one painted mesh")
	toys.remove_child(others)
	others.free()

	# Knock the ball about, then build the next map: every toy moved four metres along.
	ball.body.linear_velocity = Vector3(5, 3, 0)
	await _step_physics(10)
	var placements: Array = []
	var x := 0.0
	for id in ids:
		placements.append({"toy": id, "at": [x, 0, 4.0], "yaw": 20})
		x += 4.0
	placements[ids.find("light_switch")]["links"] = [lamp_index]
	toys.reuse_toys = true
	var built := toys.build(placements)
	_check(built.ok and toys.count() == ids.size(), "the rebuild has every toy", str(toys.count()))
	_check(toys.toy(ball_index) == ball and ball.body.get_rid() == ball_rid, "the beach ball is the same toy and the same body")
	_check(toys.toy(lamp_index) != lamp, "a fixed toy (the lamp) is made anew")
	var want: Vector3 = holder.global_position + Vector3(float(ball_index) * 4.0, 0, 4.0)
	_check(ball.body.linear_velocity == Vector3.ZERO and ball.body.sleeping, "the kept ball is still and asleep")
	_check(absf(ball.rest.origin.x - want.x) < 0.01 and absf(ball.rest.origin.z - want.z) < 0.01
		and ball.body.global_position.distance_to(ball.rest.origin) < 0.01, "and at its new home",
		"%s vs %s" % [ball.body.global_position, want])
	var names := {}
	for t in toys.toys:
		names[t.name] = true
	_check(names.size() == toys.count() and toys.get_child_count() == toys.count() + 1, "one node per toy (and the footprints), every name its own",
		str(toys.get_child_count()))
	await _step_physics(30)
	_check(ball.body.global_position.distance_to(ball.rest.origin) < 0.1, "it stays home in the physics space")

	# A different toy at that index replaces it.
	placements[ball_index] = {"toy": "football", "at": [0, 0, 0]}
	var _again := toys.build(placements)
	_check(toys.toy(ball_index) != ball and toys.toy(ball_index).def == toys.catalogue.get_def(&"football"), "a different toy at that index is a new one")
	_check_toy_senses(toys)
	holder.queue_free()
	await get_tree().process_frame
	_done()


## A toy that listens for itself.
class DeafToy extends GSPropBody:
	var asked := 0

	func sense(_delta: float) -> void:
		asked += 1


## The same uses and the same thrown ball heard natively and in script, and a toy's own `sense` kept.
func _check_toy_senses(toys: GSPropBodyBox) -> void:
	var was := GSPropBodySenses.native
	var by_native := _heard(toys, true)
	var by_script := _heard(toys, false)
	_check(by_native == by_script and by_script.size() == 2, "a use and a knock are heard the same natively and in script",
		"%s vs %s, native %s" % [by_native, by_script, ClassDB.class_exists(GSPropBodySenses.NATIVE_CLASS)])
	GSPropBodySenses.native = true
	var deaf := DeafToy.new()
	toys.add_child(deaf)
	deaf.build(toys.catalogue.get_def(&"beach_ball"), {"toy": "beach_ball", "at": [0, 0, 0]}, {})
	var listed: Array[GSPropBody] = [deaf]
	GSPropBodySenses.new().run(listed, 0.01)
	_check(deaf.asked == 1, "a toy that overrides sense is still asked with native on")
	toys.remove_child(deaf)
	deaf.free()
	GSPropBodySenses.native = was


func _heard(toys: GSPropBodyBox, native: bool) -> Array[String]:
	GSPropBodySenses.native = native
	var out: Array[String] = []
	var ball := GSPropBody.new()
	toys.add_child(ball)
	# No stock toy that moves has a use sound, so this ball is given one: both listeners must hear it.
	var def: Dictionary = toys.catalogue.get_def(&"beach_ball").duplicate()
	def["sound_use"] = &"toy_click"
	ball.build(def, {"toy": "beach_ball", "at": [0, 0, 0]}, {})
	var _s := ball.sound.connect(func(id: StringName, at: Vector3, loud: float) -> void:
		out.append("%s %s %.4f" % [id, at.snapped(Vector3.ONE * 0.001), loud]))
	var listed: Array[GSPropBody] = [ball]
	var senses := GSPropBodySenses.new()
	senses.run(listed, 0.01)
	ball.count += 1
	for step in 6:
		ball.body.global_position += Vector3(0.05 if step < 3 else -0.05, 0, 0)
		senses.run(listed, 0.01)
	toys.remove_child(ball)
	ball.free()
	return out


func _mesh_of(toy: GSPropBody) -> Mesh:
	for found in toy.body.find_children("*", "MeshInstance3D", true, false):
		return (found as MeshInstance3D).mesh
	return null
