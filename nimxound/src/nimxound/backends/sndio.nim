## Sndio backend (port of `src/backends/Sndio/*`).
##
## Binds `libsndio.so.7` (fixed soname); `sio_par` and constants come from
## `<sndio.h>`. Opt-in via `-d:withSndio` because the header must exist at
## compile time. Importing registers `bkSndio`. Sndio has no device
## enumeration, so `engineNodes` is empty (as upstream).
##
## STATUS: helpers and failure paths are tested; the device path is
## UNVERIFIED because no `sndiod` was available.
##
## Fixes over upstream:
## - `getpar` results were never checked, and `le`/`msb` were left to the
##   server; they are set explicitly (native endian, LSB-aligned 24-bit, the
##   same layout as the other backends) and every negotiated field is
##   verified (`ecNegotiate`), the rate being reported via `config.sampleRate`;
## - `poll(..., -1)` could never be interrupted by `stop`; waits are bounded;
## - device names are whitelisted to `default`, `snd/N`, `rsnd/N` (+ optional
##   `.option`): no `snd@host/...` remote servers, no paths;
## - float formats are rejected up front with `ecNegotiate` (upstream: generic).

import std/[atomics, os, dynlib]
import std/posix except Node
import ../[types, backend]

const
  libSndio = "libsndio.so.7"
  hdr = "<sndio.h>"
  quantumFrames = 1024
  pollMs = 100.cint
  maxNameLen = 32

type
  SioPar {.importc: "struct sio_par", header: hdr.} = object
    bits, bps, sig, le, msb, rchan, pchan, rate, bufsz, xrun, round, appbufsz: cuint

{.push cdecl, dynlib: libSndio, importc.}
proc sio_open(name: cstring, mode: cuint, nbio: cint): pointer
proc sio_close(h: pointer)
proc sio_setpar(h: pointer, p: ptr SioPar): cint
proc sio_getpar(h: pointer, p: ptr SioPar): cint
proc sio_start(h: pointer): cint
proc sio_stop(h: pointer): cint
proc sio_initpar(p: ptr SioPar)
proc sio_read(h: pointer, buf: pointer, n: csize_t): csize_t
proc sio_write(h: pointer, buf: pointer, n: csize_t): csize_t
proc sio_nfds(h: pointer): cint
proc sio_pollfd(h: pointer, pfd: ptr TPollfd, events: cint): cint
proc sio_revents(h: pointer, pfd: ptr TPollfd): cint
proc sio_eof(h: pointer): cint
{.pop.}

{.push importc, header: hdr.}
let SIO_PLAY, SIO_REC: cuint
let SIO_SYNC: cuint
let SIO_LE_NATIVE: cuint
{.pop.}

type
  Ctx = object
    hdl: pointer
    capture: bool
    frameBytes: int
    fb: ptr FluxFeedback
    halt, paused: Atomic[bool]

  SndioEngine = ref object of BeEngine
    name: string

  SndioFlux = ref object of BeFlux
    name: string
    ctx: ptr Ctx
    thread: Thread[ptr Ctx]
    fb: FluxFeedback

var libChecked, libOk: bool

proc available(): bool =
  if not libChecked:
    libOk = not loadLib(libSndio).isNil
    libChecked = true
  libOk

func validDeviceName*(name: string): bool =
  ## `default`, `snd/N`, `rsnd/N`, each optionally followed by `.option`.
  if name == "default": return true
  if name.len == 0 or name.len > maxNameLen: return false
  var i = 0
  if name.len > 1 and name[0] == 'r': inc i
  if name.len < i + 5 or name[i ..< i + 4] != "snd/": return false
  i += 4
  let digits = i
  while i < name.len and name[i] in {'0'..'9'}: inc i
  if i == digits: return false
  if i == name.len: return true
  if name[i] != '.' or i + 1 == name.len: return false
  for ch in name[i + 1 .. ^1]:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}: return false
  true

func bytesPerSample*(bits: uint8): int =
  ## sndio's `SIO_BPS`: 8 -> 1, 16 -> 2, otherwise 4.
  if bits <= 8: 1 elif bits <= 16: 2 else: 4

proc toPar(par: var SioPar, c: FluxConfig): bool =
  if c.bitFormat == bfFloat: return false
  sio_initpar(addr par)
  par.sig = if c.bitFormat == bfIntegerSigned: 1 else: 0
  par.bits = cuint(c.sampleBits)
  par.bps = cuint(bytesPerSample(c.sampleBits))
  par.le = SIO_LE_NATIVE
  par.msb = 0 # LSB-aligned, like ALSA S24_LE / Pulse S24_32
  par.rate = cuint(c.sampleRate)
  par.rchan = cuint(c.channels)
  par.pchan = cuint(c.channels)
  par.xrun = SIO_SYNC
  par.appbufsz = cuint(quantumFrames)
  true

proc matches(par: SioPar, c: FluxConfig): bool =
  ## What the server actually granted must equal what we asked for (except
  ## rate, which the caller adopts).
  par.bits == cuint(c.sampleBits) and par.bps == cuint(bytesPerSample(c.sampleBits)) and
  par.sig == (if c.bitFormat == bfIntegerSigned: 1.cuint else: 0.cuint) and
  par.le == SIO_LE_NATIVE and
  (c.sampleBits == 32 or c.sampleBits <= 8 or par.msb == 0) and
  (if c.direction == dirIn: par.rchan else: par.pchan) == cuint(c.channels)

proc transfer(c: ptr Ctx, buf: var seq[byte]): bool =
  var done = 0
  let nfds = int(sio_nfds(c.hdl))
  if nfds <= 0 or nfds > 16: return false
  var fds = newSeq[TPollfd](nfds)
  while done < buf.len:
    if c.halt.load: return false
    let n = sio_pollfd(c.hdl, addr fds[0], if c.capture: POLLIN else: POLLOUT)
    if n > 0:
      let r = poll(addr fds[0], Tnfds(n), pollMs)
      if r < 0:
        if errno == EINTR: continue
        return false
      if r == 0: continue
    if (sio_revents(c.hdl, addr fds[0]) and POLLHUP) != 0: return false
    let got =
      if c.capture: sio_read(c.hdl, addr buf[done], csize_t(buf.len - done))
      else: sio_write(c.hdl, addr buf[done], csize_t(buf.len - done))
    if got == 0 and sio_eof(c.hdl) != 0: return false
    done += int(got)
  true

proc audioLoop(c: ptr Ctx) {.thread.} =
  var buf = newSeq[byte](c.frameBytes * quantumFrames)
  var wasPaused = false
  while not c.halt.load:
    let paused = c.paused.load
    if paused != wasPaused:
      discard (if paused: sio_stop(c.hdl) else: sio_start(c.hdl))
      wasPaused = paused
    if paused:
      sleep(5)
      continue
    var data = FluxData(data: addr buf[0], frames: uint32(quantumFrames))
    if c.capture:
      if not transfer(c, buf): break
      {.cast(gcsafe).}:
        if not c.fb[].process.isNil: c.fb[].process(data)
    else:
      {.cast(gcsafe).}:
        if not c.fb[].process.isNil: c.fb[].process(data)
      let frames = if data.data.isNil: 0 else: min(int(data.frames), quantumFrames)
      if frames < quantumFrames: # silence, never stale samples
        zeroMem(addr buf[frames * c.frameBytes], (quantumFrames - frames) * c.frameBytes)
      if not transfer(c, buf): break

proc fluxStop(f: SndioFlux): ErrorCode =
  if f.ctx.isNil: return ecInit
  f.ctx.halt.store(true)
  joinThread(f.thread)
  sio_close(f.ctx.hdl)
  freeShared(f.ctx)
  f.ctx = nil
  ecOk

proc fluxStart(f: SndioFlux, config: var FluxConfig, fb: FluxFeedback): ErrorCode =
  if not f.ctx.isNil: return ecInit
  if not available(): return ecLibrary
  let v = validate(config)
  if v != ecOk: return v
  if config.bitFormat == bfFloat: return ecNegotiate
  let node = if config.node == defaultNode: "default" else: config.node
  if not validDeviceName(node): return ecGeneric
  let capture = config.direction == dirIn
  let hdl = sio_open(cstring(node), if capture: SIO_REC else: SIO_PLAY, 1)
  if hdl.isNil: return ecGeneric
  var par: SioPar
  if not toPar(par, config) or sio_setpar(hdl, addr par) == 0 or
     sio_getpar(hdl, addr par) == 0:
    sio_close(hdl)
    return ecGeneric
  if not matches(par, config) or par.rate == 0 or par.rate > maxSampleRate:
    sio_close(hdl)
    return ecNegotiate
  config.sampleRate = uint32(par.rate)
  if sio_start(hdl) == 0:
    sio_close(hdl)
    return ecGeneric
  f.fb = fb
  let ctx = createShared(Ctx)
  ctx.hdl = hdl
  ctx.capture = capture
  ctx.frameBytes = frameSize(config)
  ctx.fb = addr f.fb
  ctx.halt.store(false)
  ctx.paused.store(false)
  f.ctx = ctx
  createThread(f.thread, audioLoop, ctx)
  ecOk

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "Sndio",
    version: proc (): string = "", # upstream returns NULL: libsndio has no version call
    init: proc (): ErrorCode = (if available(): ecOk else: ecLibrary),
    deinit: proc (): ErrorCode = ecOk,
    engineNew: proc (): BeEngine = (if available(): SndioEngine() else: nil),
    engineFree: proc (e: BeEngine): ErrorCode = ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode = ecOk,
    engineStop: proc (e: BeEngine): ErrorCode = ecOk,
    engineNameGet: proc (e: BeEngine): string = SndioEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      SndioEngine(e).name = name
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = @[],
    fluxNew: proc (e: BeEngine): BeFlux = SndioFlux(),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(SndioFlux(f))
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(SndioFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(SndioFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode =
      let d = SndioFlux(f)
      if d.ctx.isNil: return ecInit
      d.ctx.paused.store(on)
      ecOk,
    fluxNameGet: proc (f: BeFlux): string = SndioFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      SndioFlux(f).name = name
      ecOk)

registerBackend(bkSndio, impl())
