extends RigidBody3D

## One prop of a [GSPropPhysField]. GameSpice Combat finds what a round can break by these methods, and gives one that has
## [method shot] the direction and the shooter.

var id := -1
## The field's GSSimPropField.
var native: Object = null
var extent := Vector3.ONE


# hot-script: per hit on a prop, hands it to GSSimPropField
func shot(damage: float, point: Vector3, direction: Vector3, attacker: int) -> void:
	if native != null:
		native.call(&"shot", id, point, direction, damage, attacker)  # perf-lint: allow dynamic_call once per hit; GSSimPropField is optional, so named


# hot-script: per hit on a prop, hands it to GSSimPropField
func hurt(damage: float, _point: Vector3 = Vector3.ZERO, _kind: StringName = &"", attacker: int = 0) -> void:
	if native != null:
		native.call(&"hurt", id, damage, attacker)  # perf-lint: allow dynamic_call once per hit; GSSimPropField is optional, so named


# hot-script: per hit on a prop, one native read
func is_broken() -> bool:
	return native == null or bool(native.call(&"is_gone", id))  # perf-lint: allow dynamic_call once per hit; GSSimPropField is optional, so named
