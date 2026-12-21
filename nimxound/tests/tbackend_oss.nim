## OSS tests: pure helpers and failure paths only. The device path is
## unverified (no OSS hardware). Needs OSS4 headers: runs on FreeBSD or with
## `-d:withOss` and an OSS4 include path; skips otherwise.
when not (defined(freebsd) or defined(withOss)):
  echo "SKIP: OSS4 headers not selected"
else:
  import std/[assertions, os, strutils]
  import nimxound/[types, backend, engine, flux]
  import nimxound/backends/oss

  block node_id_fixing:
    doAssert fixNodeId("/dev/dsp0.p0") == "/dev/dsp0"
    doAssert fixNodeId("/dev/dsp0.vr0") == "/dev/dsp0"
    doAssert fixNodeId("/dev/dsp0") == "/dev/dsp0"
    doAssert fixNodeId("/dev/a.b/dsp0") == "/dev/a.b/dsp0"
    doAssert fixNodeId("dsp") == "dsp"

  block dev_path_whitelist:
    doAssert validDevPath("/dev/dsp")
    doAssert validDevPath("/dev/dsp0.p0")
    doAssert not validDevPath("/etc/passwd")
    doAssert not validDevPath("/dev/../etc/passwd")
    doAssert not validDevPath("/dev/dsp;x")
    doAssert not validDevPath("dev/dsp")
    doAssert not validDevPath("/dev/" & 'a'.repeat(100))

  block format_translation:
    doAssert translateFormat(bfIntegerSigned, 16) > 0
    doAssert translateFormat(bfFloat, 32) > 0
    doAssert translateFormat(bfFloat, 64) == -1
    doAssert translateFormat(bfNone, 16) == -1
    doAssert translateFormat(bfIntegerSigned, 12) == -1
    doAssert translateFormat(bfIntegerUnsigned, 24) == -1
    doAssert translateFormat(bfIntegerUnsigned, 16) > 0

  proc openFds(): int =
    when defined(linux):
      for _ in walkDir("/proc/self/fd"): inc result

  block failure_paths_leave_nothing_open:
    doAssert backendExists(bkOss)
    doAssert backendName(bkOss) == "OSS"
    let e = engineNew(bkOss)
    let f = fluxNew(e)
    var c = FluxConfig(direction: dirOut, bitFormat: bfIntegerSigned,
                       sampleBits: 16, sampleRate: 48000, channels: 2)
    let before = openFds()
    c.node = "/etc/passwd"
    doAssert fluxStart(f, c, FluxFeedback()) == ecGeneric # outside /dev
    c.node = "/dev/definitely_not_a_device"
    doAssert fluxStart(f, c, FluxFeedback()) == ecGeneric
    c.node = "/dev/null" # opens fine, then negotiation must fail and close
    doAssert fluxStart(f, c, FluxFeedback()) in {ecGeneric, ecNegotiate}
    doAssert fluxStop(f) == ecInit
    doAssert openFds() == before
    c.channels = 0
    doAssert fluxStart(f, c, FluxFeedback()) == ecNegotiate
    doAssert fluxFree(f) == ecOk
    doAssert engineFree(e) == ecOk

  block engine_without_mixer:
    if not fileExists("/dev/mixer"):
      let e = engineNew(bkOss)
      doAssert engineStart(e, EngineFeedback()) == ecConnect
      doAssert engineNodes(e).len == 0
      doAssert engineFree(e) == ecOk
