extends RefCounted

## GameSpice Props' API level. The rule for bumping it is on [GSAddonApi].
##
## LEVEL rises by one for anything a game could call that did not exist before. OLDEST is
## raised to LEVEL when something a game could have called is removed or changes meaning,
## because every pack built before that no longer compiles against this addon.

# 1: everything before this file existed (an absent file reads as 1).
# 2: hunt/: GSPropDisguise, GSPropDisguiseRules and GSPropTaunts.
# 3: core/: GSPropPieces (collision shaped like the model).
# 4: GSPropDisguise.lean_basis, standing_size, standing_hull, middle_height, model_transform,
#    box_transform: a leant prop rests on the floor.
# 5: toys/: GSPropBodyCatalogue, GSPropBodyBox, GSPropBody, GSPropBodyRules, GSPropBodySounds,
#    GSPropBodyLook (networked physics toys and interactables placed by a map's data).
# 6: GSPropBody.carry, surface_velocity, show_state's delta; GSPropBodyBox.carry_for;
#    GSPropCarry.toys (a roundabout carries the people standing on it); GSPropBodyBox.shot
#    shot_along and blast (a hit scan's damage and an explosion turned into a push), a shot
#    bell rings.
# 7: core/: GSPropModel (a model file as a body's picture, hull and mass) and GSPropFolder
#    (a folder of .glb/.gltf files, with optional JSON sidecars, becomes catalogue props).
# 8: tools/: GSToolView (the first-person model of a held tool or toy, joins gs_view_model).
# 9: runtime/: GSPropPaneImpacts (pane impacts kept between ticks; native GSSimPaneSweep when loaded).
# 10: GSPropSpawner.live_props (the live props as one shared read-only array, rebuilt on change).
# 11: GSPropSpawner.live_count_of (live props of one def, counted once per change).
# 12: GSLiquidIndex (liquid boxes on a grid); GSPropBuoyancy.apply_indexed, near_liquid_in.
# 13: GSPropBodyBox.reuse_toys (a rebuild moves the loose toys home instead of making new ones);
#    GSPropBody.can_reset_home, reset_home.
# 14: GSPropBodySenses (toy sounds heard in GameSpice Sim when that is loaded; GSPropBodySenses.native);
#    GSPropBody.knocked. Needs gs-core 68 (GSNativeHooks).
# 15: GSPropBodyBox.push_all (the whole roster pushed in one call); GSPropBodyPush (pushes given in GameSpice Sim
#    when that is loaded; GSPropBodyPush.native).
# 16: GSPropBodySwings (hinged toys swung in GameSpice Sim when that is loaded; GSPropBodySwings.native); the box's
#    advance keeps its toys' rests there too (GSPropBodyPush.native).
# 17: GSPropBodyBox.blast_sight (a wall stops a blast's push).
# 18: GSPropPhysField (a map's physics props and exploding barrels, run in GameSpice Sim 193; static without it).
const LEVEL := 18
const OLDEST := 1
