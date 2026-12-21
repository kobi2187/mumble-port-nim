## PulseAudio backend (port of `src/backends/PulseAudio/*`), Linux.
##
## Binds `libpulse.so.0` (fixed soname). Structs and constants are imported
## from `<pulse/pulseaudio.h>`, so this module needs the Pulse headers to
## compile and is opt-in (`-d:withPulse`); `nimxound.nim` imports it then.
## Importing registers `bkPulseAudio`.
##
## Fixes over upstream (each covered by a test where a server is present):
## - frame size came from `sampleBits / 8`, giving 3 bytes for 24-bit audio
##   while `S24_32NE` is 4: the reported frame count was too large and invited
##   a write past the buffer. `frameSize` (power-of-two container) is used;
## - a callback-set `frames` larger than the buffer is clamped;
## - sink and source indices share one namespace upstream (a source could
##   replace a sink with the same index); keys here carry the facility;
## - `engineStart` reported success even when the context FAILED, and could
##   wait forever; it now waits at most `connectTimeoutMs` and returns
##   `ecConnect`;
## - a stream rejected by the server is reported by `fluxStart` (bounded wait
##   for READY) instead of silently never calling back;
## - stream callbacks are cleared before unref, and `pause`/`nameSet` on a
##   stopped flux return `ecInit` instead of dereferencing null;
## - node ids/names are copied out of server-owned memory.
##
## Locking: every libpulse call from the API side holds the threaded-mainloop
## lock; callbacks already run under it, then take `eng.lock`. API code never
## calls libpulse while holding `eng.lock`, so lock order is always
## mainloop -> eng.lock.

import std/[atomics, locks, os, tables, algorithm, dynlib]
import ../[types, backend]

const
  libPulse = "libpulse.so.0"
  hdr = "<pulse/pulseaudio.h>"
  connectTimeoutMs = 10_000
  streamTimeoutMs = 3_000
  maxChannels = 32 # PA_CHANNELS_MAX

type
  PaSampleSpec {.importc: "pa_sample_spec", header: hdr.} = object
    format: cint
    rate: uint32
    channels: uint8
  PaChannelMap {.importc: "pa_channel_map", header: hdr.} = object
    channels: uint8
    map: array[maxChannels, cint]
  PaBufferAttr {.importc: "pa_buffer_attr", header: hdr.} = object
    maxlength, tlength, prebuf, minreq, fragsize: uint32
  PaServerInfo {.importc: "pa_server_info", header: hdr.} = object
    default_sink_name, default_source_name: cstring
  PaSinkInfo {.importc: "pa_sink_info", header: hdr.} = object
    name, description, monitor_source_name: cstring
    index: uint32
  PaSourceInfo {.importc: "pa_source_info", header: hdr.} = object
    name, description: cstring
    index, monitor_of_sink: uint32

  CtxCb = proc (c, ud: pointer) {.cdecl.}
  SubCb = proc (c: pointer, t: cint, idx: uint32, ud: pointer) {.cdecl.}
  ServerCb = proc (c: pointer, i: ptr PaServerInfo, ud: pointer) {.cdecl.}
  SinkCb = proc (c: pointer, i: ptr PaSinkInfo, eol: cint, ud: pointer) {.cdecl.}
  SourceCb = proc (c: pointer, i: ptr PaSourceInfo, eol: cint, ud: pointer) {.cdecl.}
  ReqCb = proc (s: pointer, n: csize_t, ud: pointer) {.cdecl.}
  StreamStateCb = proc (s, ud: pointer) {.cdecl.}

{.push cdecl, dynlib: libPulse, importc.}
proc pa_get_library_version(): cstring
proc pa_operation_unref(o: pointer)
proc pa_context_new_with_proplist(api: pointer, name: cstring, p: pointer): pointer
proc pa_context_unref(c: pointer)
proc pa_context_connect(c: pointer, server: cstring, flags: cint, api: pointer): cint
proc pa_context_disconnect(c: pointer)
proc pa_context_subscribe(c: pointer, mask: cint, cb, ud: pointer): pointer
proc pa_context_get_state(c: pointer): cint
proc pa_context_get_server_info(c: pointer, cb: ServerCb, ud: pointer): pointer
proc pa_context_get_sink_info_by_index(c: pointer, idx: uint32, cb: SinkCb, ud: pointer): pointer
proc pa_context_get_source_info_by_index(c: pointer, idx: uint32, cb: SourceCb, ud: pointer): pointer
proc pa_context_get_sink_info_list(c: pointer, cb: SinkCb, ud: pointer): pointer
proc pa_context_get_source_info_list(c: pointer, cb: SourceCb, ud: pointer): pointer
proc pa_context_set_name(c: pointer, name: cstring, cb, ud: pointer): pointer
proc pa_context_set_state_callback(c: pointer, cb: CtxCb, ud: pointer)
proc pa_context_set_subscribe_callback(c: pointer, cb: SubCb, ud: pointer)
proc pa_proplist_new(): pointer
proc pa_proplist_free(p: pointer)
proc pa_proplist_sets(p: pointer, key, value: cstring): cint
proc pa_stream_new(c: pointer, name: cstring, ss: ptr PaSampleSpec, map: ptr PaChannelMap): pointer
proc pa_stream_unref(s: pointer)
proc pa_stream_connect_playback(s: pointer, dev: cstring, attr: ptr PaBufferAttr, flags: cint, vol, sync: pointer): cint
proc pa_stream_connect_record(s: pointer, dev: cstring, attr: ptr PaBufferAttr, flags: cint): cint
proc pa_stream_disconnect(s: pointer): cint
proc pa_stream_get_state(s: pointer): cint
proc pa_stream_cork(s: pointer, b: cint, cb, ud: pointer): pointer
proc pa_stream_peek(s: pointer, data: ptr pointer, n: ptr csize_t): cint
proc pa_stream_begin_write(s: pointer, data: ptr pointer, n: ptr csize_t): cint
proc pa_stream_cancel_write(s: pointer): cint
proc pa_stream_write(s: pointer, data: pointer, n: csize_t, freeCb: pointer, offset: int64, seek: cint): cint
proc pa_stream_drop(s: pointer): cint
proc pa_stream_set_name(s: pointer, name: cstring, cb, ud: pointer): pointer
proc pa_stream_set_read_callback(s: pointer, cb: ReqCb, ud: pointer)
proc pa_stream_set_write_callback(s: pointer, cb: ReqCb, ud: pointer)
proc pa_stream_set_state_callback(s: pointer, cb: StreamStateCb, ud: pointer)
proc pa_threaded_mainloop_new(): pointer
proc pa_threaded_mainloop_free(m: pointer)
proc pa_threaded_mainloop_lock(m: pointer)
proc pa_threaded_mainloop_unlock(m: pointer)
proc pa_threaded_mainloop_start(m: pointer): cint
proc pa_threaded_mainloop_stop(m: pointer)
proc pa_threaded_mainloop_get_api(m: pointer): pointer
{.pop.}

{.push importc, header: hdr.}
let PA_CONTEXT_READY, PA_CONTEXT_FAILED, PA_CONTEXT_TERMINATED: cint
let PA_CONTEXT_NOAUTOSPAWN: cint
let PA_STREAM_READY, PA_STREAM_FAILED, PA_STREAM_TERMINATED: cint
let PA_STREAM_NOFLAGS: cint
let PA_SEEK_RELATIVE: cint
let PA_SUBSCRIPTION_MASK_SINK, PA_SUBSCRIPTION_MASK_SOURCE: cint
let PA_SUBSCRIPTION_EVENT_TYPE_MASK, PA_SUBSCRIPTION_EVENT_FACILITY_MASK: cint
let PA_SUBSCRIPTION_EVENT_NEW, PA_SUBSCRIPTION_EVENT_REMOVE: cint
let PA_SUBSCRIPTION_EVENT_SINK, PA_SUBSCRIPTION_EVENT_SOURCE: cint
let PA_INVALID_INDEX: uint32
let PA_SAMPLE_S16NE, PA_SAMPLE_S24_32NE, PA_SAMPLE_S32NE, PA_SAMPLE_U8: cint
let PA_SAMPLE_FLOAT32: cint
{.pop.}

type
  PulseEngine = ref object of BeEngine
    name: string
    loop, ctx: pointer
    lock: Lock
    nodes: Table[uint64, Node] # key: facility<<32 | index
    monitors: Table[string, string] # sink name -> its monitor source name
    defaultIn, defaultOut: string
    feedback: EngineFeedback
    state: Atomic[int] # 0 connecting, 1 ready, 2 failed
    initDone: Atomic[int] # initial server/sink/source replies received (3)
    fluxes: seq[PulseFlux] # live fluxes; API-thread only

  PulseFlux = ref object of BeFlux
    engine: PulseEngine
    name: string
    stream: pointer
    frameBytes: int
    fb: FluxFeedback
    state: Atomic[int] # 0 connecting, 1 ready, 2 failed

var libChecked, libOk: bool

proc available(): bool =
  if not libChecked:
    libOk = not loadLib(libPulse).isNil
    libChecked = true
  libOk

func sinkKey(i: uint32): uint64 = uint64(i)
func sourceKey(i: uint32): uint64 = (1'u64 shl 32) or uint64(i)

# ---- engine callbacks (run on libpulse's thread, mainloop lock held) -------

proc notify(e: PulseEngine, cb: proc (n: Node), n: Node) =
  if not cb.isNil: cb(n)

proc addNode(e: PulseEngine, key: uint64, n: Node, monitor: string) =
  var node = n
  withLock e.lock:
    if monitor.len > 0:
      node.direction = dirBoth # a sink with a monitor source: record + play
      e.monitors[node.id] = monitor
    e.nodes[key] = node
  e.notify(e.feedback.nodeAdded, node)

proc removeNode(e: PulseEngine, key: uint64) =
  var node: Node
  var found = false
  withLock e.lock:
    if e.nodes.pop(key, node):
      found = true
      e.monitors.del(node.id)
  if found: e.notify(e.feedback.nodeRemoved, node)

proc onServerInfo(c: pointer, i: ptr PaServerInfo, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let e = cast[PulseEngine](ud)
  if i.isNil: return
  withLock e.lock:
    e.defaultIn = if i.default_source_name.isNil: "" else: $i.default_source_name
    e.defaultOut = if i.default_sink_name.isNil: "" else: $i.default_sink_name
  e.initDone.atomicInc

proc onSinkInfo(c: pointer, i: ptr PaSinkInfo, eol: cint, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let e = cast[PulseEngine](ud)
  if eol != 0:
    if eol > 0: e.initDone.atomicInc # list finished (eol < 0 is an error)
    return
  if i.isNil or i.name.isNil: return
  e.addNode(sinkKey(i.index),
    Node(id: $i.name, name: (if i.description.isNil: "" else: $i.description),
         direction: dirOut),
    (if i.monitor_source_name.isNil: "" else: $i.monitor_source_name))

proc onSourceInfo(c: pointer, i: ptr PaSourceInfo, eol: cint, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  # Monitor sources are folded into their sink (see addNode).
  let e = cast[PulseEngine](ud)
  if eol != 0:
    if eol > 0: e.initDone.atomicInc
    return
  if i.isNil or i.name.isNil or i.monitor_of_sink != PA_INVALID_INDEX: return
  e.addNode(sourceKey(i.index),
    Node(id: $i.name, name: (if i.description.isNil: "" else: $i.description),
         direction: dirIn), "")

proc onSubscribe(c: pointer, t: cint, idx: uint32, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let e = cast[PulseEngine](ud)
  let kind = t and PA_SUBSCRIPTION_EVENT_TYPE_MASK
  let facility = t and PA_SUBSCRIPTION_EVENT_FACILITY_MASK
  if kind == PA_SUBSCRIPTION_EVENT_REMOVE:
    if facility == PA_SUBSCRIPTION_EVENT_SINK: e.removeNode(sinkKey(idx))
    elif facility == PA_SUBSCRIPTION_EVENT_SOURCE: e.removeNode(sourceKey(idx))
  elif kind == PA_SUBSCRIPTION_EVENT_NEW:
    if facility == PA_SUBSCRIPTION_EVENT_SINK:
      pa_operation_unref(pa_context_get_sink_info_by_index(c, idx, onSinkInfo, ud))
    elif facility == PA_SUBSCRIPTION_EVENT_SOURCE:
      pa_operation_unref(pa_context_get_source_info_by_index(c, idx, onSourceInfo, ud))

proc onContextState(c, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let e = cast[PulseEngine](ud)
  let s = pa_context_get_state(c)
  if s == PA_CONTEXT_READY:
    pa_operation_unref(pa_context_subscribe(c,
      PA_SUBSCRIPTION_MASK_SINK or PA_SUBSCRIPTION_MASK_SOURCE, nil, nil))
    pa_operation_unref(pa_context_get_server_info(c, onServerInfo, ud))
    pa_operation_unref(pa_context_get_sink_info_list(c, onSinkInfo, ud))
    pa_operation_unref(pa_context_get_source_info_list(c, onSourceInfo, ud))
    e.state.store(1)
  elif s == PA_CONTEXT_FAILED or s == PA_CONTEXT_TERMINATED:
    e.state.store(2)

# ---- engine API -------------------------------------------------------------

proc fluxStop(f: PulseFlux): ErrorCode

proc forget(e: PulseEngine, f: PulseFlux) =
  let i = e.fluxes.find(f)
  if i >= 0: e.fluxes.delete(i)

proc engineStop(e: PulseEngine) =
  ## A threaded mainloop cannot be restarted after `stop` (libpulse asserts),
  ## so each start builds a new one and each stop frees it. Streams need the
  ## mainloop, hence live fluxes are stopped first.
  if e.loop.isNil: return
  let live = e.fluxes # fluxStop edits e.fluxes: iterate a copy
  for f in live: discard fluxStop(f)
  pa_threaded_mainloop_lock(e.loop)
  withLock e.lock: e.nodes.clear()
  if not e.ctx.isNil:
    pa_context_set_state_callback(e.ctx, nil, nil)
    pa_context_set_subscribe_callback(e.ctx, nil, nil)
    pa_context_disconnect(e.ctx)
    pa_context_unref(e.ctx)
    e.ctx = nil
  pa_threaded_mainloop_unlock(e.loop)
  pa_threaded_mainloop_stop(e.loop)
  pa_threaded_mainloop_free(e.loop)
  e.loop = nil

proc engineStart(e: PulseEngine, fb: EngineFeedback): ErrorCode =
  if not e.loop.isNil: return ecInit
  e.loop = pa_threaded_mainloop_new()
  if e.loop.isNil: return ecGeneric
  e.feedback = fb
  e.state.store(0)
  e.initDone.store(0)
  let props = pa_proplist_new()
  discard pa_proplist_sets(props, "media.software", "libcrossaudio")
  e.ctx = pa_context_new_with_proplist(pa_threaded_mainloop_get_api(e.loop), nil, props)
  pa_proplist_free(props)
  if e.ctx.isNil: return ecGeneric
  pa_context_set_state_callback(e.ctx, onContextState, cast[pointer](e))
  pa_context_set_subscribe_callback(e.ctx, onSubscribe, cast[pointer](e))
  if pa_context_connect(e.ctx, nil, PA_CONTEXT_NOAUTOSPAWN, nil) < 0:
    engineStop(e)
    return ecConnect
  if pa_threaded_mainloop_start(e.loop) < 0:
    engineStop(e)
    return ecGeneric
  var waited = 0
  # wait for READY *and* the first node enumeration, so `engineNodes` is
  # complete as soon as start returns (upstream returned before it arrived)
  while e.state.load != 2 and (e.state.load == 0 or e.initDone.load < 3) and
        waited < connectTimeoutMs:
    sleep(5)
    waited += 5
  if e.state.load != 1 or e.initDone.load < 3:
    engineStop(e)
    return ecConnect
  ecOk

proc listNodes(e: PulseEngine): seq[Node] =
  withLock e.lock:
    for n in e.nodes.values: result.add n
  result.sort(proc (a, b: Node): int = cmp(a.id, b.id))

# ---- flux -------------------------------------------------------------------

proc translateFormat(f: BitFormat, bits: uint8): cint =
  case f
  of bfIntegerSigned:
    case bits
    of 16: PA_SAMPLE_S16NE
    of 24: PA_SAMPLE_S24_32NE
    of 32: PA_SAMPLE_S32NE
    else: -1
  of bfIntegerUnsigned: (if bits == 8: PA_SAMPLE_U8 else: -1)
  of bfFloat: (if bits == 32: PA_SAMPLE_FLOAT32 else: -1)
  of bfNone: -1

{.push importc, header: hdr.}
let PA_CHANNEL_POSITION_INVALID, PA_CHANNEL_POSITION_MONO: cint
let PA_CHANNEL_POSITION_FRONT_LEFT, PA_CHANNEL_POSITION_FRONT_RIGHT: cint
let PA_CHANNEL_POSITION_FRONT_CENTER, PA_CHANNEL_POSITION_LFE: cint
let PA_CHANNEL_POSITION_SIDE_LEFT, PA_CHANNEL_POSITION_SIDE_RIGHT: cint
let PA_CHANNEL_POSITION_FRONT_LEFT_OF_CENTER: cint
let PA_CHANNEL_POSITION_FRONT_RIGHT_OF_CENTER: cint
let PA_CHANNEL_POSITION_REAR_CENTER, PA_CHANNEL_POSITION_REAR_LEFT: cint
let PA_CHANNEL_POSITION_REAR_RIGHT, PA_CHANNEL_POSITION_TOP_CENTER: cint
let PA_CHANNEL_POSITION_TOP_FRONT_LEFT, PA_CHANNEL_POSITION_TOP_FRONT_CENTER: cint
let PA_CHANNEL_POSITION_TOP_FRONT_RIGHT, PA_CHANNEL_POSITION_TOP_REAR_LEFT: cint
let PA_CHANNEL_POSITION_TOP_REAR_CENTER, PA_CHANNEL_POSITION_TOP_REAR_RIGHT: cint
{.pop.}

proc translateChannel(c: types.Channel): cint =
  case c
  of chMono: PA_CHANNEL_POSITION_MONO
  of chFrontLeft: PA_CHANNEL_POSITION_FRONT_LEFT
  of chFrontRight: PA_CHANNEL_POSITION_FRONT_RIGHT
  of chFrontCenter: PA_CHANNEL_POSITION_FRONT_CENTER
  of chLfe: PA_CHANNEL_POSITION_LFE
  of chSideLeft: PA_CHANNEL_POSITION_SIDE_LEFT
  of chSideRight: PA_CHANNEL_POSITION_SIDE_RIGHT
  of chFrontLeftCenter: PA_CHANNEL_POSITION_FRONT_LEFT_OF_CENTER
  of chFrontRightCenter: PA_CHANNEL_POSITION_FRONT_RIGHT_OF_CENTER
  of chRearCenter: PA_CHANNEL_POSITION_REAR_CENTER
  of chRearLeft: PA_CHANNEL_POSITION_REAR_LEFT
  of chRearRight: PA_CHANNEL_POSITION_REAR_RIGHT
  of chTopCenter: PA_CHANNEL_POSITION_TOP_CENTER
  of chTopFrontLeft: PA_CHANNEL_POSITION_TOP_FRONT_LEFT
  of chTopFrontCenter: PA_CHANNEL_POSITION_TOP_FRONT_CENTER
  of chTopFrontRight: PA_CHANNEL_POSITION_TOP_FRONT_RIGHT
  of chTopRearLeft: PA_CHANNEL_POSITION_TOP_REAR_LEFT
  of chTopRearCenter: PA_CHANNEL_POSITION_TOP_REAR_CENTER
  of chTopRearRight: PA_CHANNEL_POSITION_TOP_REAR_RIGHT
  else: PA_CHANNEL_POSITION_INVALID

proc onRequest(f: PulseFlux, capture: bool, nbytes: csize_t) =
  ## Runs on libpulse's thread with the mainloop lock held.
  if f.stream.isNil: return
  let fbytes = f.frameBytes
  if capture:
    var data: pointer
    var n = nbytes
    if pa_stream_peek(f.stream, addr data, addr n) < 0: return
    if not data.isNil:
      var fd = FluxData(data: data, frames: uint32(int(n) div fbytes))
      if not f.fb.process.isNil: f.fb.process(fd)
    elif n == 0:
      return # empty buffer: must not drop
    discard pa_stream_drop(f.stream) # also drops a "hole" (data nil, n > 0)
  else:
    var data: pointer
    var n = nbytes
    if pa_stream_begin_write(f.stream, addr data, addr n) < 0 or data.isNil: return
    let frames = int(n) div fbytes
    if frames == 0:
      discard pa_stream_cancel_write(f.stream)
      return
    var fd = FluxData(data: data, frames: uint32(frames))
    if not f.fb.process.isNil: f.fb.process(fd)
    var bytes: int
    if fd.frames == 0 or fd.data.isNil:
      # Writing 0 bytes would underrun and stop further callbacks.
      zeroMem(data, int(n))
      bytes = int(n)
    else:
      bytes = min(int(fd.frames), frames) * fbytes # never beyond the buffer
    discard pa_stream_write(f.stream, data, csize_t(bytes), nil, 0, PA_SEEK_RELATIVE)

proc onRead(s: pointer, n: csize_t, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  onRequest(cast[PulseFlux](ud), true, n)

proc onWrite(s: pointer, n: csize_t, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  onRequest(cast[PulseFlux](ud), false, n)

proc onStreamState(s, ud: pointer) {.cdecl.} =
  setupForeignThreadGc()
  let f = cast[PulseFlux](ud)
  let st = pa_stream_get_state(s)
  if st == PA_STREAM_READY: f.state.store(1)
  elif st == PA_STREAM_FAILED or st == PA_STREAM_TERMINATED: f.state.store(2)

proc fluxStop(f: PulseFlux): ErrorCode =
  if f.stream.isNil: return ecInit
  let e = f.engine
  pa_threaded_mainloop_lock(e.loop)
  pa_stream_set_read_callback(f.stream, nil, nil)
  pa_stream_set_write_callback(f.stream, nil, nil)
  pa_stream_set_state_callback(f.stream, nil, nil)
  discard pa_stream_disconnect(f.stream)
  pa_stream_unref(f.stream)
  f.stream = nil
  pa_threaded_mainloop_unlock(e.loop)
  e.forget(f)
  GC_unref(f)
  ecOk

proc fluxStart(f: PulseFlux, config: var FluxConfig, fb: FluxFeedback): ErrorCode =
  if not f.stream.isNil: return ecInit
  let e = f.engine
  if e.loop.isNil or e.ctx.isNil or e.state.load != 1: return ecInit # engine not started
  let v = validate(config)
  if v != ecOk: return v
  if int(config.channels) > maxChannels: return ecNegotiate
  let fmt = translateFormat(config.bitFormat, config.sampleBits)
  if fmt < 0: return ecNegotiate
  var spec = PaSampleSpec(format: fmt, rate: config.sampleRate, channels: config.channels)
  var map: PaChannelMap
  var haveMap = false
  map.channels = config.channels
  for i in 0 ..< int(config.channels):
    map.map[i] = translateChannel(config.position[i])
    if config.position[i] != chUnknown: haveMap = true
  f.frameBytes = frameSize(config)
  f.fb = fb
  f.state.store(0)
  let capture = config.direction == dirIn
  var node = if config.node == defaultNode: "" else: config.node
  let bytes = uint32(f.frameBytes * int(config.sampleRate) div 100)
  var attr = PaBufferAttr(tlength: bytes, minreq: bytes, fragsize: bytes,
                          maxlength: high(uint32), prebuf: high(uint32))
  GC_ref(f) # libpulse holds `f` as callback userdata until fluxStop
  e.fluxes.add f
  pa_threaded_mainloop_lock(e.loop)
  # all-unknown positions: let the server pick its default map for the width
  f.stream = pa_stream_new(e.ctx, "", addr spec, if haveMap: addr map else: nil)
  var ret = -1.cint
  if not f.stream.isNil:
    pa_stream_set_state_callback(f.stream, onStreamState, cast[pointer](f))
    if node.len == 0:
      withLock e.lock: node = if capture: e.defaultIn else: e.defaultOut
    elif capture:
      withLock e.lock:
        if node in e.monitors: node = e.monitors[node] # a sink: record its monitor
    if capture:
      pa_stream_set_read_callback(f.stream, onRead, cast[pointer](f))
      ret = pa_stream_connect_record(f.stream, cstring(node), addr attr, PA_STREAM_NOFLAGS)
    else:
      pa_stream_set_write_callback(f.stream, onWrite, cast[pointer](f))
      ret = pa_stream_connect_playback(f.stream, cstring(node), addr attr,
                                       PA_STREAM_NOFLAGS, nil, nil)
  pa_threaded_mainloop_unlock(e.loop)
  if ret < 0:
    if not f.stream.isNil: discard fluxStop(f)
    else:
      e.forget(f)
      GC_unref(f)
    return ecGeneric
  var waited = 0
  while f.state.load == 0 and waited < streamTimeoutMs:
    sleep(5)
    waited += 5
  if f.state.load != 1:
    discard fluxStop(f)
    return ecConnect
  ecOk

proc fluxPause(f: PulseFlux, on: bool): ErrorCode =
  if f.stream.isNil: return ecInit
  pa_threaded_mainloop_lock(f.engine.loop)
  pa_operation_unref(pa_stream_cork(f.stream, cint(on), nil, nil))
  pa_threaded_mainloop_unlock(f.engine.loop)
  ecOk

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "PulseAudio",
    version: proc (): string =
      if available(): $pa_get_library_version() else: "",
    init: proc (): ErrorCode = (if available(): ecOk else: ecLibrary),
    deinit: proc (): ErrorCode = ecOk, # never dlclose: engines may be alive
    engineNew: proc (): BeEngine =
      if not available(): return nil
      let e = PulseEngine()
      initLock(e.lock)
      e,
    engineFree: proc (e: BeEngine): ErrorCode =
      let d = PulseEngine(e)
      engineStop(d)
      deinitLock(d.lock)
      ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode =
      engineStart(PulseEngine(e), fb),
    engineStop: proc (e: BeEngine): ErrorCode =
      engineStop(PulseEngine(e))
      ecOk,
    engineNameGet: proc (e: BeEngine): string = PulseEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      let d = PulseEngine(e)
      d.name = name
      if not d.ctx.isNil:
        pa_threaded_mainloop_lock(d.loop)
        pa_operation_unref(pa_context_set_name(d.ctx, cstring(name), nil, nil))
        pa_threaded_mainloop_unlock(d.loop)
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = listNodes(PulseEngine(e)),
    fluxNew: proc (e: BeEngine): BeFlux = PulseFlux(engine: PulseEngine(e)),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(PulseFlux(f))
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(PulseFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(PulseFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode = fluxPause(PulseFlux(f), on),
    fluxNameGet: proc (f: BeFlux): string = PulseFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      let d = PulseFlux(f)
      d.name = name
      if not d.stream.isNil:
        pa_threaded_mainloop_lock(d.engine.loop)
        pa_operation_unref(pa_stream_set_name(d.stream, cstring(name), nil, nil))
        pa_threaded_mainloop_unlock(d.engine.loop)
      ecOk)

registerBackend(bkPulseAudio, impl())
