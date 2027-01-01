class_name GSPropDamage
extends Node

## Health for props, and the blast one leaves behind. The half a crate needs to break.
##
## [b]Health lives here and not on the prop's scene.[/b] A prop in this addon is a
## plain scene with a [RigidBody3D] at its root — that is what makes one droppable,
## what lets a GameSpice Cloud pack ship one, and what
## [method GSPropSpawner.spawn] assumes. Putting hit points on the node would mean
## every breakable prop needs a script, every such script needs to resolve
## [code]class_name[/code] at load, and a delivered pack cannot do that: this family
## measured that a script in a mounted pack cannot resolve its own base class. So the
## numbers are on [GSPropDef], which is a document, and the state is here, keyed by
## the instance id the spawner already hands out.
##
## [b]It deals no damage to anybody.[/b] GameSpice Combat owns the damage model — hit groups,
## armour, team scales, falloff — and a second one inside a prop addon would be a
## second set of rules about who a blast hurts. When a barrel goes off this emits
## [signal exploded] describing the blast and stops; the game hands that to
## [code]GSCombatManager.explode[/code]. The prop knows it is a barrel. Only the game
## knows what a barrel does to a person.
##
## [codeblock]
## var damage := GSPropDamage.new()
## damage.spawner_ref = GSNodeRef.of_path(^"../Props")
## add_child(damage)
## damage.exploded.connect(_on_prop_exploded)
## damage.hurt(crate_id, 40.0, &"u7")
## [/codeblock]

const CHANNEL := "props"

## Why a prop was removed when this broke it. Extends [GSPropSpawner]'s REASON_*.
const REASON_BROKEN := &"broken"

## A prop took damage and survived it.
signal damaged(prop: GSPropInstance, amount: float, remaining: float, by: StringName)

## A prop's health reached zero, or an impact broke it outright.
##
## Fired [i]before[/i] the prop is removed, so a handler can still read its node,
## its transform and its velocity — which is what spawning debris where it stood
## needs. The prop is gone by the time this returns.
signal broken(prop: GSPropInstance, at: Vector3, by: StringName)

## A broken prop described a blast. Hand it to a damage model; nothing here will.
signal exploded(at: Vector3, radius: float, damage: float, force: float, by: StringName)

@export_group("Wiring")

## The spawner whose props this tracks.
@export var spawner_ref: GSNodeRef = null

@export_group("Role")

## Whether this may actually break anything.
##
## False on a client, for [GSPropSpawner.authoritative]'s reason: a prop's existence
## is the server's to decide, and a client that could break one would disagree with
## the server about what is in the world.
@export var authoritative: bool = false

## Instance id -> remaining health.
var _health: Dictionary = {}
var _native_props: RefCounted = GSNativeHooks.make(&"GSSimPropsRuntime", "prop impacts and blasts need the native runtime")

var _spawner: GSPropSpawner = null


func _ready() -> void:
	_spawner = _resolve_spawner()
	if _spawner == null:
		GSLog.error(CHANNEL, "prop damage has no spawner; nothing will be breakable")
		return

	_spawner.spawned.connect(_on_spawned)
	_spawner.removed.connect(_on_removed)

	# Props that already exist. A damage node added after a spawner has been running
	# would otherwise treat every prop already in the world as indestructible, which
	# is a map whose crates break only if you reload it.
	for prop in _spawner.all_props():
		_on_spawned(prop)


func _resolve_spawner() -> GSPropSpawner:
	if spawner_ref == null:
		return get_parent() as GSPropSpawner
	return spawner_ref.resolve_or_null(self, CHANNEL) as GSPropSpawner


func _on_spawned(prop: GSPropInstance) -> void:
	if prop == null or prop.def == null:
		return
	if prop.def.max_health > 0.0:
		_health[prop.instance_id] = prop.def.max_health


func _on_removed(prop: GSPropInstance, _reason: StringName) -> void:
	if prop != null:
		_health.erase(prop.instance_id)


## Remaining health, or 0.0 for a prop with none and -1.0 for one that is indestructible.
##
## The three answers are distinct on purpose: "about to break", "already gone" and
## "cannot be broken" are different things to a caller deciding whether to bother
## swinging at it.
func health_of(instance_id: int) -> float:
	if not _health.has(instance_id):
		return -1.0
	return float(_health[instance_id])


func is_breakable(instance_id: int) -> bool:
	return _health.has(instance_id)


## Take [param amount] off a prop, breaking it if that reaches zero.
##
## Returns the remaining health, 0.0 if this broke it, or a failure when the prop is
## not one this can hurt. Never null, per the family's rule about fallible calls.
func hurt(instance_id: int, amount: float, by: StringName = &"") -> GSResult:
	var left: float = _native_props.hurt(self, instance_id, amount, by) if _native_props != null else -3.0
	return GSResult.success(left) if left >= 0.0 else _refused(int(left), instance_id, "hurt")


## Break a prop outright, whatever its health. What a fast impact does.
func break_now(instance_id: int, by: StringName = &"") -> GSResult:
	var why: int = _native_props.break_now(self, instance_id, by) if _native_props != null else -3
	return GSResult.success(0.0) if why == 0 else _refused(why, instance_id, "break")


## What a refusal of the native's means, in words. Only a refused call comes here.
# hot-script: hook the native prop step does this itself; the script is for an override or a single event. Per-tick work here: WRITE IT IN RUST.
func _refused(why: int, instance_id: int, verb: String) -> GSResult:
	match why:
		-1:
			return GSResult.fail(GSError.CODE_FORBIDDEN, "Only an authoritative prop-damage node may %s a prop." % verb)
		-2:
			return GSResult.fail(GSError.CODE_INVALID, "Damage must be positive.")
		-3:
			return GSResult.fail(GSError.CODE_STATE, "No spawner.")
		-4:
			return GSResult.fail(GSError.CODE_INVALID, "No such prop.", str(instance_id))
	var name_of := _spawner.get_prop(instance_id).def.name_or_id()
	if why == -5:
		return GSResult.fail(GSError.CODE_UNSUPPORTED, "That prop cannot be broken.", name_of)
	return GSResult.fail(GSError.CODE_FORBIDDEN, "Its owner has protected it.", name_of)


## Report a collision against a prop at [param speed] m/s, breaking it if that is enough.
##
## [b]Closing speed, not damage, and that is the whole point of the field.[/b] A crate
## has to survive being walked into and must not survive a bus, and what separates
## those two is how fast the thing arrived rather than how many times it has been hit.
## Returns true when the impact broke it.
func impact(instance_id: int, speed: float, by: StringName = &"") -> bool:
	return _native_props != null and _native_props.impact(self, instance_id, speed, by)


func _break(prop: GSPropInstance, by: StringName) -> void:
	if _native_props != null:
		_native_props.break_prop(self, prop, by)


func describe() -> Dictionary:
	return {
		"authoritative": authoritative,
		"tracked": _health.size(),
		"spawner": _spawner != null,
	}


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	lines.append("GSPropDamage: %d breakable prop(s)" % _health.size())
	if _spawner == null:
		lines.append("  no spawner")
		return lines
	for instance_id: int in _health:
		var prop := _spawner.get_prop(instance_id)
		var name_of := prop.def.name_or_id() if prop != null and prop.def != null else "?"
		lines.append("  %-16s %.0f hp" % [name_of, float(_health[instance_id])])
	return lines


func _to_string() -> String:
	return "GSPropDamage(%d)" % _health.size()
