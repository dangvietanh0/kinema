extends RefCounted
## Build-wide feature switches. A switch here hides or refuses a whole
## surface without deleting its code, so it can come back in a later build.
##
## `rig_authoring`: building rigs by hand (Add rig, add/rename/reparent/delete
## bones, rest editing, skin binding). It is locked in 0.4.2. Skeletons that
## arrive with an imported model are unaffected: they are detected, shown and
## posed (Pose, IK, poses, bone keys) as before.
static var rig_authoring := false

const RIG_LOCK_MESSAGE := "Rig building is locked in this build. Imported skeletons can still be posed and keyed."
