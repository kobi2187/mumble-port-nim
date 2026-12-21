## PipeWire tests against the user's real server, so they only ever PLAY
## SILENCE and never open a capture stream (that would record the microphone).
## Skips when the library or a server is missing. Needs `-d:withPipeWire`.
when not defined(withPipeWire):
  echo "SKIP: build with -d:withPipeWire"
else:
  import std/[assertions, os, atomics]
  import nimxound/[types, backend, engine, flux]
  import nimxound/backends/pipewire

  block hostile_capture_ranges_stay_inside_the_buffer:
    doAssert captureRange(0, 400, 4096, 4) == (0, 100)
    doAssert captureRange(4000, 4096, 4096, 4) == (4000, 24)
    doAssert captureRange(4096, 8, 4096, 4) == (0, 2) # offset wraps
    doAssert captureRange(0, high(uint32), 4096, 4) == (0, 1024)
    doAssert captureRange(high(uint32), high(uint32), 4096, 4).frames == 0
    doAssert captureRange(0, 3, 4096, 4) == (0, 0) # less than one frame
    doAssert captureRange(0, 4096, 0, 4) == (0, 0)
    doAssert captureRange(0, 4096, 4096, 0) == (0, 0)

  proc main() =
    var count, bad, added: Atomic[int]

    proc cfg(): FluxConfig =
      FluxConfig(direction: dirOut, bitFormat: bfIntegerSigned, sampleBits: 16,
                 sampleRate: 48000, channels: 2)

    proc waitFor(target: int): bool =
      for _ in 0 ..< 400:
        if count.load >= target: return true
        sleep(10)
      false

    proc onOut(d: var FluxData) =
      if d.frames == 0 or d.data.isNil: bad.atomicInc
      d.frames = 0 # silence
      count.atomicInc

    proc onHuge(d: var FluxData) =
      zeroMem(d.data, int(d.frames) * 8)
      d.frames = high(uint32) # hostile: must be clamped, not trusted
      count.atomicInc

    proc onAdded(n: Node) = added.atomicInc

    if backendInit(bkPipeWire) != ecOk:
      echo "SKIP: libpipewire unavailable"
      return
    doAssert backendName(bkPipeWire) == "PipeWire"
    doAssert backendVersion(bkPipeWire).len > 0

    let e = engineNew(bkPipeWire)
    doAssert not e.isNil
    doAssert engineNodes(e).len == 0 # not started
    doAssert engineNameSet(e, "nimxound test") == ecOk
    if engineStart(e, EngineFeedback(nodeAdded: onAdded)) != ecOk:
      echo "SKIP: no reachable PipeWire server"
      doAssert engineFree(e) == ecOk
      return
    doAssert engineStart(e, EngineFeedback()) == ecInit # already started
    doAssert engineNameSet(e, "nimxound test 2") == ecOk
    let nodes = engineNodes(e)
    doAssert added.load >= nodes.len
    var output = ""
    for n in nodes:
      doAssert n.id.len > 0 and n.direction != dirNone
      if n.direction in {dirOut, dirBoth}: output = n.id
    if output.len == 0:
      echo "SKIP: no output device"
      doAssert engineFree(e) == ecOk
      return

    block playback_silence:
      let f = fluxNew(e)
      var c = cfg()
      doAssert fluxPause(f, true) == ecInit # not started
      doAssert fluxNameSet(f, "silence") == ecOk
      doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
      doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecInit
      doAssert waitFor(3)
      doAssert bad.load == 0
      doAssert fluxPause(f, true) == ecOk
      sleep(200)
      let paused = count.load
      sleep(200)
      doAssert count.load == paused
      doAssert fluxPause(f, false) == ecOk
      doAssert waitFor(paused + 3)
      doAssert fluxStop(f) == ecOk
      doAssert fluxStop(f) == ecInit
      let before = count.load
      sleep(100)
      doAssert count.load == before # no callback after stop
      c.node = output
      doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
      doAssert waitFor(before + 3) # restart works, on a named device
      doAssert fluxFree(f) == ecOk

    block hostile_frames_are_clamped:
      let f = fluxNew(e)
      var c = cfg()
      c.sampleBits = 24 # the case upstream's frame size got wrong
      count.store 0
      doAssert fluxStart(f, c, FluxFeedback(process: onHuge)) == ecOk
      doAssert waitFor(3)
      doAssert fluxStop(f) == ecOk

    block rejects_bad_config_and_unknown_device:
      let f = fluxNew(e)
      var c = cfg()
      c.sampleBits = 12
      doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
      c = cfg()
      c.node = "no_such_pipewire_device_xyz"
      doAssert fluxStart(f, c, FluxFeedback()) == ecConnect
      doAssert fluxStop(f) == ecInit

    block engine_stop_ends_running_streams:
      let f = fluxNew(e)
      var c = cfg()
      doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
      doAssert engineStop(e) == ecOk
      doAssert fluxStop(f) == ecInit
      doAssert fluxStart(f, c, FluxFeedback()) == ecInit
      doAssert engineStart(e, EngineFeedback()) == ecOk # engine restart
      doAssert engineNodes(e).len == nodes.len # listed without a callback
      doAssert engineFree(e) == ecOk

    echo "played silence on ", nodes.len, " device(s)"

  main()
