extends Node3D

## The explosion of a [GSPropPhysField]'s barrel, drawn: a fireball, black smoke, a ring of dust, sparks, a flash and a
## scorched floor, with its sound. Pooled, and nothing here runs per frame. CPU particles, so a browser draws it too.

const SMOKE_TIME := 5.0

## How many explosions are kept drawn at once; the oldest makes way. 0 is no limit.
var pool := 8
## Scales every particle count.
var detail := 1.0
## Seconds a scorch mark stays; 0 draws none.
var scorch_time := 40.0
var walls := 1

var _sets: Array[Node3D] = []
var _next := 0
var _puff: StandardMaterial3D = null
var _glow: StandardMaterial3D = null
var _streak: StandardMaterial3D = null
var _burnt: StandardMaterial3D = null


## Draws one of [param radius] metres (its damage radius) at [param at].
# hot-script: rules runs per explosion. Per-tick work here: WRITE IT IN RUST.
func play_blast(at: Vector3, radius: float, sound: AudioStream) -> void:
	var one := _free_blast()
	var power := clampf(radius / 6.0, 0.35, 4.0)
	one.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * power), at)
	one.visible = true
	for child in one.get_children():
		if child is CPUParticles3D:
			(child as CPUParticles3D).restart()
	var flash := one.get_node(^"Flash") as OmniLight3D  # perf-lint: allow node_lookup once per explosion
	flash.omni_range = 16.0 * power
	flash.light_energy = 12.0
	flash.visible = true
	var bang := one.get_node(^"Bang") as AudioStreamPlayer3D  # perf-lint: allow node_lookup once per explosion
	if sound != null:
		bang.stream = sound
		bang.pitch_scale = randf_range(0.92, 1.06)
		bang.play()
	var marked := _scorch(one, at, power)
	var old: Variant = one.get_meta(&"tween") if one.has_meta(&"tween") else null
	if old is Tween:
		(old as Tween).kill()
	var t := one.create_tween()
	t.tween_property(flash, ^"light_energy", 0.0, 0.5).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	t.tween_callback(flash.hide)
	t.tween_interval(maxf(scorch_time if marked else 0.0, SMOKE_TIME))
	t.tween_callback(one.hide)
	one.set_meta(&"tween", t)


func hide_blasts() -> void:
	for one in _sets:
		one.visible = false
		(one.get_node(^"Bang") as AudioStreamPlayer3D).stop()  # perf-lint: allow node_lookup once per explosion


func warm_items() -> Array[Resource]:
	_blast_materials()
	var out: Array[Resource] = []
	for material: Material in [_puff, _glow, _streak, _burnt]:
		var quad := QuadMesh.new()
		quad.material = material
		out.append(quad)
	return out


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _free_blast() -> Node3D:
	for one in _sets:
		if not one.visible:
			return one
	if pool > 0 and _sets.size() >= pool:
		_next = (_next + 1) % _sets.size()
		return _sets[_next]
	var made := _make()
	add_child(made)
	_sets.append(made)
	return made


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _make() -> Node3D:
	_blast_materials()
	var one := Node3D.new()
	one.name = "Blast%d" % _sets.size()
	one.visible = false
	var fire := _puff_emitter("Fireball", 34, 0.75, _glow, _puff_ramp([0.0, 0.15, 0.5, 1.0],
			[Color(1, 0.95, 0.7), Color(1, 0.62, 0.18), Color(0.75, 0.2, 0.04, 0.7), Color(0.1, 0.05, 0.03, 0)]))
	_throw_puffs(fire, 180.0, 2.0, 7.5, Vector3(0, 3.0, 0), 5.0)
	_grow_puffs(fire, 1.1, 2.4, 0.45)
	var smoke := _puff_emitter("Smoke", 26, SMOKE_TIME * 0.9, _puff, _puff_ramp([0.0, 0.08, 0.4, 1.0],
			[Color(0.2, 0.1, 0.05, 0), Color(0.07, 0.06, 0.055, 0.85), Color(0.14, 0.135, 0.13, 0.55), Color(0.3, 0.3, 0.3, 0)]))
	_throw_puffs(smoke, 75.0, 1.0, 5.5, Vector3(0, 1.3, 0), 1.6)
	_grow_puffs(smoke, 1.6, 3.2, 0.35)
	var dust := _puff_emitter("Dust", 28, 1.8, _puff, _puff_ramp([0.0, 0.1, 1.0],
			[Color(0.5, 0.45, 0.38, 0), Color(0.5, 0.45, 0.38, 0.45), Color(0.55, 0.5, 0.45, 0)]))
	dust.direction = Vector3.RIGHT
	_throw_puffs(dust, 180.0, 5.0, 9.0, Vector3(0, 0.3, 0), 5.0)
	dust.flatness = 1.0
	_grow_puffs(dust, 0.9, 1.7, 0.4)
	var sparks := _puff_emitter("Sparks", 46, 1.1, _streak, _puff_ramp([0.0, 0.5, 1.0],
			[Color(1, 0.9, 0.6), Color(1, 0.5, 0.12), Color(0.6, 0.1, 0.0, 0)]))
	_throw_puffs(sparks, 110.0, 8.0, 20.0, Vector3(0, -9.8, 0), 0.5)
	sparks.particle_flag_align_y = true
	(sparks.mesh as QuadMesh).size = Vector2(0.035, 0.5)
	for p: CPUParticles3D in [fire, smoke, dust, sparks]:
		one.add_child(p)
	var flash := OmniLight3D.new()
	flash.name = "Flash"
	flash.light_color = Color(1.0, 0.7, 0.3)
	flash.position.y = 0.6
	flash.visible = false
	one.add_child(flash)
	var bang := AudioStreamPlayer3D.new()
	bang.name = "Bang"
	bang.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	bang.unit_size = 60.0
	bang.max_distance = 1500.0
	bang.volume_db = 4.0
	one.add_child(bang)
	var mark := MeshInstance3D.new()
	mark.name = "Scorch"
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * 4.2
	quad.material = _burnt
	mark.mesh = quad
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mark.top_level = true
	one.add_child(mark)
	return one


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _scorch(one: Node3D, at: Vector3, power: float) -> bool:
	var mark := one.get_node(^"Scorch") as MeshInstance3D
	mark.visible = false
	if scorch_time <= 0.0:
		return false
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.2, at + Vector3.DOWN * 2.5, walls)
	var skip: Array[RID] = []
	# The ground, not another prop that stands in the way.
	for i in 4:
		ray.exclude = skip
		var hit := get_world_3d().direct_space_state.intersect_ray(ray)
		if hit.is_empty():
			return false
		if hit["collider"] is RigidBody3D:
			skip.append(hit["rid"])
			continue
		var normal: Vector3 = hit["normal"]
		var side := normal.cross(Vector3.FORWARD if absf(normal.z) < 0.9 else Vector3.RIGHT).normalized()
		var turn := Basis(side, normal.cross(side), normal).rotated(normal, randf() * TAU)
		mark.global_transform = Transform3D(turn.scaled(Vector3.ONE * power), (hit["position"] as Vector3) + normal * 0.012)
		mark.visible = true
		return true
	return false


# hot-script: rules runs on an event: drawing, once per explosion. Per-tick work here: WRITE IT IN RUST.
func _puff_emitter(label: String, amount: int, life: float, material: Material, ramp: Gradient) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.name = label
	p.emitting = false
	p.one_shot = true
	p.amount = maxi(1, int(amount * detail))
	p.lifetime = life
	p.explosiveness = 0.95
	p.lifetime_randomness = 0.35
	p.color_ramp = ramp
	p.direction = Vector3.UP
	# So that the blast's size scales its puffs too.
	p.local_coords = true
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.35
	var quad := QuadMesh.new()
	quad.material = material
	p.mesh = quad
	return p


func _throw_puffs(p: CPUParticles3D, spread: float, slow: float, fast: float, gravity: Vector3, damping: float) -> void:
	p.spread = spread
	p.initial_velocity_min = slow
	p.initial_velocity_max = fast
	p.gravity = gravity
	p.damping_min = damping * 0.7
	p.damping_max = damping
	p.angle_max = 0.0 if p.name == &"Sparks" else 360.0


# hot-script: rules runs on an event: drawing, once per explosion. Per-tick work here: WRITE IT IN RUST.
func _grow_puffs(p: CPUParticles3D, small: float, large: float, from: float) -> void:
	p.scale_amount_min = small
	p.scale_amount_max = large
	var curve := Curve.new()
	curve.add_point(Vector2(0, from))
	curve.add_point(Vector2(0.3, 0.8))
	curve.add_point(Vector2(1, 1))
	p.scale_amount_curve = curve


# hot-script: rules runs on an event: drawing, once per explosion. Per-tick work here: WRITE IT IN RUST.
func _puff_ramp(at: Array[float], colours: Array[Color]) -> Gradient:
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array(at)
	ramp.colors = PackedColorArray(colours)
	return ramp


# hot-script: rules runs on an event: drawing, once per explosion. Per-tick work here: WRITE IT IN RUST.
func _blast_materials() -> void:
	if _puff != null:
		return
	var soft := _puff_picture()
	_puff = _blast_material(soft, BaseMaterial3D.BLEND_MODE_MIX)
	_glow = _blast_material(soft, BaseMaterial3D.BLEND_MODE_ADD)
	_streak = _blast_material(null, BaseMaterial3D.BLEND_MODE_ADD)
	_streak.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	_streak.cull_mode = BaseMaterial3D.CULL_DISABLED
	_burnt = _blast_material(soft, BaseMaterial3D.BLEND_MODE_MIX)
	_burnt.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	_burnt.albedo_color = Color(0.02, 0.018, 0.015, 0.9)


# hot-script: rules runs on an event: drawing, once per explosion. Per-tick work here: WRITE IT IN RUST.
func _blast_material(texture: Texture2D, blend: BaseMaterial3D.BlendMode) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = blend
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.albedo_texture = texture
	return m


## A soft, lumpy puff, made here so the addon ships no picture.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _puff_picture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.05
	var image := Image.create_empty(64, 64, true, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var far := Vector2(x - 31.5, y - 31.5).length() / 32.0
			var lump := 0.5 + 0.5 * noise.get_noise_2d(x, y)
			image.set_pixel(x, y, Color(1, 1, 1, smoothstep(1.0, 0.25, far + (0.5 - lump) * 0.7) * smoothstep(1.0, 0.8, far)))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
