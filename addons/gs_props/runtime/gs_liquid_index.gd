class_name GSLiquidIndex
extends RefCounted

## A host's liquid volumes (`{box: AABB, material: Variant}`, as [GSPropBuoyancy] takes them) bucketed on a flat XZ grid, so
## a body asks only the liquids near it. A converted map can carry thousands of water boxes (pgc_balkans has 4390), and a
## walk of every box for every prop each tick was most of the buoyancy and splash cost there. Built once per liquid list;
## [method is_for] tells a host when its list was replaced. A few boxes are walked directly: a grid only pays for many.
##
## [method candidates] returns the box indices in ascending order, so a walk of them finds the same first liquid a walk of
## the whole list would.

## Up to this many boxes, [method candidates] is every box and no grid is built.
const DIRECT_MAX := 8

## The box list this index was built from (compared by identity in [method is_for]).
var source: Array = []  # perf-lint: allow untyped_array the host's own list, kept to compare by identity
## The boxes, as given.
var boxes: Array[AABB] = []
## Each box's material, as given.
var materials: Array[Variant] = []
## How far outside a box a query may still ask about it: a box is bucketed into every cell its box grown by this touches.
var margin: float = 2.0
## The grid's cell size in metres (raised at build when a few huge boxes would fill too many cells).
var cell: float = 16.0

var _source_size := 0
var _all := PackedInt32Array()
var _none := PackedInt32Array()
var _cells: Dictionary[Vector2i, PackedInt32Array] = {}


## Indexes [param liquids]. [param p_margin] is the furthest any query grows a box ([method first_near]'s grow and a
## host's own grown boxes must stay within it); [param p_cell] the starting cell size. [param max_entries] bounds the
## grid's size (cell entries over all boxes; the cell doubles until it fits); 0 picks 16 per box, at least 65536.
func _init(liquids: Array = [], p_margin: float = 2.0, p_cell: float = 16.0, max_entries: int = 0) -> void:  # perf-lint: allow untyped_array hosts pass GSPropBuoyancy's untyped list
	source = liquids
	_source_size = liquids.size()
	margin = maxf(p_margin, 0.0)
	cell = maxf(p_cell, 0.5)
	for liquid: Dictionary in liquids:
		boxes.append(liquid["box"] as AABB)
		materials.append(liquid.get("material"))
	var _sized := _all.resize(boxes.size())
	for i: int in boxes.size():
		_all[i] = i
	if boxes.size() <= DIRECT_MAX:
		return
	var limit := max_entries if max_entries > 0 else maxi(boxes.size() * 16, 65536)
	while _entries_at(cell) > limit:
		cell *= 2.0
	_build_cells()


## Whether this index was built from [param liquids] (the same array, still the same size).
func is_for(liquids: Array) -> bool:  # perf-lint: allow untyped_array hosts pass GSPropBuoyancy's untyped list
	return is_same(liquids, source) and liquids.size() == _source_size


## The indices of the boxes that may lie within [member margin] of [param at], ascending. Shared: read it, never edit it.
func candidates(at: Vector3) -> PackedInt32Array:
	if boxes.size() <= DIRECT_MAX:
		return _all
	return _cells.get(Vector2i(floori(at.x / cell), floori(at.z / cell)), _none)


## The first box (in list order) whose box grown by [param grow] holds [param at], or -1. [param grow] must not exceed
## [member margin].
func first_near(at: Vector3, grow: float) -> int:
	for i: int in candidates(at):
		if boxes[i].grow(grow).has_point(at):
			return i
	return -1


func _entries_at(size: float) -> int:
	var total := 0
	for box: AABB in boxes:
		var x0 := floori((box.position.x - margin) / size)
		var x1 := floori((box.end.x + margin) / size)
		var z0 := floori((box.position.z - margin) / size)
		var z1 := floori((box.end.z + margin) / size)
		total += (x1 - x0 + 1) * (z1 - z0 + 1)
	return total


func _build_cells() -> void:
	_cells.clear()
	for i: int in boxes.size():
		var box := boxes[i]
		for x: int in range(floori((box.position.x - margin) / cell), floori((box.end.x + margin) / cell) + 1):
			for z: int in range(floori((box.position.z - margin) / cell), floori((box.end.z + margin) / cell) + 1):
				var key := Vector2i(x, z)
				# A new cell gets its own array: a packed array inside a Variant is shared, so appending to a shared
				# default would grow every cell (and [member _none]) at once.
				var list: PackedInt32Array = _cells[key] if _cells.has(key) else PackedInt32Array()
				var _added := list.append(i)
				_cells[key] = list
