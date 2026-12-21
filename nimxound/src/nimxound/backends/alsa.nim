## ALSA backend (port of `src/backends/ALSA/*`), Linux only.
##
## `libasound.so.2` is bound with a fixed soname and nothing caller-supplied,
## so a missing library degrades to `ecLibrary` from `backendInit` instead of
## a crash. Importing this module registers `bkAlsa`.
##
## Fixes over upstream (each has a test):
## - upstream compared the signed `snd_pcm_avail_update` result against an
##   unsigned quantum, so an error return looked like "plenty of frames";
## - upstream never reset its halt flag, so a flux could not be restarted;
## - upstream kept `string_view`s into freed hint strings for node ids/names
##   and dereferenced a null NAME hint; ids and names are copied here;
## - a callback-set `frames` larger than the buffer is clamped, never trusted;
## - node ids go through `validNodeId` before reaching `snd_pcm_open`, which
##   parses its argument as ALSA config syntax.
##
## Threading: the process callback runs on the audio thread. Its captured
## state must not be touched from other threads while the flux runs (same
## contract as upstream's C callbacks). Pause is a polled flag (5 ms latency)
## rather than upstream's futex-style wait: simpler, and `stop` still joins
## promptly.

import std/[atomics, os, algorithm, dynlib]
import std/posix except Node

proc c_free(p: pointer) {.importc: "free", header: "<stdlib.h>".}
import ../[types, backend]

const libAsound = "libasound.so.2"

{.push cdecl, dynlib: libAsound, importc.}
proc snd_asoundlib_version(): cstring
proc snd_config_update(): cint
proc snd_config_update_free_global(): cint
proc snd_device_name_hint(card: cint, iface: cstring,
                          hints: ptr pointer): cint
proc snd_device_name_get_hint(hint: pointer, id: cstring): cstring
proc snd_device_name_free_hint(hints: pointer): cint
proc snd_pcm_open(pcm: ptr pointer, name: cstring, stream: cint,
                  mode: cint): cint
proc snd_pcm_close(pcm: pointer): cint
proc snd_pcm_prepare(pcm: pointer): cint
proc snd_pcm_start(pcm: pointer): cint
proc snd_pcm_pause(pcm: pointer, enable: cint): cint
proc snd_pcm_drop(pcm: pointer): cint
proc snd_pcm_drain(pcm: pointer): cint
proc snd_pcm_wait(pcm: pointer, timeout: cint): cint
proc snd_pcm_avail_update(pcm: pointer): clong
proc snd_pcm_readi(pcm: pointer, buf: pointer, size: culong): clong
proc snd_pcm_writei(pcm: pointer, buf: pointer, size: culong): clong
proc snd_pcm_recover(pcm: pointer, err: cint, silent: cint): cint
proc snd_pcm_hw_params_malloc(p: ptr pointer): cint
proc snd_pcm_hw_params_free(p: pointer)
proc snd_pcm_hw_params_any(pcm, p: pointer): cint
proc snd_pcm_hw_params_set_access(pcm, p: pointer, access: cint): cint
proc snd_pcm_hw_params_set_format(pcm, p: pointer, format: cint): cint
proc snd_pcm_hw_params_set_rate(pcm, p: pointer, val: cuint, dir: cint): cint
proc snd_pcm_hw_params_set_channels(pcm, p: pointer, val: cuint): cint
proc snd_pcm_hw_params_set_period_size_near(pcm, p: pointer, val: ptr culong,
                                            dir: ptr cint): cint
proc snd_pcm_hw_params_set_periods_near(pcm, p: pointer, val: ptr cuint,
                                        dir: ptr cint): cint
proc snd_pcm_hw_params(pcm, p: pointer): cint
proc snd_pcm_sw_params_malloc(p: ptr pointer): cint
proc snd_pcm_sw_params_free(p: pointer)
proc snd_pcm_sw_params_current(pcm, p: pointer): cint
proc snd_pcm_sw_params_set_avail_min(pcm, p: pointer, val: culong): cint
proc snd_pcm_sw_params_set_start_threshold(pcm, p: pointer, val: culong): cint
proc snd_pcm_sw_params_set_stop_threshold(pcm, p: pointer, val: culong): cint
proc snd_pcm_sw_params(pcm, p: pointer): cint
{.pop.}

const
  streamPlayback = 0.cint
  streamCapture = 1.cint
  pcmNonblock = 1.cint
  accessRwInterleaved = 3.cint
  waitMs = 100.cint ## bounded so `stop` can always join the audio thread
  maxNodeIdLen = 256
  maxNodes = 4096
  defaultAlsaNode = "default"
  errStrPipe = 86 ## Linux ESTRPIPE (absent from std/posix)

type
  Ctx = object
    ## Shared with the audio thread; lives in shared memory, freed by `stop`.
    pcm: pointer
    capture: bool
    frameBytes: int
    quantum: int
    fb: ptr FluxFeedback
    halt, paused: Atomic[bool]

  AlsaEngine = ref object of BeEngine
    name: string

  AlsaFlux = ref object of BeFlux
    name: string
    ctx: ptr Ctx
    thread: Thread[ptr Ctx]
    fb: FluxFeedback ## owner of the closure `ctx.fb` points at

var libChecked, libOk: bool

proc available(): bool =
  if not libChecked:
    let h = loadLib(libAsound)
    libOk = not h.isNil
    libChecked = true
  libOk

func validNodeId*(id: string): bool =
  ## Conservative whitelist for ALSA device names (`hw:CARD=PCH,DEV=0`,
  ## `plughw:1,0`, `default`, ...). Rejects braces, quotes, backslashes,
  ## whitespace and control characters that alsa-lib would parse as config.
  if id.len == 0 or id.len > maxNodeIdLen: return false
  for ch in id:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_', ':', ',', '=', '.', '-', '+'}:
      return false
  true

proc translateFormat(f: BitFormat, bits: uint8): cint =
  ## ALSA `snd_pcm_format_t` (little-endian values, +1 for big-endian); -1 if
  ## unsupported.
  let be = if cpuEndian == bigEndian: 1.cint else: 0.cint
  case f
  of bfIntegerSigned:
    case bits
    of 8: 0.cint
    of 16: 2.cint + be
    of 24: 6.cint + be
    of 32: 10.cint + be
    else: -1.cint
  of bfIntegerUnsigned:
    case bits
    of 8: 1.cint
    of 16: 4.cint + be
    of 24: 8.cint + be
    of 32: 12.cint + be
    else: -1.cint
  of bfFloat:
    case bits
    of 32: 14.cint + be
    of 64: 16.cint + be
    else: -1.cint
  of bfNone: -1.cint

proc recover(pcm: pointer, err: clong): bool =
  ## Same set of recoverable errors as upstream's `handleError`.
  let e = int(err)
  if e != -int(EINTR) and e != -int(EPIPE) and e != -errStrPipe:
    return false
  snd_pcm_recover(pcm, cint(err), 1) >= 0

proc setParams(pcm: pointer, c: FluxConfig, quantumOut: var int): bool =
  var hw, sw: pointer
  if snd_pcm_hw_params_malloc(addr hw) < 0 or hw.isNil: return false
  defer: snd_pcm_hw_params_free(hw)
  var dir = 0.cint
  var periods = 2.cuint
  var quantum = culong(max(c.sampleRate div 100, 1'u32))
  let fmt = translateFormat(c.bitFormat, c.sampleBits)
  if fmt < 0: return false
  if snd_pcm_hw_params_any(pcm, hw) < 0 or
     snd_pcm_hw_params_set_access(pcm, hw, accessRwInterleaved) < 0 or
     snd_pcm_hw_params_set_format(pcm, hw, fmt) < 0 or
     snd_pcm_hw_params_set_rate(pcm, hw, cuint(c.sampleRate), 0) < 0 or
     snd_pcm_hw_params_set_channels(pcm, hw, cuint(c.channels)) < 0 or
     snd_pcm_hw_params_set_period_size_near(pcm, hw, addr quantum, addr dir) < 0 or
     snd_pcm_hw_params_set_periods_near(pcm, hw, addr periods, addr dir) < 0 or
     snd_pcm_hw_params(pcm, hw) < 0:
    return false
  # The device may negotiate a different period; never trust it blindly.
  if quantum < 1 or quantum > culong(maxSampleRate): return false
  if snd_pcm_sw_params_malloc(addr sw) < 0 or sw.isNil: return false
  defer: snd_pcm_sw_params_free(sw)
  if snd_pcm_sw_params_current(pcm, sw) < 0 or
     snd_pcm_sw_params_set_avail_min(pcm, sw, quantum) < 0 or
     snd_pcm_sw_params_set_start_threshold(pcm, sw,
       quantum * culong(max(periods, 2) - 1)) < 0 or
     snd_pcm_sw_params_set_stop_threshold(pcm, sw, quantum * culong(periods)) < 0 or
     snd_pcm_sw_params(pcm, sw) < 0:
    return false
  quantumOut = int(quantum)
  true

proc audioLoop(c: ptr Ctx) {.thread.} =
  var buf = newSeq[byte](c.frameBytes * c.quantum)
  let quantum = clong(c.quantum)
  block run:
    while not c.halt.load:
      if c.paused.load:
        sleep(5)
        continue
      let w = snd_pcm_wait(c.pcm, waitMs)
      if w < 0:
        if recover(c.pcm, clong(w)): continue
        break run
      if w == 0: continue # timeout: re-check halt
      var avail = snd_pcm_avail_update(c.pcm)
      while not c.halt.load and not c.paused.load and avail >= quantum:
        var data = FluxData(data: addr buf[0], frames: uint32(c.quantum))
        if c.capture:
          let n = snd_pcm_readi(c.pcm, addr buf[0], culong(quantum))
          if n < 0:
            if recover(c.pcm, n): break
            break run
          data.frames = uint32(n)
          {.cast(gcsafe).}:
            if not c.fb[].process.isNil: c.fb[].process(data)
        else:
          {.cast(gcsafe).}:
            if not c.fb[].process.isNil: c.fb[].process(data)
          var frames = int(data.frames)
          if frames <= 0 or data.data.isNil:
            zeroMem(addr buf[0], buf.len)
            frames = c.quantum
          elif frames > c.quantum:
            frames = c.quantum # never write past our buffer
          let n = snd_pcm_writei(c.pcm, addr buf[0], culong(frames))
          if n < 0:
            if recover(c.pcm, n): break
            break run
        avail = snd_pcm_avail_update(c.pcm)
      if avail < 0 and not recover(c.pcm, avail): break run
  if c.capture: discard snd_pcm_drop(c.pcm)
  else: discard snd_pcm_drain(c.pcm)

proc fluxStop(f: AlsaFlux): ErrorCode =
  if f.ctx.isNil: return ecInit
  f.ctx.halt.store(true)
  joinThread(f.thread)
  discard snd_pcm_close(f.ctx.pcm)
  freeShared(f.ctx)
  f.ctx = nil
  ecOk

proc fluxStart(f: AlsaFlux, config: var FluxConfig,
               fb: FluxFeedback): ErrorCode =
  if not f.ctx.isNil: return ecInit
  let v = validate(config)
  if v != ecOk: return v
  let node = if config.node == defaultNode: defaultAlsaNode else: config.node
  if not validNodeId(node): return ecGeneric
  let capture = config.direction == dirIn
  var pcm: pointer
  if snd_pcm_open(addr pcm, cstring(node),
                  if capture: streamCapture else: streamPlayback,
                  pcmNonblock) < 0 or pcm.isNil:
    return ecGeneric
  var quantum = 0
  if not setParams(pcm, config, quantum) or
     snd_pcm_prepare(pcm) < 0 or snd_pcm_start(pcm) < 0:
    discard snd_pcm_close(pcm)
    return ecGeneric
  f.fb = fb
  let ctx = createShared(Ctx)
  ctx.pcm = pcm
  ctx.capture = capture
  ctx.frameBytes = frameSize(config)
  ctx.quantum = quantum
  ctx.fb = addr f.fb
  ctx.halt.store(false)
  ctx.paused.store(false)
  f.ctx = ctx
  createThread(f.thread, audioLoop, ctx)
  ecOk

proc cleanName(s: string): string =
  result = s
  for ch in result.mitems:
    if ch == '\n': ch = ' '

proc listNodes(): seq[Node] =
  var hints: pointer
  if snd_device_name_hint(-1, "pcm", addr hints) < 0 or hints.isNil: return @[]
  defer: discard snd_device_name_free_hint(hints)
  proc hint(h: pointer, key: cstring): string =
    let p = snd_device_name_get_hint(h, key)
    if p.isNil: return ""
    result = $p
    c_free(p)
  let arr = cast[ptr UncheckedArray[pointer]](hints)
  for i in 0 ..< maxNodes:
    let h = arr[i]
    if h.isNil: break
    let id = hint(h, "NAME")
    if id.len == 0: continue # upstream dereferenced a null NAME here
    let io = snd_device_name_get_hint(h, "IOID")
    var dir = dirNone
    if io.isNil: dir = dirBoth
    else:
      let s = $io
      c_free(io)
      if s == "Input": dir = dirIn
      elif s == "Output": dir = dirOut
    result.add Node(id: id, name: cleanName(hint(h, "DESC")), direction: dir)
  result.sort(proc (a, b: Node): int = cmp(a.id, b.id))

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "ALSA",
    version: proc (): string =
      if available(): $snd_asoundlib_version() else: "",
    init: proc (): ErrorCode =
      if not available(): ecLibrary
      elif snd_config_update() < 0: ecGeneric
      else: ecOk,
    deinit: proc (): ErrorCode =
      if not available(): ecLibrary
      elif snd_config_update_free_global() < 0: ecGeneric
      else: ecOk,
    engineNew: proc (): BeEngine =
      if available(): AlsaEngine() else: nil,
    engineFree: proc (e: BeEngine): ErrorCode = ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode = ecOk,
    engineStop: proc (e: BeEngine): ErrorCode = ecOk,
    engineNameGet: proc (e: BeEngine): string = AlsaEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      AlsaEngine(e).name = name
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = listNodes(),
    fluxNew: proc (e: BeEngine): BeFlux = AlsaFlux(),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(AlsaFlux(f)) # upstream's destructor also stops
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(AlsaFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(AlsaFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode =
      let d = AlsaFlux(f)
      if d.ctx.isNil: return ecInit
      discard snd_pcm_pause(d.ctx.pcm, cint(on)) # not all devices support it
      d.ctx.paused.store(on)
      ecOk,
    fluxNameGet: proc (f: BeFlux): string = AlsaFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      AlsaFlux(f).name = name
      ecOk)

registerBackend(bkAlsa, impl())
