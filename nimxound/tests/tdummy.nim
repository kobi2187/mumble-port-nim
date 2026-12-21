## Engine/Flux/backend dispatch exercised end to end through the Dummy backend.
import std/assertions

import nimxound/[types, backend, engine, flux, dummy]

proc outConfig(): FluxConfig =
  FluxConfig(direction: dirOut, bitFormat: bfIntegerSigned, sampleBits: 16,
             sampleRate: 48000, channels: 2)

block backend_registry:
  doAssert backendExists(bkDummy)
  doAssert not backendExists(bkWasapi)
  doAssert backendName(bkDummy) == "Dummy"
  doAssert backendName(bkWasapi) == ""
  doAssert backendInit(bkDummy) == ecOk
  doAssert backendDeinit(bkDummy) == ecOk
  doAssert backendInit(bkWasapi) == ecNull

block engine_missing_backend:
  doAssert engineNew(bkWasapi).isNil

block engine_lifecycle_and_nodes:
  let e = engineNew(bkDummy)
  doAssert not e.isNil
  doAssert engineNameSet(e, "mumble") == ecOk
  doAssert engineName(e) == "mumble"
  var added, removed: seq[string]
  proc onAdded(n: Node) = added.add n.id
  proc onRemoved(n: Node) = removed.add n.id
  let fb = EngineFeedback(nodeAdded: onAdded, nodeRemoved: onRemoved)
  doAssert engineStart(e, fb) == ecOk
  doAssert engineStart(e, fb) == ecOk # idempotent: no duplicate callbacks
  doAssert added == @["dummy-in", "dummy-out"]
  let nodes = engineNodes(e)
  doAssert nodes.len == 2
  doAssert nodes[0].direction == dirIn and nodes[1].direction == dirOut
  doAssert engineStop(e) == ecOk
  doAssert removed == @["dummy-in", "dummy-out"]
  doAssert engineFree(e) == ecOk
  # use after free fails closed instead of crashing
  doAssert engineStart(e, EngineFeedback()) == ecNull
  doAssert engineFree(e) == ecNull

block flux_output_pump:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  doAssert not f.isNil
  doAssert fluxEngine(f) == e
  var cfg = outConfig()
  var seen: seq[uint32]
  proc onOut(d: var FluxData) =
    seen.add d.frames
    doAssert not d.data.isNil
    cast[ptr UncheckedArray[int16]](d.data)[0] = 7
  let fb = FluxFeedback(process: onOut)
  doAssert fluxPause(f, true) == ecInit # not started yet
  doAssert fluxStop(f) == ecInit
  doAssert pump(f, 10) == ecInit
  doAssert fluxStart(f, cfg, fb) == ecOk
  doAssert fluxStart(f, cfg, fb) == ecInit # already running
  doAssert pump(f, 480) == ecOk
  doAssert seen == @[480'u32]
  doAssert fluxPause(f, true) == ecOk
  doAssert pump(f, 480) == ecOk # paused: device delivers nothing
  doAssert seen.len == 1
  doAssert fluxPause(f, false) == ecOk
  doAssert pump(f, 240) == ecOk
  doAssert seen == @[480'u32, 240'u32]
  doAssert fluxStop(f) == ecOk
  doAssert fluxStart(f, cfg, fb) == ecOk # restartable after stop
  doAssert fluxStop(f) == ecOk
  doAssert fluxFree(f) == ecOk
  doAssert fluxFree(f) == ecNull
  doAssert engineFree(e) == ecOk

block flux_input_gets_silence:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  var cfg = outConfig()
  cfg.direction = dirIn
  var sum = 0
  proc onIn(d: var FluxData) =
    let p = cast[ptr UncheckedArray[byte]](d.data)
    for i in 0 ..< int(d.frames) * 4: sum += int(p[i])
  let fb = FluxFeedback(process: onIn)
  doAssert fluxStart(f, cfg, fb) == ecOk
  doAssert pump(f, 100) == ecOk
  doAssert sum == 0
  doAssert fluxStop(f) == ecOk

block flux_rejects_bad_direction:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  var cfg = outConfig()
  cfg.direction = dirBoth
  doAssert fluxStart(f, cfg, FluxFeedback()) == ecGeneric
  cfg.direction = dirOut
  doAssert fluxStart(f, cfg, FluxFeedback()) == ecOk # no callback is tolerated
  doAssert pump(f, 10) == ecOk

block flux_name:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  doAssert fluxNameSet(f, "voice") == ecOk
  doAssert fluxName(f) == "voice"

block flux_rejects_invalid_config_before_allocating:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  var cfg = outConfig()
  cfg.sampleRate = high(uint32)
  doAssert fluxStart(f, cfg, FluxFeedback()) == ecNegotiate
  doAssert pump(f, 1) == ecInit # failed start must not leave it running

block pump_caps_request_size:
  let e = engineNew(bkDummy)
  let f = fluxNew(e)
  var cfg = outConfig()
  doAssert fluxStart(f, cfg, FluxFeedback()) == ecOk
  doAssert pump(f, high(uint32)) == ecNegotiate # no multi-GB allocation
  doAssert pump(f, 48000 * 10) == ecOk

block pump_rejects_foreign_flux:
  doAssert pump(nil, 1) == ecNull
