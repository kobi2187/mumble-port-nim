## Flux handle (port of `src/Flux.{h,c}`): one audio stream on an engine.

import ./[types, backend, engine]

type
  Flux* = ref object
    beImpl*: BackendImpl
    beData*: BeFlux ## nil once freed
    engine: Engine

proc live(f: Flux): bool = not f.isNil and not f.beData.isNil

proc fluxNew*(e: Engine): Flux =
  ## `nil` when the engine handle is invalid or the backend fails.
  if e.isNil or e.beData.isNil: return nil
  let data = e.beImpl.fluxNew(e.beData)
  if data.isNil: return nil
  Flux(beImpl: e.beImpl, beData: data, engine: e)

proc fluxFree*(f: Flux): ErrorCode =
  if not f.live: return ecNull
  result = f.beImpl.fluxFree(f.beData)
  if result == ecOk: f.beData = nil

proc fluxEngine*(f: Flux): Engine =
  if f.isNil: nil else: f.engine

proc fluxStart*(f: Flux, config: var FluxConfig,
                feedback: FluxFeedback): ErrorCode =
  ## Backends may update `config` with the negotiated values.
  if not f.live: return ecNull
  f.beImpl.fluxStart(f.beData, config, feedback)

proc fluxStop*(f: Flux): ErrorCode =
  if not f.live: return ecNull
  f.beImpl.fluxStop(f.beData)

proc fluxPause*(f: Flux, on: bool): ErrorCode =
  if not f.live: return ecNull
  f.beImpl.fluxPause(f.beData, on)

proc fluxName*(f: Flux): string =
  if not f.live: return ""
  f.beImpl.fluxNameGet(f.beData)

proc fluxNameSet*(f: Flux, name: string): ErrorCode =
  if not f.live: return ecNull
  f.beImpl.fluxNameSet(f.beData, name)
