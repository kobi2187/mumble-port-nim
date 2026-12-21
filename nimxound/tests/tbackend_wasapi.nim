## WASAPI tests. They only ever PLAY SILENCE and never open a capture stream
## (that would record the microphone). From Linux:
##   nim c -d:mingw tests/tbackend_wasapi.nim && wine tests/tbackend_wasapi.exe
when not defined(windows):
  echo "SKIP: Windows only"
else:
  import std/[assertions, os, atomics]
  import nimxound/[types, backend, engine, flux]
  import nimxound/backends/wasapi

  proc main() =
    var count, bad, added: Atomic[int]

    proc cfg(): FluxConfig =
      FluxConfig(direction: dirOut, bitFormat: bfFloat, sampleBits: 32,
                 sampleRate: 48000, channels: 2)

    proc waitFor(target: int): bool =
      for _ in 0 ..< 400:
        if count.load >= target: return true
        sleep(10)
      false

    proc onOut(d: var FluxData) =
      if d.frames == 0 or d.data.isNil: bad.atomicInc
      d.frames = 0 # silence; upstream span forever here
      count.atomicInc

    proc onHuge(d: var FluxData) =
      zeroMem(d.data, int(d.frames) * 8)
      d.frames = high(uint32) # hostile: must be clamped, not trusted
      count.atomicInc

    proc onAdded(n: Node) = added.atomicInc

    doAssert backendInit(bkWasapi) == ecOk
    doAssert backendName(bkWasapi) == "WASAPI"
    doAssert backendVersion(bkWasapi).len > 0
    let e = engineNew(bkWasapi)
    doAssert not e.isNil
    doAssert engineStart(e, EngineFeedback(nodeAdded: onAdded)) == ecOk
    doAssert engineStart(e, EngineFeedback()) == ecInit
    let nodes = engineNodes(e)
    doAssert added.load == nodes.len
    var output, input = ""
    for n in nodes:
      doAssert n.id.len > 0 and n.name.len > 0
      if n.direction == dirOut: output = n.id
      if n.direction == dirIn: input = n.id

    block refuses_formats_windows_would_misread:
      let f = fluxNew(e)
      var c = cfg()
      c.bitFormat = bfIntegerSigned
      c.sampleBits = 24
      doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
      doAssert c.sampleBits == 32 and c.bitFormat == bfIntegerSigned
      c.bitFormat = bfIntegerUnsigned
      c.sampleBits = 16
      doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
      doAssert c.sampleBits == 16 and c.bitFormat == bfIntegerSigned
      c = cfg()
      c.sampleBits = 12
      doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
      doAssert fluxPause(f, true) == ecInit
      doAssert fluxStop(f) == ecInit

    block unknown_or_wrong_device:
      let f = fluxNew(e)
      var c = cfg()
      c.node = "no such device"
      doAssert fluxStart(f, c, FluxFeedback()) == ecConnect
      if input.len > 0: # an input device cannot be played to
        c.node = input
        doAssert fluxStart(f, c, FluxFeedback()) == ecConnect

    if output.len == 0:
      echo "SKIP: no output device"
      doAssert engineFree(e) == ecOk
      return

    block playback_silence:
      let f = fluxNew(e)
      var c = cfg()
      c.sampleRate = 44100 # probably not what the device runs at
      var r = fluxStart(f, c, FluxFeedback(process: onOut))
      if r == ecNegotiate:
        echo "device proposes ", c.bitFormat, " ", c.sampleBits, " ", c.sampleRate, " ", c.channels
        r = fluxStart(f, c, FluxFeedback(process: onOut))
      doAssert r == ecOk
      doAssert fluxStart(f, c, FluxFeedback()) == ecInit
      doAssert waitFor(5)
      doAssert bad.load == 0
      sleep(300)
      doAssert count.load < 200 # no busy loop
      doAssert fluxPause(f, true) == ecOk
      doAssert fluxPause(f, false) == ecOk
      let resumed = count.load
      doAssert waitFor(resumed + 3)
      doAssert fluxStop(f) == ecOk
      doAssert fluxStop(f) == ecInit
      let before = count.load
      c.node = output
      doAssert fluxStart(f, c, FluxFeedback(process: onHuge)) == ecOk # restart
      doAssert waitFor(before + 3)
      doAssert fluxFree(f) == ecOk

    doAssert engineStop(e) == ecOk
    doAssert engineStart(e, EngineFeedback()) == ecOk # engine restart
    doAssert engineFree(e) == ecOk
    echo "played silence, ", nodes.len, " device(s)"

  main()
