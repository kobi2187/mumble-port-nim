## PulseAudio tests against the user's real server, so they only ever PLAY
## SILENCE and never open a capture stream (that would record the microphone).
## Skips when libpulse or a server is missing. Needs `-d:withPulse`.
when not defined(withPulse):
  echo "SKIP: build with -d:withPulse"
else:
  import std/[assertions, os, atomics]
  import nimxound/[types, backend, engine, flux]
  import nimxound/backends/pulse

  if backendInit(bkPulseAudio) != ecOk:
    echo "SKIP: libpulse unavailable"
  else:
    var count, bad: Atomic[int]
    var added: Atomic[int]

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
      count.atomicInc

    proc onHuge(d: var FluxData) =
      d.frames = high(uint32) # hostile: must be clamped, not trusted
      count.atomicInc

    proc onAdded(n: Node) = added.atomicInc

    doAssert backendName(bkPulseAudio) == "PulseAudio"
    doAssert backendVersion(bkPulseAudio).len > 0

    let e = engineNew(bkPulseAudio)
    doAssert not e.isNil
    if engineStart(e, EngineFeedback(nodeAdded: onAdded)) != ecOk:
      echo "SKIP: no reachable PulseAudio server"
      doAssert engineFree(e) == ecOk
    else:
      doAssert engineStart(e, EngineFeedback()) == ecInit # already started
      let nodes = engineNodes(e)
      doAssert nodes.len > 0
      var sawOut = false
      for n in nodes:
        doAssert n.id.len > 0
        if n.direction in {dirOut, dirBoth}: sawOut = true
      doAssert sawOut
      doAssert added.load == nodes.len or added.load >= 1

      block playback_silence:
        let f = fluxNew(e)
        var c = cfg()
        doAssert fluxPause(f, true) == ecInit # not started
        doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
        doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecInit
        doAssert waitFor(3)
        doAssert bad.load == 0
        doAssert fluxPause(f, true) == ecOk
        doAssert fluxPause(f, false) == ecOk
        doAssert fluxStop(f) == ecOk
        doAssert fluxStop(f) == ecInit
        let before = count.load
        doAssert fluxStart(f, c, FluxFeedback(process: onOut)) == ecOk
        doAssert waitFor(before + 3) # restart works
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
        c.node = "no_such_pulse_device_xyz"
        # The server may reject or silently fall back to the default sink;
        # either way the flux must end up in a consistent state.
        let r = fluxStart(f, c, FluxFeedback())
        doAssert r in {ecOk, ecConnect, ecGeneric}
        doAssert fluxStop(f) == (if r == ecOk: ecOk else: ecInit)

      doAssert engineStop(e) == ecOk
      doAssert engineStart(e, EngineFeedback()) == ecOk # engine restart
      doAssert engineNodes(e).len > 0
      doAssert engineFree(e) == ecOk
