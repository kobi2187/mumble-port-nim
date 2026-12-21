## Engine handle (port of `src/Engine.{h,c}`): dispatches to the backend.
##
## Hardening over upstream: every entry point checks for a nil or already
## freed handle and returns `ecNull` instead of dereferencing it.

import ./[types, backend]

type
  Engine* = ref object
    beImpl*: BackendImpl
    beData*: BeEngine ## nil once freed

proc live(e: Engine): bool = not e.isNil and not e.beData.isNil

proc engineNew*(backend: Backend): Engine =
  ## `nil` when the backend is unavailable or fails to create an engine.
  let impl = backendGetImpl(backend)
  if impl.isNil: return nil
  let data = impl.engineNew()
  if data.isNil: return nil
  Engine(beImpl: impl, beData: data)

proc engineFree*(e: Engine): ErrorCode =
  ## The handle is invalidated only when the backend reports success.
  if not e.live: return ecNull
  result = e.beImpl.engineFree(e.beData)
  if result == ecOk: e.beData = nil

proc engineStart*(e: Engine, feedback: EngineFeedback): ErrorCode =
  if not e.live: return ecNull
  e.beImpl.engineStart(e.beData, feedback)

proc engineStop*(e: Engine): ErrorCode =
  if not e.live: return ecNull
  e.beImpl.engineStop(e.beData)

proc engineName*(e: Engine): string =
  if not e.live: return ""
  e.beImpl.engineNameGet(e.beData)

proc engineNameSet*(e: Engine, name: string): ErrorCode =
  if not e.live: return ecNull
  e.beImpl.engineNameSet(e.beData, name)

proc engineNodes*(e: Engine): seq[Node] =
  ## Empty when the handle is invalid or no devices are found.
  if not e.live: return @[]
  e.beImpl.engineNodesGet(e.beData)
