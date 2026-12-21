## PipeWire backend (port of `src/backends/PipeWire/*`), Linux.
##
## Binds `libpipewire-0.3.so.0` (fixed soname). PipeWire's format builder and
## its object methods exist only as inline C functions, so this module needs
## the PipeWire headers and `pkg-config` to compile and is opt-in
## (`-d:withPipeWire`); `nimxound.nim` imports it then. Importing registers
## `bkPipeWire`. The library must be at least 0.3.49 (see `minVersion`).
##
## Fixes over upstream:
## - the captured size was divided by a stride read from shared memory (zero
##   crashes) and neither size nor offset was limited to the buffer;
## - a callback-set `frames` larger than the buffer is clamped;
## - frame size came from `sampleBits / 8`, giving 3 bytes for 24-bit audio
##   while `S24_32` is 4;
## - a buffer without data was dequeued and never given back;
## - playback filled whole buffers instead of the amount PipeWire asked for,
##   which adds latency;
## - nodes were only listed when a `nodeAdded` callback was set, `engineNodes`
##   contained empty entries, and `nodeRemoved` fired for unannounced nodes;
## - restarting a stream kept the first `process` handler, so a flux could not
##   change direction: each start creates a new stream;
## - `fluxStart` ignored connection errors; it now waits (bounded) for the
##   stream to be accepted;
## - an unknown `config.node` is refused with `ecConnect`. PipeWire would
##   silently use the default device, which could be another microphone.
##
## Deviation: only audio devices are listed (`media.class` "Audio/..."), not
## the streams of other programs, video nodes or MIDI bridges.
##
## Threading: `process` runs on PipeWire's realtime thread, so it must not
## block. All other callbacks run on the thread loop with its lock held; API
## calls take the same lock, which also guards `nodes`.

import std/[atomics, os, strutils, tables, algorithm]
import ../[types, backend]
import ./optlib

{.passC: staticExec("pkg-config --cflags libpipewire-0.3").}

const
  libPipeWire = "libpipewire-0.3.so.0"
  hPw = "<pipewire/pipewire.h>"
  hRaw = "<spa/param/audio/raw-utils.h>"
  connectTimeoutMs = 5_000
  streamTimeoutMs = 3_000
  minVersion = [0, 3, 49] ## first with `pw_buffer.requested`
  nodeInterface = "PipeWire:Interface:Node"

type
  SpaHook {.importc: "struct spa_hook", header: hPw.} = object
  SpaDictItem {.importc: "struct spa_dict_item", header: hPw.} = object
    key, value: cstring
  SpaDict {.importc: "struct spa_dict", header: hPw.} = object
    n_items: uint32
    items: ptr SpaDictItem
  SpaPodBuilder {.importc: "struct spa_pod_builder", header: hRaw.} = object
  SpaAudioInfoRaw {.importc: "struct spa_audio_info_raw", header: hRaw.} = object
    format: cint
    flags, rate, channels: uint32
    position: array[channelNum, uint32]
  SpaChunk {.importc: "struct spa_chunk", header: hPw.} = object
    offset, size: uint32
    stride: int32
  SpaData {.importc: "struct spa_data", header: hPw.} = object
    maxsize: uint32
    data: pointer
    chunk: ptr SpaChunk
  SpaBuffer {.importc: "struct spa_buffer", header: hPw.} = object
    n_datas: uint32
    datas: ptr SpaData
  PwBuffer {.importc: "struct pw_buffer", header: hPw.} = object
    buffer: ptr SpaBuffer
    requested: uint64
  PwNodeInfo {.importc: "struct pw_node_info", header: hPw.} = object
    id, n_input_ports, n_output_ports: uint32
    props: ptr SpaDict

  # The function pointer fields are declared as `pointer`: Nim's proc types
  # lack C's `const` and would not match.
  PwCoreEvents {.importc: "struct pw_core_events", header: hPw.} = object
    version: uint32
    done, error: pointer
  PwRegistryEvents {.importc: "struct pw_registry_events", header: hPw.} = object
    version: uint32
    global, global_remove: pointer
  PwNodeEvents {.importc: "struct pw_node_events", header: hPw.} = object
    version: uint32
    info: pointer
  PwStreamEvents {.importc: "struct pw_stream_events", header: hPw.} = object
    version: uint32
    state_changed, process: pointer

optionalLib libPipeWire:
  proc pw_get_library_version(): cstring
  proc pw_init(argc, argv: pointer)
  proc pw_context_new(loop, props: pointer, userData: csize_t): pointer
  proc pw_context_destroy(c: pointer)
  proc pw_context_connect(c, props: pointer, userData: csize_t): pointer
  proc pw_context_update_properties(c: pointer, d: ptr SpaDict): cint
  proc pw_core_disconnect(c: pointer): cint
  proc pw_core_update_properties(c: pointer, d: ptr SpaDict): cint
  proc pw_proxy_destroy(p: pointer)
  proc pw_proxy_add_object_listener(p: pointer, h: ptr SpaHook, events, data: pointer)
  proc pw_stream_new(core: pointer, name: cstring, props: pointer): pointer
  proc pw_stream_destroy(s: pointer)
  proc pw_stream_connect(s: pointer, direction: cint, target: uint32, flags: cint,
                         params: ptr pointer, n: uint32): cint
  proc pw_stream_set_active(s: pointer, active: bool): cint
  proc pw_stream_dequeue_buffer(s: pointer): ptr PwBuffer
  proc pw_stream_queue_buffer(s: pointer, b: ptr PwBuffer): cint
  proc pw_stream_update_properties(s: pointer, d: ptr SpaDict): cint
  proc pw_stream_add_listener(s: pointer, h: ptr SpaHook, events, data: pointer)
  proc pw_thread_loop_new(name: cstring, props: pointer): pointer
  proc pw_thread_loop_destroy(l: pointer)
  proc pw_thread_loop_lock(l: pointer)
  proc pw_thread_loop_unlock(l: pointer)
  proc pw_thread_loop_start(l: pointer): cint
  proc pw_thread_loop_stop(l: pointer)
  proc pw_thread_loop_get_loop(l: pointer): pointer

# Inline functions and macros of the headers.
{.push importc, header: hPw.}
proc spa_hook_remove(h: ptr SpaHook)
proc spa_dict_lookup(d: ptr SpaDict, key: cstring): cstring
proc pw_core_get_registry(core: pointer, version: uint32, userData: csize_t): pointer
proc pw_core_add_listener(core: pointer, h: ptr SpaHook, events, data: pointer): cint
proc pw_core_sync(core: pointer, id: uint32, seq: cint): cint
proc pw_registry_add_listener(r: pointer, h: ptr SpaHook, events, data: pointer): cint
proc pw_registry_bind(r: pointer, id: uint32, ty: cstring, version: uint32,
                      userData: csize_t): pointer
let PW_VERSION_CORE_EVENTS, PW_VERSION_REGISTRY_EVENTS: uint32
let PW_VERSION_NODE_EVENTS, PW_VERSION_STREAM_EVENTS: uint32
let PW_VERSION_REGISTRY, PW_VERSION_NODE, PW_ID_CORE, PW_ID_ANY: uint32
let PW_DIRECTION_INPUT, PW_DIRECTION_OUTPUT: cint
let PW_STREAM_FLAG_AUTOCONNECT, PW_STREAM_FLAG_MAP_BUFFERS: cint
let PW_STREAM_FLAG_RT_PROCESS: cint
let PW_STREAM_STATE_ERROR, PW_STREAM_STATE_UNCONNECTED: cint
let PW_STREAM_STATE_PAUSED: cint
{.pop.}

{.push importc, header: hRaw.}
proc spa_pod_builder_init(b: ptr SpaPodBuilder, data: pointer, size: uint32)
proc spa_format_audio_raw_build(b: ptr SpaPodBuilder, id: uint32,
                                info: ptr SpaAudioInfoRaw): pointer
let SPA_PARAM_EnumFormat, SPA_AUDIO_FLAG_UNPOSITIONED: uint32
let SPA_AUDIO_FORMAT_UNKNOWN, SPA_AUDIO_FORMAT_S8, SPA_AUDIO_FORMAT_U8: cint
let SPA_AUDIO_FORMAT_S16, SPA_AUDIO_FORMAT_U16: cint
let SPA_AUDIO_FORMAT_S24_32, SPA_AUDIO_FORMAT_U24_32: cint
let SPA_AUDIO_FORMAT_S32, SPA_AUDIO_FORMAT_U32: cint
let SPA_AUDIO_FORMAT_F32, SPA_AUDIO_FORMAT_F64: cint
{.pop.}

type
  Progress = enum pgWaiting, pgReady, pgFailed

  PwNode = ref object
    ## Bound registry object. PipeWire keeps a pointer to `hook`, so it lives
    ## on the heap until the proxy is destroyed.
    proxy: pointer
    hook: SpaHook
    info: Node
    isSink: bool
    announced: bool

  PipeWireEngine = ref object of BeEngine
    name: string
    loop, context, core, registry: pointer
    coreHook, registryHook: SpaHook
    nodes: Table[uint32, PwNode] # guarded by the loop lock
    feedback: EngineFeedback
    progress: Atomic[Progress]
    syncs: int # completed round trips
    fluxes: seq[PipeWireFlux] # started fluxes; API thread only

  PipeWireFlux = ref object of BeFlux
    engine: PipeWireEngine
    name: string
    stream: pointer
    hook: SpaHook
    frameBytes: int
    fb: FluxFeedback
    progress: Atomic[Progress]

template locked(e: PipeWireEngine, body: untyped) =
  pw_thread_loop_lock(e.loop)
  try: body
  finally: pw_thread_loop_unlock(e.loop)

proc isRecent(version: string): bool =
  let parts = version.split('.')
  if parts.len < 3: return false
  var v: array[3, int]
  for i in 0 .. 2:
    try: v[i] = parseInt(parts[i])
    except ValueError: return false
  for i in 0 .. 2:
    if v[i] != minVersion[i]: return v[i] > minVersion[i]
  true

var isInitialized: bool

proc status(): ErrorCode =
  result = libStatus()
  if result != ecOk: return
  if not isRecent($pw_get_library_version()): return ecLibrary
  if not isInitialized:
    pw_init(nil, nil) # never undone: engines may be alive
    isInitialized = true

proc setProperty(target: pointer, key, value: string,
                 update: proc (t: pointer, d: ptr SpaDict): cint {.cdecl, gcsafe, raises: [].}) =
  var item = SpaDictItem(key: cstring(key), value: cstring(value))
  var dict = SpaDict(n_items: 1, items: addr item)
  discard update(target, addr dict) # returns the number of changed entries

proc waitWhileWaiting(p: var Atomic[Progress], timeoutMs: int): bool =
  var waited = 0
  while p.load == pgWaiting and waited < timeoutMs:
    sleep(5)
    waited += 5
  p.load == pgReady

# ---- engine callbacks (thread loop, lock held) ------------------------------

func toDirection(inputPorts, outputPorts: uint32): Direction =
  ## A node that accepts audio is something to play to.
  if inputPorts > 0 and outputPorts > 0: dirBoth
  elif inputPorts > 0: dirOut
  elif outputPorts > 0: dirIn
  else: dirNone

proc onNodeInfo(data: pointer, info: ptr PwNodeInfo) {.cdecl.} =
  setupForeignThreadGc()
  let e {.cursor.} = cast[PipeWireEngine](data)
  let n = e.nodes.getOrDefault(info.id)
  if n.isNil or n.announced or info.props.isNil: return
  let class = $spa_dict_lookup(info.props, "media.class")
  let id = $spa_dict_lookup(info.props, "node.name")
  let direction = toDirection(info.n_input_ports, info.n_output_ports)
  # Ports often appear in a later update.
  if not class.startsWith("Audio/") or id.len == 0 or direction == dirNone: return
  n.isSink = class.startsWith("Audio/Sink")
  n.info = Node(id: id, direction: direction,
                name: $spa_dict_lookup(info.props, "node.description"))
  n.announced = true
  if not e.feedback.nodeAdded.isNil: e.feedback.nodeAdded(n.info)

var nodeEvents: PwNodeEvents

proc destroy(n: PwNode) =
  spa_hook_remove(addr n.hook)
  pw_proxy_destroy(n.proxy)

proc onGlobal(data: pointer, id, permissions: uint32, ty: cstring,
              version: uint32, props: ptr SpaDict) {.cdecl.} =
  setupForeignThreadGc()
  let e {.cursor.} = cast[PipeWireEngine](data)
  if ty != nodeInterface.cstring or id in e.nodes: return
  let proxy = pw_registry_bind(e.registry, id, nodeInterface, PW_VERSION_NODE, 0)
  if proxy.isNil: return
  let n = PwNode(proxy: proxy)
  e.nodes[id] = n
  pw_proxy_add_object_listener(proxy, addr n.hook, addr nodeEvents, data)

proc onGlobalRemove(data: pointer, id: uint32) {.cdecl.} =
  setupForeignThreadGc()
  let e {.cursor.} = cast[PipeWireEngine](data)
  var n: PwNode
  if not e.nodes.pop(id, n): return
  n.destroy()
  if n.announced and not e.feedback.nodeRemoved.isNil:
    e.feedback.nodeRemoved(n.info)

proc onCoreDone(data: pointer, id: uint32, seq: cint) {.cdecl.} =
  ## The first round trip delivers the list of objects and sends our binds, the
  ## second one delivers the details of the bound nodes.
  setupForeignThreadGc()
  let e {.cursor.} = cast[PipeWireEngine](data)
  if id != PW_ID_CORE: return
  inc e.syncs
  if e.syncs == 1: discard pw_core_sync(e.core, PW_ID_CORE, 0)
  elif e.progress.load == pgWaiting: e.progress.store(pgReady)

proc onCoreError(data: pointer, id: uint32, seq, res: cint,
                 message: cstring) {.cdecl.} =
  ## Errors on other objects (a node that vanished during bind) are harmless;
  ## one on the core means the connection is gone.
  setupForeignThreadGc()
  let e {.cursor.} = cast[PipeWireEngine](data)
  if id == PW_ID_CORE: e.progress.store(pgFailed)

var coreEvents: PwCoreEvents
var registryEvents: PwRegistryEvents

# ---- engine API -------------------------------------------------------------

proc fluxStop(f: PipeWireFlux): ErrorCode

proc engineStop(e: PipeWireEngine) =
  if e.loop.isNil: return
  let live = e.fluxes # fluxStop edits e.fluxes: iterate a copy
  for f in live: discard fluxStop(f)
  e.locked:
    for n in e.nodes.values: n.destroy()
    e.nodes.clear()
    if not e.registry.isNil:
      spa_hook_remove(addr e.registryHook)
      pw_proxy_destroy(e.registry)
      e.registry = nil
    if not e.core.isNil:
      spa_hook_remove(addr e.coreHook)
      discard pw_core_disconnect(e.core)
      e.core = nil
  pw_thread_loop_stop(e.loop)
  if not e.context.isNil:
    pw_context_destroy(e.context)
    e.context = nil
  pw_thread_loop_destroy(e.loop)
  e.loop = nil

proc connect(e: PipeWireEngine): ErrorCode =
  e.context = pw_context_new(pw_thread_loop_get_loop(e.loop), nil, 0)
  if e.context.isNil: return ecGeneric
  if e.name.len > 0:
    setProperty(e.context, "application.name", e.name, pw_context_update_properties)
  e.core = pw_context_connect(e.context, nil, 0)
  if e.core.isNil: return ecConnect
  zeroMem(addr e.coreHook, sizeof(SpaHook))
  discard pw_core_add_listener(e.core, addr e.coreHook, addr coreEvents, cast[pointer](e))
  e.registry = pw_core_get_registry(e.core, PW_VERSION_REGISTRY, 0)
  if e.registry.isNil: return ecGeneric
  zeroMem(addr e.registryHook, sizeof(SpaHook))
  discard pw_registry_add_listener(e.registry, addr e.registryHook,
                                   addr registryEvents, cast[pointer](e))
  discard pw_core_sync(e.core, PW_ID_CORE, 0)
  if pw_thread_loop_start(e.loop) < 0: return ecGeneric
  # Wait for the first enumeration, so `engineNodes` is complete on return.
  if not e.progress.waitWhileWaiting(connectTimeoutMs): return ecConnect
  ecOk

proc engineStart(e: PipeWireEngine, fb: EngineFeedback): ErrorCode =
  if not e.loop.isNil: return ecInit
  e.loop = pw_thread_loop_new("nimxound", nil)
  if e.loop.isNil: return ecGeneric
  e.feedback = fb
  e.progress.store(pgWaiting)
  e.syncs = 0
  result = connect(e)
  if result != ecOk: engineStop(e)

proc engineNameSet(e: PipeWireEngine, name: string): ErrorCode =
  e.name = name
  if not e.loop.isNil:
    e.locked:
      setProperty(e.context, "application.name", name, pw_context_update_properties)
      setProperty(e.core, "application.name", name, pw_core_update_properties)
  ecOk

proc listNodes(e: PipeWireEngine): seq[Node] =
  if e.loop.isNil: return
  e.locked:
    for n in e.nodes.values:
      if n.announced: result.add n.info
  result.sort(proc (a, b: Node): int = cmp(a.id, b.id))

# ---- flux -------------------------------------------------------------------

proc translateFormat(f: BitFormat, bits: uint8): cint =
  case f
  of bfIntegerSigned:
    case bits
    of 8: SPA_AUDIO_FORMAT_S8
    of 16: SPA_AUDIO_FORMAT_S16
    of 24: SPA_AUDIO_FORMAT_S24_32
    of 32: SPA_AUDIO_FORMAT_S32
    else: SPA_AUDIO_FORMAT_UNKNOWN
  of bfIntegerUnsigned:
    case bits
    of 8: SPA_AUDIO_FORMAT_U8
    of 16: SPA_AUDIO_FORMAT_U16
    of 24: SPA_AUDIO_FORMAT_U24_32
    of 32: SPA_AUDIO_FORMAT_U32
    else: SPA_AUDIO_FORMAT_UNKNOWN
  of bfFloat:
    case bits
    of 32: SPA_AUDIO_FORMAT_F32
    of 64: SPA_AUDIO_FORMAT_F64
    else: SPA_AUDIO_FORMAT_UNKNOWN
  of bfNone: SPA_AUDIO_FORMAT_UNKNOWN

proc toInfo(c: FluxConfig): SpaAudioInfoRaw =
  result.format = translateFormat(c.bitFormat, c.sampleBits)
  result.rate = c.sampleRate
  result.channels = c.channels
  var isPositioned = false
  for i in 0 ..< int(c.channels):
    # `Channel` has the numbering of `enum spa_audio_channel`.
    result.position[i] = uint32(ord(c.position[i]))
    if c.position[i] != chUnknown: isPositioned = true
  if isPositioned: return
  case c.channels
  of 1: result.position[0] = uint32(ord(chMono))
  of 2:
    result.position[0] = uint32(ord(chFrontLeft))
    result.position[1] = uint32(ord(chFrontRight))
  else: result.flags = SPA_AUDIO_FLAG_UNPOSITIONED

func captureRange*(offset, size, maxsize: uint32, frameBytes: int): tuple[start, frames: int] =
  ## Part of a buffer that holds captured audio. `offset` and `size` come from
  ## memory shared with another process and can have any value.
  if maxsize == 0 or frameBytes <= 0: return (0, 0)
  let start = int(offset mod maxsize)
  (start, min(int(size), int(maxsize) - start) div frameBytes)

proc onCapture(data: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let f {.cursor.} = cast[PipeWireFlux](data)
  let b = pw_stream_dequeue_buffer(f.stream)
  if b.isNil: return
  if b.buffer.n_datas > 0 and not b.buffer.datas.data.isNil:
    let d = b.buffer.datas
    let (start, frames) = captureRange(d.chunk.offset, d.chunk.size, d.maxsize, f.frameBytes)
    if frames > 0 and not f.fb.process.isNil:
      var fd = FluxData(data: cast[pointer](cast[uint](d.data) + uint(start)),
                        frames: uint32(frames))
      f.fb.process(fd)
  discard pw_stream_queue_buffer(f.stream, b)

proc onPlayback(data: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let f {.cursor.} = cast[PipeWireFlux](data)
  let b = pw_stream_dequeue_buffer(f.stream)
  if b.isNil: return
  if b.buffer.n_datas > 0 and not b.buffer.datas.data.isNil:
    let d = b.buffer.datas
    var frames = int(d.maxsize) div f.frameBytes
    if b.requested > 0 and b.requested < uint64(frames): frames = int(b.requested)
    var fd = FluxData(data: d.data, frames: uint32(frames))
    if f.fb.process.isNil: fd.frames = 0
    else: f.fb.process(fd)
    if fd.frames == 0 or fd.data.isNil:
      # Queueing 0 bytes is an underrun and calls us again at once.
      zeroMem(d.data, frames * f.frameBytes)
    else:
      frames = min(int(fd.frames), frames) # never beyond the buffer
    d.chunk.offset = 0
    d.chunk.stride = int32(f.frameBytes)
    d.chunk.size = uint32(frames * f.frameBytes)
  discard pw_stream_queue_buffer(f.stream, b)

proc onStreamState(data: pointer, old, state: cint, error: cstring) {.cdecl.} =
  setupForeignThreadGc()
  let f {.cursor.} = cast[PipeWireFlux](data)
  if state == PW_STREAM_STATE_ERROR or state == PW_STREAM_STATE_UNCONNECTED:
    f.progress.store(pgFailed)
  elif state >= PW_STREAM_STATE_PAUSED and f.progress.load == pgWaiting:
    f.progress.store(pgReady)

var captureEvents, playbackEvents: PwStreamEvents

proc fluxStop(f: PipeWireFlux): ErrorCode =
  if f.stream.isNil: return ecInit
  let e = f.engine
  e.locked:
    spa_hook_remove(addr f.hook)
    pw_stream_destroy(f.stream) # waits for a running `process`
    f.stream = nil
  let i = e.fluxes.find(f)
  if i >= 0: e.fluxes.delete(i)
  GC_unref(f)
  ecOk

proc findNode(e: PipeWireEngine, id: string, wanted: Direction): PwNode =
  for n in e.nodes.values:
    if n.announced and n.info.id == id and n.info.direction in {wanted, dirBoth}:
      return n

proc openStream(f: PipeWireFlux, config: FluxConfig): ErrorCode =
  ## Needs the loop lock.
  let e = f.engine
  let isCapture = config.direction == dirIn
  var isMonitor = false
  if config.node != defaultNode:
    let n = e.findNode(config.node, config.direction)
    if n.isNil: return ecConnect
    isMonitor = isCapture and n.isSink
  f.stream = pw_stream_new(e.core, cstring(f.name), nil)
  if f.stream.isNil: return ecGeneric
  e.fluxes.add f
  GC_ref(f) # PipeWire holds `f` as callback data until fluxStop
  proc put(key, value: string) =
    setProperty(f.stream, key, value, pw_stream_update_properties)
  put("media.type", "Audio")
  put("media.category", if isCapture: "Capture" else: "Playback")
  if f.name.len > 0: put("node.name", f.name)
  if config.node != defaultNode: put("target.object", config.node)
  if isMonitor: put("stream.capture.sink", "true") # record what the sink plays
  zeroMem(addr f.hook, sizeof(SpaHook))
  let events = if isCapture: addr captureEvents else: addr playbackEvents
  pw_stream_add_listener(f.stream, addr f.hook, events, cast[pointer](f))
  var info = toInfo(config)
  var buffer {.align: 8.}: array[1024, byte]
  var builder: SpaPodBuilder
  spa_pod_builder_init(addr builder, addr buffer, uint32(sizeof(buffer)))
  var format = spa_format_audio_raw_build(addr builder, SPA_PARAM_EnumFormat, addr info)
  if format.isNil: return ecNegotiate
  let direction = if isCapture: PW_DIRECTION_INPUT else: PW_DIRECTION_OUTPUT
  let flags = PW_STREAM_FLAG_AUTOCONNECT or PW_STREAM_FLAG_MAP_BUFFERS or
              PW_STREAM_FLAG_RT_PROCESS
  if pw_stream_connect(f.stream, direction, PW_ID_ANY, flags, addr format, 1) < 0:
    return ecConnect
  ecOk

proc fluxStart(f: PipeWireFlux, config: var FluxConfig, fb: FluxFeedback): ErrorCode =
  if not f.stream.isNil: return ecInit
  let e = f.engine
  if e.loop.isNil: return ecInit # engine not started
  if e.progress.load != pgReady: return ecConnect # connection lost
  result = validate(config)
  if result != ecOk: return
  if translateFormat(config.bitFormat, config.sampleBits) == SPA_AUDIO_FORMAT_UNKNOWN:
    return ecNegotiate
  f.frameBytes = frameSize(config)
  f.fb = fb
  f.progress.store(pgWaiting)
  e.locked: result = openStream(f, config)
  if result == ecOk and not f.progress.waitWhileWaiting(streamTimeoutMs):
    result = ecConnect
  if result != ecOk: discard fluxStop(f)

proc fluxPause(f: PipeWireFlux, on: bool): ErrorCode =
  if f.stream.isNil: return ecInit
  f.engine.locked:
    result = if pw_stream_set_active(f.stream, not on) < 0: ecGeneric else: ecOk

proc fluxNameSet(f: PipeWireFlux, name: string): ErrorCode =
  f.name = name
  if not f.stream.isNil:
    f.engine.locked:
      setProperty(f.stream, "node.name", name, pw_stream_update_properties)
  ecOk

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "PipeWire",
    version: proc (): string =
      if libStatus() == ecOk: $pw_get_library_version() else: "",
    init: status,
    deinit: proc (): ErrorCode = ecOk, # never unloaded: engines may be alive
    engineNew: proc (): BeEngine =
      if status() == ecOk: PipeWireEngine() else: nil,
    engineFree: proc (e: BeEngine): ErrorCode =
      engineStop(PipeWireEngine(e))
      ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode =
      engineStart(PipeWireEngine(e), fb),
    engineStop: proc (e: BeEngine): ErrorCode =
      engineStop(PipeWireEngine(e))
      ecOk,
    engineNameGet: proc (e: BeEngine): string = PipeWireEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      engineNameSet(PipeWireEngine(e), name),
    engineNodesGet: proc (e: BeEngine): seq[Node] = listNodes(PipeWireEngine(e)),
    fluxNew: proc (e: BeEngine): BeFlux = PipeWireFlux(engine: PipeWireEngine(e)),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(PipeWireFlux(f))
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(PipeWireFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(PipeWireFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode = fluxPause(PipeWireFlux(f), on),
    fluxNameGet: proc (f: BeFlux): string = PipeWireFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      fluxNameSet(PipeWireFlux(f), name))

coreEvents.version = PW_VERSION_CORE_EVENTS
coreEvents.done = cast[pointer](onCoreDone)
coreEvents.error = cast[pointer](onCoreError)
registryEvents.version = PW_VERSION_REGISTRY_EVENTS
registryEvents.global = cast[pointer](onGlobal)
registryEvents.global_remove = cast[pointer](onGlobalRemove)
nodeEvents.version = PW_VERSION_NODE_EVENTS
nodeEvents.info = cast[pointer](onNodeInfo)
for events in [addr captureEvents, addr playbackEvents]:
  events.version = PW_VERSION_STREAM_EVENTS
  events.state_changed = cast[pointer](onStreamState)
captureEvents.process = cast[pointer](onCapture)
playbackEvents.process = cast[pointer](onPlayback)

registerBackend(bkPipeWire, impl())
