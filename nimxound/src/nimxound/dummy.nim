## Deterministic in-memory backend (port extension; upstream has none).
##
## No threads and no device: tests drive a started flux explicitly with
## `pump`. Output buffers are zeroed before the callback; input buffers carry
## silence.

import ./[types, backend, flux]

const maxPumpSeconds = 10'u64
  ## `pump` refuses requests larger than this many seconds of audio, so a bad
  ## frame count cannot drive a huge allocation.

type
  DummyEngine = ref object of BeEngine
    name: string
    started: bool
    feedback: EngineFeedback
  DummyFlux = ref object of BeFlux
    name: string
    running, paused: bool
    config: FluxConfig
    feedback: FluxFeedback

let dummyNodes = [
  Node(id: "dummy-in", name: "Dummy input", direction: dirIn),
  Node(id: "dummy-out", name: "Dummy output", direction: dirOut)]

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "Dummy",
    version: proc (): string = "0.1.0",
    init: proc (): ErrorCode = ecOk,
    deinit: proc (): ErrorCode = ecOk,
    engineNew: proc (): BeEngine = DummyEngine(),
    engineFree: proc (e: BeEngine): ErrorCode = ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode =
      let d = DummyEngine(e)
      if not d.started:
        d.started = true
        d.feedback = fb
        if not fb.nodeAdded.isNil:
          for n in dummyNodes: fb.nodeAdded(n)
      ecOk,
    engineStop: proc (e: BeEngine): ErrorCode =
      let d = DummyEngine(e)
      if d.started:
        d.started = false
        if not d.feedback.nodeRemoved.isNil:
          for n in dummyNodes: d.feedback.nodeRemoved(n)
        d.feedback = EngineFeedback()
      ecOk,
    engineNameGet: proc (e: BeEngine): string = DummyEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      DummyEngine(e).name = name
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = @dummyNodes,
    fluxNew: proc (e: BeEngine): BeFlux = DummyFlux(),
    fluxFree: proc (f: BeFlux): ErrorCode = ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      let d = DummyFlux(f)
      if d.running: return ecInit
      let ec = validate(config)
      if ec != ecOk: return ec
      d.config = config
      d.feedback = fb
      d.running = true
      d.paused = false
      ecOk,
    fluxStop: proc (f: BeFlux): ErrorCode =
      let d = DummyFlux(f)
      if not d.running: return ecInit
      d.running = false
      d.paused = false
      ecOk,
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode =
      let d = DummyFlux(f)
      if not d.running: return ecInit
      d.paused = on
      ecOk,
    fluxNameGet: proc (f: BeFlux): string = DummyFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      DummyFlux(f).name = name
      ecOk)

registerBackend(bkDummy, impl())

proc pump*(f: Flux, frames: uint32): ErrorCode =
  ## Simulate the device asking for (output) or delivering (input) `frames`
  ## frames. `ecInit` if the flux is not a started dummy flux; `ecOk` without
  ## a callback while paused; `ecNegotiate` for an oversized request.
  if f.isNil or f.beData.isNil or not (f.beData of DummyFlux): return ecNull
  let d = DummyFlux(f.beData)
  if not d.running: return ecInit
  if d.paused: return ecOk
  if uint64(frames) > uint64(d.config.sampleRate) * maxPumpSeconds:
    return ecNegotiate
  var buf = newSeq[byte](int(frames) * frameSize(d.config))
  var data = FluxData(
    data: if buf.len > 0: addr buf[0] else: nil, frames: frames)
  if not d.feedback.process.isNil: d.feedback.process(data)
  ecOk
