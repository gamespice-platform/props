extends Node3D

## What a game sets on a [GSPropBodyBox] and hears from it.

## A toy made a sound: play [param id] at [param at], [param strength] 0..1.
signal sound(id: StringName, at: Vector3, strength: float)

## A toy was used. Server side.
signal used(index: int)

var catalogue: GSPropBodyCatalogue = null
var rules: GSPropBodyRules = GSPropBodyRules.new()

## Whether this end simulates the toys (a server, an offline game) or draws replicated states.
var authoritative: bool = true

## Whether to build meshes, lights and particles, and to listen for knocks. False on a server.
var draw: bool = true

## Collision bits. Loose toys are on [member loose_layer], which people should not collide
## with; the rest on [member solid_layer], which they should (to stand on a see-saw).
var loose_layer: int = 1
var loose_mask: int = 1
var solid_layer: int = 1
var solid_mask: int = 1

## A layer nothing collides with, for the footprints a bot's walkable mesh is baked round
## ([method nav_bodies]). 0 builds none.
var footprint_layer: int = 0

## What the use key's ray stops at: the toys' layers and whatever walls should block a reach.
var aim_mask: int = 0xFFFFFFFF

## Gravity a person's weight is under, m/s².
var gravity: float = 20.0

## Below this a toy is lost and [member lost_mode] applies.
var kill_y: float = -30.0

## What becomes of a lost toy: home (where the map placed it), the last spot it rested at (home
## when it never rested, as with a toy dropped over a pit), or gone.
enum LostMode { HOME, LAST_REST, REMOVE }
var lost_mode: LostMode = LostMode.HOME

## A toy this far below where it last rested is lost too, so a drop over a pit is noticed in a
## second, not at `kill_y` (0: only `kill_y` counts).
var fall_limit: float = 0.0

## A toy was lost, before [member lost_mode] is applied; a removal frees it after the handlers.
signal lost(toy: GSPropBody)

## Further than this from home, a toy goes home at the next round (and at once when it is
## asleep there, so a ball kicked into a corner of the map stays put for the round).
var lost_distance: float = 80.0

var toys: Array[GSPropBody] = []

## Seconds at rest after which an awake loose toy is put to sleep (0: the engine's own timer).
var sleep_after: float = 0.0

## Placements naming toys this catalogue does not have: left out, listed once.
var missing: PackedStringArray = PackedStringArray()

## A [method build] over a built map keeps each loose toy (same index, same definition) and moves
## it home instead of freeing it and making a new one: a new body in the physics space costs a
## round's first frame several milliseconds. Off by default, because a kept toy keeps whatever a
## game hung under it; a game turning it on lets go of that on its own (a net identity, say)
## before the build. API 13.
var reuse_toys: bool = false

## Callable(from: Vector3, to: Vector3) -> bool: whether a [method blast] at one point can see the other, by
## the game's own trace (GSTrace.line_of_sight fits). Unset, a blast goes through walls.
var blast_sight: Callable = Callable()
