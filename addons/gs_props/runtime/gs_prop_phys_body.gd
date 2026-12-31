extends GSSimPropBody

## One prop of a [GSPropPhysField]. GameSpice Combat finds what a round can break by these methods, and gives one that has
## [method shot] the direction and the shooter.

var id := -1
## The field's GSSimPropField.
var native: Object = null
var extent := Vector3.ONE
