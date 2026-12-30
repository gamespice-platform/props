class_name GSPropBridge
extends Node3D

## A plank bridge that sags under load and collapses under speed or weight. GameSpice Sim's GSSimBridgeDecks
## ticks it: `bridge_report` takes a load's place, mass and speed, and strain must stay above
## [member rating] for [member hold] seconds, so one bump is not enough. A deck that moves its own way is a script of
## its own with `step(delta)`, `strain(mass, speed)` and `report(value)`, which are called instead.

signal sagged(depth: float)
signal collapsed
signal restored

enum State { INTACT, COLLAPSED }

## Strain this deck takes before it fails. 1.0 is a mid-weight truck at about 11 m/s.
@export var rating: float = 1.8
## Most the deck drops under a load just under failing, metres.
@export var sag_max: float = 0.35
## Seconds over the rating before it goes.
@export var hold: float = 0.3
## Seconds until a collapsed deck is back.
@export var restore_after: float = 25.0

var state: State = State.INTACT
var sag: float = 0.0
## A mirror of a deck simulated elsewhere: the tick only draws, [method apply_remote] says
## what the authority reports. Nothing here decides a collapse or a rebuild.
var remote: bool = false
var _remote_sag: float = 0.0

var _deck: AnimatableBody3D = null
var _rest := Transform3D.IDENTITY
var _peak: float = 0.0
var _over: float = 0.0
var _down: float = 0.0
var _fall: float = 0.0


## Lays the deck from [param from] to [param to] (road surface points), [param width] across.
## It is built along the chord, so it suits a straight stretch.
func build(from: Vector3, to: Vector3, width: float, material: Material, layers: int = 1) -> void:
	var span := from.distance_to(to)
	_deck = AnimatableBody3D.new()
	_deck.name = "Deck"
	_deck.collision_layer = layers
	_deck.sync_to_physics = false
	add_child(_deck)
	var thick := 0.4
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(width, thick, span)
	collider.shape = shape
	_deck.add_child(collider)
	var planks := maxi(int(span / 0.9), 3)
	var plank_len := span / float(planks)
	for i in planks:
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(width, thick, plank_len * 0.92)
		mesh.mesh = box
		mesh.material_override = material
		mesh.position = Vector3(0.0, 0.0, -span * 0.5 + plank_len * (float(i) + 0.5))
		_deck.add_child(mesh)
	var middle := (from + to) * 0.5
	var basis := Basis.looking_at((to - from).normalized(), Vector3.UP)
	_rest = Transform3D(basis, middle - basis.y * thick * 0.5)
	global_transform = Transform3D.IDENTITY
	_deck.global_transform = _rest


## Mirror side: the authority says the deck is down or standing and how far it has sagged.
## Turns [member remote] on, so the first report is the last time this deck decides anything.
func apply_remote(down: bool, sag_depth: float) -> void:
	remote = true
	_remote_sag = clampf(sag_depth, 0.0, sag_max)
	if down and state == State.INTACT:
		_collapse()
	elif not down and state == State.COLLAPSED:
		_stand()


## Brings the deck down now.
func _collapse() -> void:
	state = State.COLLAPSED
	_down = 0.0
	_fall = 0.0
	_deck.get_child(0).set_deferred("disabled", true)
	collapsed.emit()


func _stand() -> void:
	state = State.INTACT
	sag = 0.0
	_over = 0.0
	_deck.get_child(0).set_deferred("disabled", false)
	_deck.global_transform = _rest
	restored.emit()


## Whether it can be driven on.
func is_standing() -> bool:
	return state == State.INTACT
