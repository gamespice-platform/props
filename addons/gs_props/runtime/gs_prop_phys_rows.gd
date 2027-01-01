extends RefCounted

## Reads a map's physics prop rows for [GSPropPhysField]: what a row weighs and does, and the shapes of its body.

## kg per cubic metre of the prop's box (most of it is air), for a row with no mass.
const DENSITY := {"metal": 160.0, "wood": 110.0, "plastic": 50.0, "glass": 250.0, "stone": 900.0, "other": 100.0}
const FRICTION := {"metal": 0.55, "wood": 0.7, "plastic": 0.5, "glass": 0.4, "stone": 0.85, "other": 0.65}
const BOUNCE := {"metal": 0.12, "plastic": 0.2}
const SMALLEST := 0.04


## What GSSimPropField.add takes, for a row whose body is [param size] large.
static func def_of(row: Dictionary, size: Vector3) -> Dictionary:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var phys := phys_of(row)
	var mass := float(phys.get("mass", 0.0))
	if mass <= 0.0:
		mass = maxf(size.x * size.y * size.z * float(DENSITY.get(material_of(row), 100.0)), 1.0)
	var def := {"mass": mass, "health": float(phys.get("health", 0.0)), "frozen": bool(phys.get("frozen", false)), "half": size * 0.5}
	if phys.get("explode") is Dictionary:
		def["explode"] = phys["explode"]
	return def


static func phys_of(row: Dictionary) -> Dictionary:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var phys: Variant = row.get("phys")
	return phys if phys is Dictionary else {}


static func material_of(row: Dictionary) -> String:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var name := str(phys_of(row).get("material", "other"))
	return name if DENSITY.has(name) else "other"


static func surface_of(row: Dictionary) -> PhysicsMaterial:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var name := material_of(row)
	var out := PhysicsMaterial.new()
	out.friction = float(FRICTION[name])
	out.bounce = float(BOUNCE.get(name, 0.05))
	return out


static func basis_of(row: Dictionary) -> Basis:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var yaw := Basis(Vector3.UP, deg_to_rad(float(row.get("yaw", 0.0))))
	var angles: Variant = row.get("angles")
	if not angles is Array or (angles as Array).size() != 3:
		return yaw
	# [pitch, yaw, roll] in Source degrees, as the converter writes a tilted prop (GameSpice Map's tilt_basis).
	return yaw * Basis(Vector3.FORWARD, deg_to_rad(float(angles[0]))) * Basis(Vector3.RIGHT, deg_to_rad(float(angles[2])))


## The boxes of a game's own static list ([code][x, y, z, sx, sy, sz, yaw][/code]) that a row's `drop` names.
static func boxes_of(solid: Array, drop: Array) -> Array[Dictionary]:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var out: Array[Dictionary] = []
	for at: Variant in drop:
		var i := int(at)
		if i < 0 or i >= solid.size():
			continue
		var b: Array = solid[i]  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
		var yaw := float(b[6]) if b.size() > 6 else 0.0
		out.append({"size": Vector3(b[3], b[4], b[5]),
				"transform": Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), Vector3(b[0], b[1], b[2]))})
	return out


## The body of a row, in the map's space: {transform, size, shapes: [{shape, transform}]}, the shapes in the body's own.
## [param stand_in] has `boxes` ({size, transform}) and `hulls` (points), both in the map's space; with neither it is the
## drawn node's box, and with no node the row's `size` standing on its place (or round its `middle`, when it has one).
static func solid_of(row: Dictionary, stand_in: Dictionary) -> Dictionary:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var boxes: Array = stand_in.get("boxes", [])  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var hulls: Array = stand_in.get("hulls", [])  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var turn := basis_of(row)
	if boxes.is_empty() and hulls.is_empty():
		boxes = [_fallback(row, stand_in.get("node") as Node3D, turn)]
	elif hulls.is_empty():
		turn = ((boxes[0] as Dictionary)["transform"] as Transform3D).basis.orthonormalized()
	var back := turn.inverse()
	var bounds := AABB()
	var first := true
	for points: PackedVector3Array in _outlines(boxes, hulls):
		for p in points:
			var q := back * p
			bounds = AABB(q, Vector3.ZERO) if first else bounds.expand(q)
			first = false
	var home := Transform3D(turn, turn * bounds.get_center())
	var inside := home.affine_inverse()
	var shapes: Array[Dictionary] = []
	for box: Dictionary in boxes:
		var shape := BoxShape3D.new()
		shape.size = (box["size"] as Vector3).abs().max(Vector3.ONE * SMALLEST)
		shapes.append({"shape": shape, "transform": inside * (box["transform"] as Transform3D).orthonormalized()})
	for hull: PackedVector3Array in hulls:
		if hull.size() < 4:
			continue
		var shape := ConvexPolygonShape3D.new()
		shape.points = inside * hull
		shapes.append({"shape": shape, "transform": Transform3D.IDENTITY})
	return {"transform": home, "size": bounds.size.max(Vector3.ONE * SMALLEST), "shapes": shapes}


static func _outlines(boxes: Array, hulls: Array) -> Array[PackedVector3Array]:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	var out: Array[PackedVector3Array] = []
	for box: Dictionary in boxes:
		var half := (box["size"] as Vector3) * 0.5
		var at: Transform3D = box["transform"]
		var points := PackedVector3Array()
		for i in 8:
			points.append(at * (half * Vector3(1 if i & 1 else -1, 1 if i & 2 else -1, 1 if i & 4 else -1)))
		out.append(points)
	for hull: PackedVector3Array in hulls:
		out.append(hull)
	return out


# hot-script: rules runs while rows load. Per-tick work here: WRITE IT IN RUST.
static func _fallback(row: Dictionary, node: Node3D, turn: Basis) -> Dictionary:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	if node != null:
		var box := drawn_box(node)
		if box.size != Vector3.ZERO:
			var scaled := node.basis.get_scale()
			return {"size": box.size * scaled, "transform": Transform3D(node.basis.orthonormalized(), node.transform * box.get_center())}
	var size := Vector3.ONE * 0.5
	var raw: Variant = row.get("size")
	if raw is Array and (raw as Array).size() == 3:
		size = Vector3(raw[0], raw[1], raw[2])
	elif (raw is float or raw is int) and float(raw) > 0.0:
		# A converted map has the drawn prop's longest side, before its scale.
		var scale := float(row.get("scale", 1.0))
		size = Vector3.ONE * float(raw) * (scale if scale > 0.0 else 1.0)
	var middle: Variant = row.get("middle")
	if middle is Array and (middle as Array).size() == 3:
		return {"size": size, "transform": Transform3D(turn, Vector3(middle[0], middle[1], middle[2]))}
	var at := Vector3.ZERO
	var place: Variant = row.get("at")
	if place is Array and (place as Array).size() == 3:
		at = Vector3(place[0], place[1], place[2])
	return {"size": size, "transform": Transform3D(turn, at + Vector3.UP * size.y * 0.5)}


## The box of everything drawn under [param node], in its own space.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func drawn_box(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mesh: MeshInstance3D in meshes_of(node):
		var at := Transform3D.IDENTITY
		var up: Node = mesh
		while up != node and up is Node3D:
			at = (up as Node3D).transform * at
			up = up.get_parent()
		var box := at * mesh.get_aabb()
		out = box if first else out.merge(box)
		first = false
	return out


# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func meshes_of(node: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append(node)
	for child: Node in node.find_children("*", "MeshInstance3D", true, false):
		if (child as MeshInstance3D).mesh != null:
			out.append(child)
	return out


## The one colour a drawn prop has on the whole, for its pieces. [param seen] keeps it per texture: reading one back is slow.
static func tint_of(node: Node3D, seen: Dictionary) -> Color:  # perf-lint: allow untyped_array rows as JSON gives them, read once at load
	if node == null:
		return Color.TRANSPARENT
	for mesh in meshes_of(node):
		var material := mesh.get_active_material(0) as BaseMaterial3D
		if material == null:
			continue
		var tint := material.albedo_color
		if material.albedo_texture != null:
			if not seen.has(material.albedo_texture):
				seen[material.albedo_texture] = _middle(material.albedo_texture.get_image())
			tint *= seen[material.albedo_texture] as Color
		return Color(tint, 1.0)
	return Color.TRANSPARENT


static func _middle(image: Image) -> Color:
	if image == null or image.is_empty():
		return Color.WHITE
	image = image.duplicate() as Image
	if image.is_compressed() and image.decompress() != OK:
		return Color.WHITE
	image.clear_mipmaps()
	image.resize(1, 1, Image.INTERPOLATE_LANCZOS)
	return image.get_pixel(0, 0)
