class_name GSPropPanes
extends RefCounted

## Breakable map boxes (glass, thin ice): indexing. A pane is `{node: Node3D, health: float, material: StringName}` in a Dictionary
## keyed by the box's index; the host owns that dictionary, its signals and its shard spawning.

## Speed into a pane above which a body or walker breaks it, m/s.
const IMPACT_SPEED := 6.0


## Panes under [param map]: every StaticBody3D with `pg_box`-style [param index_meta] whose
## [param health_of] (material -> health, via the host's surface lookup) is above 0.
## [param material_of] takes the node and returns its material id.
static func index_map(map: Node, index_meta: StringName, material_of: Callable, health_of: Callable) -> Dictionary:
	var out := {}
	if map == null:
		return out
	var stack: Array[Node] = [map]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not (n is StaticBody3D) or not n.has_meta(index_meta):
			continue
		var material: StringName = material_of.call(n)
		var health := float(health_of.call(material)) if material != &"" else 0.0
		if health > 0.0:
			out[int(n.get_meta(index_meta))] = {"node": n, "health": health, "material": material}
	return out
