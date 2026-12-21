## Sndio tests: pure helpers and failure paths only (no sndiod available).
## Needs `-d:withSndio` (the header must exist); skips otherwise.
when not defined(withSndio):
  echo "SKIP: build with -d:withSndio"
else:
  import std/[assertions, strutils, os]
  import nimxound/[types, backend, engine, flux]
  import nimxound/backends/sndio

  block device_name_whitelist:
    doAssert validDeviceName("default")
    doAssert validDeviceName("snd/0")
    doAssert validDeviceName("rsnd/12")
    doAssert validDeviceName("snd/0.default")
    doAssert not validDeviceName("")
    doAssert not validDeviceName("snd/")
    doAssert not validDeviceName("snd/x")
    doAssert not validDeviceName("snd@evil.example/0") # no remote servers
    doAssert not validDeviceName("/dev/audio0")
    doAssert not validDeviceName("snd/0.")
    doAssert not validDeviceName("snd/0.a b")
    doAssert not validDeviceName("snd/" & '1'.repeat(40))

  block bytes_per_sample:
    doAssert bytesPerSample(8) == 1
    doAssert bytesPerSample(16) == 2
    doAssert bytesPerSample(24) == 4
    doAssert bytesPerSample(32) == 4

  block failure_paths:
    if backendInit(bkSndio) != ecOk:
      echo "SKIP: libsndio unavailable"
    else:
      doAssert backendName(bkSndio) == "Sndio"
      let e = engineNew(bkSndio)
      doAssert engineNodes(e).len == 0
      let f = fluxNew(e)
      var c = FluxConfig(direction: dirOut, bitFormat: bfIntegerSigned,
                         sampleBits: 16, sampleRate: 48000, channels: 2)
      c.node = "snd@evil.example/0"
      doAssert fluxStart(f, c, FluxFeedback()) == ecGeneric
      c.node = "snd/0"
      let r = fluxStart(f, c, FluxFeedback()) # needs sndiod: usually absent
      doAssert r in {ecOk, ecGeneric, ecNegotiate}
      doAssert fluxStop(f) == (if r == ecOk: ecOk else: ecInit)
      c = FluxConfig(direction: dirOut, bitFormat: bfFloat, sampleBits: 32,
                     sampleRate: 48000, channels: 2)
      doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
      doAssert fluxFree(f) == ecOk
      doAssert engineFree(e) == ecOk
