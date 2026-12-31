class_name GSPropRolling
extends RefCounted

## The harm a loose toy does by moving. Server only; a game calls [method scan] each tick and
## applies the damage itself. Speed must pass [member min_speed]; one person is hurt at most
## once per [member cooldown] per toy, so a barrel sliding along legs is one hit, not sixty.

## Slowest a body may be going to hurt, m/s. A barrel pushed along by a walking survivor never reaches it.
var min_speed: float = 3.0
## Damage per m/s over [member min_speed], per 10 kg of the toy.
var damage_per_speed: float = 4.0
var max_damage: float = 60.0
## Seconds before the same toy may hurt the same person again.
var cooldown: float = 0.8
## The kinds that hurt; a beach ball rolling at speed does not.
var kinds: Array[StringName] = [&"barrel", &"crate", &"tyre"]

var _now: float = 0.0
var _last: Dictionary = {}


## Hits for this tick. [param victims]: [code]{id, position, radius, height}[/code] (feet, metres). Returns
## [code]{victim, damage, toy, direction}[/code] for each person a fast toy touches. [param delta] advances the cooldown clock.
func scan(box: GSPropBodyBox, victims: Array, delta: float) -> Array[Dictionary]:
	if box == null:
		_now += delta
		return []
	return GSSimToyBox.rolling(self, box, victims, delta)


## The damage of a toy of [param mass] kg going [param speed] m/s: nothing under [member min_speed].
func damage_for(speed: float, mass: float) -> float:
	if speed < min_speed:
		return 0.0
	return minf((speed - min_speed + 1.0) * damage_per_speed * maxf(mass, 1.0) / 10.0, max_damage)


## Forgets cooldowns (a map restart).
func reset() -> void:
	_last.clear()
	_now = 0.0
