class_name GSToolView
extends Node3D

## The first-person model of a held tool or toy (physics gun, launcher, remover), drawn under the camera.
## It joins `gs_view_model`, so GameSpice Menu's applier hands it `viewmodel_fov` like any other held model.

const CHANNEL := "props.toolview"
const LENS_CLASS := &"GSSimToolLens"
## The lens and depth the model is authored at; the same numbers a held weapon model uses.
const REFERENCE_FOV := GSViewLens.REFERENCE_FOV
const REFERENCE_DEPTH := GSViewLens.REFERENCE_DEPTH
const MAX_PULL_IN := GSViewLens.MAX_PULL_IN

## The camera this draws under, resolved against this node. Left empty it is the parent.
@export var camera_ref: GSNodeRef = null

## Vertical field of view the model is drawn at; 0 draws it under the camera's own lens.
@export var hands_fov: float = 0.0

## A dome on a short body (a launcher) rather than a long barrel.
@export var domed: bool = false

## GameSpice Sim's child node: the recoil and the lens, every drawn frame. Without the library the model draws under the camera's own lens.
var _ticker: Node = null
var _camera: Camera3D = null


## Builds a model tinted [param colour] and puts it under [param camera] when one is given.
static func make(colour: Color, is_domed: bool = false, camera: Node = null) -> GSToolView:
	var view := GSToolView.new()
	view.name = "ToolViewModel"
	view.domed = is_domed
	view._build(colour)
	if camera != null:
		camera.add_child(view)
	GSLog.debug(CHANNEL, "built", {"domed": is_domed, "colour": colour.to_html(false)})
	return view


## The vertical field of view that is [param horizontal] degrees across a 4:3 frame.
static func vertical_from_horizontal_4_3(horizontal: float) -> float:
	return GSViewLens.vertical_from_horizontal_4_3(horizontal)


## How much X and Y are scaled to draw at [param hands] degrees under a [param camera]-degree lens.
static func lens_scale(camera: float, hands: float) -> float:
	return GSViewLens.lens_scale(camera, hands)


## The same horizontal-at-4:3 convention as a held weapon model, so the two agree.
func set_hands_fov_at_4_3(horizontal: float) -> void:
	hands_fov = vertical_from_horizontal_4_3(horizontal)


## A short recoil, for a tool that was just used.
func kick() -> void:
	if _ticker != null:
		_ticker.kick()


func describe() -> Dictionary:
	return {"hands_fov": hands_fov, "domed": domed, "kick": _ticker.kick_left() if _ticker != null else 0.0, "camera": _camera != null}


func _init() -> void:
	add_to_group(&"gs_view_model")
	if ClassDB.class_exists(LENS_CLASS):
		_ticker = ClassDB.instantiate(LENS_CLASS)
		add_child(_ticker, false, Node.INTERNAL_MODE_BACK)


## GSSimToolLens asks this until there is a camera.
func _find_camera() -> Camera3D:
	if _camera != null and is_instance_valid(_camera):
		return _camera
	_camera = camera_ref.resolve_or_null(self, CHANNEL) as Camera3D if camera_ref != null else get_parent() as Camera3D
	return _camera


func _build(colour: Color) -> void:
	var grip := Node3D.new()
	grip.name = "Grip"
	grip.position = Vector3(0.2, -0.22, -0.5)
	grip.rotation_degrees = Vector3(0.0, 6.0, 0.0)
	add_child(grip)
	var body := _box(Vector3(0.07, 0.08, 0.26), colour)
	grip.add_child(body)
	if not domed:
		var barrel := _box(Vector3(0.05, 0.05, 0.22), colour.darkened(0.35))
		barrel.position = Vector3(0.0, 0.01, -0.24)
		grip.add_child(barrel)
	else:
		var dome := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.06
		sphere.height = 0.12
		dome.mesh = sphere
		dome.material_override = _material(colour.lightened(0.2))
		dome.position = Vector3(0.0, 0.0, -0.17)
		grip.add_child(dome)
	var handle := _box(Vector3(0.045, 0.1, 0.05), colour.darkened(0.5))
	handle.position = Vector3(0.0, -0.08, 0.08)
	grip.add_child(handle)


func _box(size: Vector3, colour: Color) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = _material(colour)
	return mesh


func _material(colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	return m
