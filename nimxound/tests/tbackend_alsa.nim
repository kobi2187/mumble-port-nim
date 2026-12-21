## ALSA tests run against the device-free `null` PCM and skip cleanly when
## libasound is missing.
import std/[assertions, os, atomics, strutils]

import nimxound/[types, backend, engine, flux]
import nimxound/backends/alsa

block node_id_whitelist:
  doAssert validNodeId("default")
  doAssert validNodeId("hw:CARD=PCH,DEV=0")
  doAssert validNodeId("plughw:1,0")
  doAssert not validNodeId("")
  doAssert not validNodeId("a b")
  doAssert not validNodeId("{ type file }")
  doAssert not validNodeId("pcm.x\"y")
  doAssert not validNodeId("a\nb")
  doAssert not validNodeId("a\\b")
  doAssert not validNodeId("../etc/passwd")
  doAssert not validNodeId('a'.repeat(257))

if backendInit(bkAlsa) != ecOk:
  echo "SKIP: libasound unavailable"
  quit 0

var count, zeros, badFrames: Atomic[int]

proc cfg(dir: Direction): FluxConfig =
  FluxConfig(node: "null", direction: dir, bitFormat: bfIntegerSigned,
             sampleBits: 16, sampleRate: 48000, channels: 2)

proc waitFor(target: int): bool =
  for _ in 0 ..< 300:
    if count.load >= target: return true
    sleep(10)
  false

proc onOut(d: var FluxData) =
  if d.frames != 480: badFrames.atomicInc
  count.atomicInc

proc onIn(d: var FluxData) =
  let p = cast[ptr UncheckedArray[byte]](d.data)
  var allZero = true
  for i in 0 ..< int(d.frames) * 4:
    if p[i] != 0: allZero = false
  if allZero: zeros.atomicInc
  count.atomicInc

block backend_info:
  doAssert backendName(bkAlsa) == "ALSA"
  doAssert backendVersion(bkAlsa).len > 0

block nodes_listed_and_copied:
  let e = engineNew(bkAlsa)
  doAssert not e.isNil
  let nodes = engineNodes(e)
  var sawNull = false
  for n in nodes:
    doAssert n.id.len > 0
    if n.id == "null": sawNull = true
  doAssert sawNull
  doAssert engineFree(e) == ecOk

block playback_restart_and_stop:
  let e = engineNew(bkAlsa)
  let f = fluxNew(e)
  var c = cfg(dirOut)
  doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
  doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecInit
  doAssert waitFor(3)
  doAssert badFrames.load == 0
  doAssert fluxPause(f, true) == ecOk
  sleep(50)
  let paused = count.load
  sleep(100)
  doAssert count.load <= paused + 1 # paused: callbacks stop (one in flight)
  doAssert fluxPause(f, false) == ecOk
  doAssert fluxStop(f) == ecOk
  doAssert fluxStop(f) == ecInit
  # upstream bug: halt flag never reset, so a restarted flux was dead
  let before = count.load
  doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
  doAssert waitFor(before + 3)
  doAssert fluxFree(f) == ecOk # stops the thread
  doAssert engineFree(e) == ecOk

block capture_delivers_silence:
  let e = engineNew(bkAlsa)
  let f = fluxNew(e)
  var c = cfg(dirIn)
  count.store 0
  doAssert fluxStart(f, c, FluxFeedback(process: onIn)) == ecOk
  doAssert waitFor(2)
  doAssert fluxStop(f) == ecOk
  doAssert zeros.load > 0

block rejects_bad_input_without_opening:
  let e = engineNew(bkAlsa)
  let f = fluxNew(e)
  var c = cfg(dirOut)
  c.node = "{ type file }"
  doAssert fluxStart(f, c, FluxFeedback()) == ecGeneric
  c = cfg(dirOut)
  c.node = "nonexistent_device_xyz"
  doAssert fluxStart(f, c, FluxFeedback()) == ecGeneric
  c = cfg(dirOut)
  c.channels = 0
  doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
  doAssert fluxStop(f) == ecInit # nothing was left running

doAssert backendDeinit(bkAlsa) == ecOk
