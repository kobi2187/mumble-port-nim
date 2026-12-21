## Backend vtable and registry (port of `src/Backend.{h,c}`).
##
## Upstream selects backends with compile-time `HAS_*` macros. Here a backend
## module registers itself at import time; a backend that was not imported is
## simply absent (`backendExists` is false), matching upstream's NULL impl.
## Registration is single-threaded start-up work; do it before spawning threads.

import ./types

type
  BeEngine* = ref object of RootObj
    ## Backend-private engine state. Backends subclass it.
  BeFlux* = ref object of RootObj
    ## Backend-private flux state. Backends subclass it.

  BackendImpl* = ref object
    name*: proc (): string
    version*: proc (): string
    init*: proc (): ErrorCode
    deinit*: proc (): ErrorCode
    engineNew*: proc (): BeEngine
    engineFree*: proc (e: BeEngine): ErrorCode
    engineStart*: proc (e: BeEngine, fb: EngineFeedback): ErrorCode
    engineStop*: proc (e: BeEngine): ErrorCode
    engineNameGet*: proc (e: BeEngine): string
    engineNameSet*: proc (e: BeEngine, name: string): ErrorCode
    engineNodesGet*: proc (e: BeEngine): seq[Node]
    fluxNew*: proc (e: BeEngine): BeFlux
    fluxFree*: proc (f: BeFlux): ErrorCode
    fluxStart*: proc (f: BeFlux, config: var FluxConfig,
                      fb: FluxFeedback): ErrorCode
    fluxStop*: proc (f: BeFlux): ErrorCode
    fluxPause*: proc (f: BeFlux, on: bool): ErrorCode
    fluxNameGet*: proc (f: BeFlux): string
    fluxNameSet*: proc (f: BeFlux, name: string): ErrorCode

var registry: array[Backend, BackendImpl]

proc registerBackend*(backend: Backend, impl: BackendImpl) =
  registry[backend] = impl

proc backendGetImpl*(backend: Backend): BackendImpl =
  ## `nil` when the backend is not available.
  registry[backend]

proc backendExists*(backend: Backend): bool =
  not registry[backend].isNil

proc backendName*(backend: Backend): string =
  ## Empty when the backend is not available.
  let impl = registry[backend]
  if impl.isNil: "" else: impl.name()

proc backendVersion*(backend: Backend): string =
  let impl = registry[backend]
  if impl.isNil: "" else: impl.version()

proc backendInit*(backend: Backend): ErrorCode =
  let impl = registry[backend]
  if impl.isNil: ecNull else: impl.init()

proc backendDeinit*(backend: Backend): ErrorCode =
  let impl = registry[backend]
  if impl.isNil: ecNull else: impl.deinit()
