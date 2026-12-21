## The backend seam has two adapters (Dummy + a fake here), so dispatch is
## tested against a backend the core knows nothing about.
import std/assertions

import nimxound/[types, backend, engine, flux]

type
  FakeEngine = ref object of BeEngine
    name: string
  FakeFlux = ref object of BeFlux
    paused: bool

var calls: seq[string]

proc fakeImpl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "Fake",
    version: proc (): string = "9.9",
    init: proc (): ErrorCode = calls.add "init"; ecOk,
    deinit: proc (): ErrorCode = calls.add "deinit"; ecOk,
    engineNew: proc (): BeEngine = FakeEngine(name: "fe"),
    engineFree: proc (e: BeEngine): ErrorCode = calls.add "engineFree"; ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode = ecOk,
    engineStop: proc (e: BeEngine): ErrorCode = ecOk,
    engineNameGet: proc (e: BeEngine): string = FakeEngine(e).name,
    engineNameSet: proc (e: BeEngine, n: string): ErrorCode =
      FakeEngine(e).name = n; ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] =
      @[Node(id: "x", name: "X", direction: dirBoth)],
    fluxNew: proc (e: BeEngine): BeFlux = FakeFlux(),
    fluxFree: proc (f: BeFlux): ErrorCode = ecOk,
    fluxStart: proc (f: BeFlux, c: var FluxConfig, fb: FluxFeedback): ErrorCode =
      c.sampleRate = 44100 # backends may negotiate the config
      ecOk,
    fluxStop: proc (f: BeFlux): ErrorCode = ecOk,
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode =
      FakeFlux(f).paused = on; ecOk,
    fluxNameGet: proc (f: BeFlux): string = "",
    fluxNameSet: proc (f: BeFlux, n: string): ErrorCode = ecOk)

block register_and_dispatch:
  doAssert not backendExists(bkSndio)
  registerBackend(bkSndio, fakeImpl())
  doAssert backendExists(bkSndio)
  doAssert backendName(bkSndio) == "Fake"
  doAssert backendVersion(bkSndio) == "9.9"
  doAssert backendInit(bkSndio) == ecOk
  doAssert backendDeinit(bkSndio) == ecOk
  doAssert calls == @["init", "deinit"]
  let e = engineNew(bkSndio)
  doAssert engineName(e) == "fe"
  doAssert engineNodes(e).len == 1
  let f = fluxNew(e)
  var cfg = FluxConfig(direction: dirOut, sampleRate: 48000)
  doAssert fluxStart(f, cfg, FluxFeedback()) == ecOk
  doAssert cfg.sampleRate == 44100 # negotiated value visible to caller
  doAssert fluxPause(f, true) == ecOk
  doAssert fluxFree(f) == ecOk
  doAssert engineFree(e) == ecOk
  doAssert calls[^1] == "engineFree"

block nil_handles_fail_closed:
  doAssert engineFree(nil) == ecNull
  doAssert engineStart(nil, EngineFeedback()) == ecNull
  doAssert engineStop(nil) == ecNull
  doAssert engineName(nil) == ""
  doAssert engineNodes(nil).len == 0
  doAssert fluxNew(nil).isNil
  doAssert fluxFree(nil) == ecNull
  var cfg: FluxConfig
  doAssert fluxStart(nil, cfg, FluxFeedback()) == ecNull
  doAssert fluxStop(nil) == ecNull
  doAssert fluxPause(nil, true) == ecNull
