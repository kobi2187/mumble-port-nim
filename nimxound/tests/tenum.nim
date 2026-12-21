## Port of upstream TestEnum: every registered backend reports a name, and a
## backend that can start enumerates well-formed nodes. Only the Dummy and
## (when libasound exists) ALSA backends are started: both are side-effect free.
import std/assertions

import nimxound

block enumerate_backends:
  var seen = 0
  for b in Backend:
    if not backendExists(b): continue
    inc seen
    doAssert backendName(b).len > 0
  doAssert seen >= 1 # at least the Dummy backend

block nodes_are_well_formed:
  for b in [bkDummy, bkAlsa]:
    if not backendExists(b) or backendInit(b) != ecOk: continue
    let e = engineNew(b)
    doAssert not e.isNil
    doAssert engineStart(e, EngineFeedback()) == ecOk
    for n in engineNodes(e):
      doAssert n.id.len > 0
      doAssert n.direction != dirNone or b == bkAlsa # ALSA may report unknown IOID
    doAssert engineStop(e) == ecOk
    doAssert engineFree(e) == ecOk
    doAssert backendDeinit(b) == ecOk
