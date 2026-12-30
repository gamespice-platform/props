<p align="right"><a href="README.md">← Back to docs</a></p>

# Physics props on a map

`GSPropPhysField` is the node a game adds to make a map's crates, barrels and furniture move: people push them and stand behind them, shots knock them about, blasts throw them, and a prop with `explode` blows up and sets off its neighbours.

Everything per tick runs in GameSpice Sim (`GSSimPropField`, Sim API 212). Godot's `RigidBody3D` is the solver. Without that class `GSPropPhysField.available()` is false: a game then keeps its static props and drops nothing.

## The rows

The game document's `phys_props`. **The order is the network id**, so both ends build every row and no one skips any.

```
{"model", "at": [x,y,z], "yaw", "angles", "scale", "size": metres or [x,y,z], "skin", "stand_in", "drop": [indices],
 "phys": {"kind", "mass": kg, "health": 0 = unbreakable, "material": "metal|wood|plastic|glass|stone|other",
          "frozen": true = fixed until damaged or blasted,
          "explode": {"damage", "radius", "force"}}}      absent = does not explode
```

`angles` is `[pitch, yaw, roll]` in Source degrees, only on a tilted prop; the turn is taken from `yaw` and its pitch and roll.

`drop` names entries of the document's own static collision list that are this prop. Leave them out of the static world, or there is an invisible wall where the prop was. The body's shape is the first of these that exists: the stand-in's `boxes` and `hulls`, the drawn node's box, the row's `size` standing on `at`. A `size` of one number, which is what the converter writes, is the drawn longest side before `scale`, so it gives a cube. Give a server and its clients the same `boxes` or `hulls`: a box measured from a model that only one of them loaded makes two different bodies.

## Wiring a game

```gdscript
if GSPropPhysField.available():
	var stands := mesh.prop_stand_ins(rows)             # GSMapBspMesh; or {node, boxes: GSPropPhysField.boxes_of(solid, drop)}
	field = GSPropPhysField.new()
	field.authoritative = is_server
	field.draw = not dedicated
	field.prop_layer = SOLID                            # what people, bots and shots collide with
	field.prop_mask = SOLID
	field.walls = WORLD
	field.mirror = trace_mirror                         # a game that moves, sees or shoots by GSSimTraceMirror
	field.send = _send_props                            # func(bytes, reliable)
	map.add_child(field)                                # at the map's origin, in the tree, before build
	field.exploded.connect(_on_prop_exploded)
	field.build(rows, stands)
```

Also give the map's world options `phys_props: rows` (GameSpice Maps), so the drawn batch and the static props leave them out.

| When | Call |
| --- | --- |
| Every server tick | `field.wind = weather.wind()`, then `field.step(delta, feet, velocities, radii, heights)`, before `mirror.sync_dynamic()` |
| Send rate | `field.publish()`: events reliable, moves unreliable, up to `send_bytes` each |
| Somebody joined | send `field.snapshot()` reliably, once their map is up |
| A packet at a client | `field.receive(bytes)`; the frames are the field's own |
| A grenade or rocket | `field.blast(at, radius, damage, force, by)` |
| A new round | `field.reset()` on both ends |
| `exploded(id, at, damage, radius, force, by)` | on the server the game's own explosion hurts people, credit to `by`; on a client (`by` 0) shake the camera |

A game whose explosion calls `field.blast` itself is safe inside `exploded`: the props' part is done, so that call is ignored.

Shots need nothing in a game on GameSpice Combat 16: a body has `shot(damage, point, direction, attacker)`, `hurt(damage, point, kind, attacker)` and `is_broken()`. A knife or a trace of the game's own calls the first two.

Moves are absolute, so a lost packet is repaired by the next one; a prop at rest is sent until it has been said and then costs nothing. `by` is the game's own id for who did it, 0 for nobody.

## Weather and disasters

Wind acts by the prop's area and mass, only on props in the open. Bodies are in the group `disaster_bodies`, so GameSpice Natural Disasters lifts and throws them; it wakes sleeping ones. A `frozen` prop stays until something damages it.

## The look

On a machine that draws: a fireball, smoke, dust, sparks, a flash, the stock blast sound and a scorch on the ground, pooled; a flame on a burning barrel (GameSpice FX, when there). A metal prop throws its lid, bottom and four torn panels in its own colour, from the event's seed, so every client sees much the same. The colour is the drawn prop's, read when it is hung on its body, in `build` or later (`body_of(id).add_child(model)`); `tint_of(id)` tells it. They are only drawn: they hurt and block nobody.

- `draw_blast(at, radius)` draws the game's own explosion instead; the pieces still fly.
- `breaker` is a `GSFxBreak` for what is not metal.
- `look.pool`, `look.detail`, `look.scorch_time`, `debris.pieces_max`, `debris.keep` set the cost.
- `warm_items()` goes to the loading cover's warm up.

## Limits and feel

`field.rules = {...}` before `build`; 0 is no limit. A name left out keeps its default.

| Name | Default | |
| --- | --- | --- |
| `awake_max`, `budget_speed` | 0, 1 | props awake at once; over it the slowest under that speed (m/s) are put to sleep |
| `sleep_after`, `kill_y` | 0.5, -1000 | seconds still before sleep; the height below which a prop is `lost` |
| `push_mass`, `push_mass_max`, `push_scale` | 40, 250, 1 | the mass somebody walks along at full pace; the most anybody moves |
| `shot_push`, `shot_speed_max` | 4, 4 | impulse (N s) a point of damage; the most speed (m/s) from one shot |
| `blast_speed_max`, `blast_lift`, `blast_damage` | 18, 0.35, 1 | |
| `ignite_share`, `burn_time` | 0.6, 4 | the health share under which an explosive prop burns; for how long |
| `chain_min`, `chain_max` | 0.06, 0.35 | seconds until a blast sets off the next |
| `impact_min`, `impact_damage` | 8, 6 | the change of speed that hurts a prop; damage a m/s over it |
| `wind_scale`, `wind_wake` | 1, 4 | 0 is off; the push (m/s2) that moves a resting prop |
| `shelter_every`, `shelter_checks` | 1, 8 | seconds between looks at whether a prop is in the open; looks a tick |
| `delay`, `gap`, `jump` | 0.1, 0.15, 6 | a client's delay and longest guess (s); the step (m) it does not glide over |
