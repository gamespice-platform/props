class_name GSPropBuoyancy
extends RefCounted

## How much liquid a prop displaces. What floats and what sinks is GameSpice Sim's, once per tick for every body in a liquid.


## Volume of a box-extent prop: a sphere is pi/6 of its box, a cylinder pi/4. [param shape] is
## "box", "sphere" or "cylinder".
static func volume_of(extent: Vector3, size_scale: float, shape: String) -> float:
	var box := extent.x * extent.y * extent.z * pow(size_scale, 3.0)
	match shape:
		"sphere":
			return box * PI / 6.0
		"cylinder":
			return box * PI / 4.0
	return box
