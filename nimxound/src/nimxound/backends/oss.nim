## OSS (OSS4) backend (port of `src/backends/OSS/*`).
##
## Constants and structs come from the system `<sys/soundcard.h>` (OSS4, as
## shipped on FreeBSD) instead of hand-copied ioctl numbers, which differ per
## OS. Linux's header is OSS3-only, so this module is opt-in there
## (`-d:withOss` plus an OSS4 include path); `nimxound.nim` imports it on
## FreeBSD. Importing registers `bkOss`.
##
## STATUS: compiles and its pure helpers/failure paths are tested; the device
## path (negotiation, streaming) is UNVERIFIED because no OSS device was
## available when this was written.
##
## Fixes over upstream:
## - `open` and the negotiated `SETFMT`/`CHANNELS`/`SPEED` results are checked
##   (upstream ioctl'd fd -1 and ignored what the driver actually chose);
##   a different format/channel count is `ecNegotiate`, a different rate is
##   reported back through `config.sampleRate`;
## - blocking `read`/`write` could never be interrupted by `stop`; the fd is
##   non-blocking and every wait is a bounded `poll`;
## - node paths must live under `/dev/` with no `..` before `open`;
## - node listing no longer dereferences `strrchr(...) + 1` on ids without '/'.

import std/[atomics, os, algorithm, tables, strutils]
import std/posix except Node
import ../[types, backend]

const hdr = "<sys/soundcard.h>"

proc ioctl(fd: cint, req: culong): cint
  {.importc, header: "<sys/ioctl.h>", varargs.}

{.push importc, header: hdr.}
let SNDCTL_DSP_SETFMT: culong
let SNDCTL_DSP_CHANNELS: culong
let SNDCTL_DSP_SPEED: culong
let SNDCTL_DSP_HALT_INPUT: culong
let SNDCTL_DSP_HALT_OUTPUT: culong
let SNDCTL_DSP_SILENCE: culong
let SNDCTL_DSP_SKIP: culong
let SNDCTL_SYSINFO: culong
let SNDCTL_AUDIOINFO: culong
let AFMT_S8: cint
let AFMT_U8: cint
let AFMT_S16_NE: cint
let AFMT_U16_NE: cint
let AFMT_S24_NE: cint
let AFMT_S32_NE: cint
let AFMT_FLOAT: cint
let PCM_CAP_HIDDEN: cint
let PCM_CAP_INPUT: cint
let PCM_CAP_OUTPUT: cint
{.pop.}

type
  OssSysInfo {.importc: "oss_sysinfo", header: hdr.} = object
    product, version: array[32, char]
    numaudios: cint
  OssAudioInfo {.importc: "oss_audioinfo", header: hdr.} = object
    dev: cint
    caps: cint
    devnode: array[32, char]

const
  mixerPath = "/dev/mixer"
  defaultOssNode = "/dev/dsp"
  quantumFrames = 1024 ## fixed, as upstream's DEFAULT_QUANTUM
  pollMs = 100.cint ## bounded so `stop` can always join
  maxNodePath = 64

type
  Ctx = object
    fd: cint
    capture: bool
    frameBytes: int
    fb: ptr FluxFeedback
    halt, paused: Atomic[bool]

  OssEngine = ref object of BeEngine
    name: string
    mixer: cint ## -1 when stopped

  OssFlux = ref object of BeFlux
    name: string
    ctx: ptr Ctx
    thread: Thread[ptr Ctx]
    fb: FluxFeedback

func fixNodeId*(id: string): string =
  ## Strip OSS sub-device suffixes (`/dev/dsp0.p0` -> `/dev/dsp0`); a dot
  ## before the last '/' belongs to a directory name and is kept.
  let dot = id.rfind('.')
  if dot < 0: return id
  let slash = id.rfind('/')
  if slash >= 0 and dot < slash: return id
  id[0 ..< dot]

func validDevPath*(path: string): bool =
  ## Only plain `/dev/...` names: no `..`, no unusual characters.
  if not path.startsWith("/dev/") or path.len > maxNodePath: return false
  if ".." in path: return false
  for ch in path:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_', '.', '/', '-'}: return false
  true

proc translateFormat*(f: BitFormat, bits: uint8): int =
  ## OSS `AFMT_*` value, or -1 when OSS has no such format.
  case f
  of bfIntegerSigned:
    case bits
    of 8: int(AFMT_S8)
    of 16: int(AFMT_S16_NE)
    of 24: int(AFMT_S24_NE)
    of 32: int(AFMT_S32_NE)
    else: -1
  of bfIntegerUnsigned:
    case bits
    of 8: int(AFMT_U8)
    of 16: int(AFMT_U16_NE)
    else: -1 # OSS4 has no unsigned 24/32-bit formats
  of bfFloat:
    if bits == 32: int(AFMT_FLOAT) else: -1
  of bfNone: -1

proc cstr(a: var openArray[char]): string =
  ## Kernel-filled char arrays: force termination before reading.
  a[a.high] = '\0'
  $cast[cstring](addr a[0])

proc openMixer(): cint =
  posix.open(mixerPath, O_RDONLY or O_CLOEXEC)

proc sysInfo(fd: cint, info: var OssSysInfo): bool =
  ioctl(fd, SNDCTL_SYSINFO, addr info) >= 0

proc waitFd(fd: cint, events: cshort): int =
  ## 1 ready, 0 timeout, -1 error.
  var p = TPollfd(fd: fd, events: events)
  let r = poll(addr p, 1, pollMs)
  if r < 0 and errno == EINTR: 0 else: int(r)

proc transfer(c: ptr Ctx, buf: var seq[byte]): bool =
  ## Fill (capture) or drain (playback) the whole buffer, honouring `halt`.
  var done = 0
  while done < buf.len:
    if c.halt.load: return false
    let w = waitFd(c.fd, if c.capture: POLLIN else: POLLOUT)
    if w < 0: return false
    if w == 0: continue
    let n =
      if c.capture: read(c.fd, addr buf[done], buf.len - done)
      else: write(c.fd, addr buf[done], buf.len - done)
    if n < 0:
      if errno == EAGAIN or errno == EINTR: continue
      return false
    if n == 0: return false # EOF / device gone
    done += n
  true

proc audioLoop(c: ptr Ctx) {.thread.} =
  var buf = newSeq[byte](c.frameBytes * quantumFrames)
  var wasPaused = false
  while not c.halt.load:
    let paused = c.paused.load
    if paused != wasPaused:
      if not c.capture:
        discard ioctl(c.fd, if paused: SNDCTL_DSP_SILENCE else: SNDCTL_DSP_SKIP, 0)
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
      # Never play stale samples past what the callback produced.
      if frames < quantumFrames:
        zeroMem(addr buf[frames * c.frameBytes], (quantumFrames - frames) * c.frameBytes)
      if not transfer(c, buf): break
  discard ioctl(c.fd, if c.capture: SNDCTL_DSP_HALT_INPUT else: SNDCTL_DSP_HALT_OUTPUT, 0)

proc fluxStop(f: OssFlux): ErrorCode =
  if f.ctx.isNil: return ecInit
  f.ctx.halt.store(true)
  joinThread(f.thread)
  discard posix.close(f.ctx.fd)
  freeShared(f.ctx)
  f.ctx = nil
  ecOk

proc negotiate(fd: cint, config: var FluxConfig): ErrorCode =
  let fmt = translateFormat(config.bitFormat, config.sampleBits)
  if fmt < 0: return ecNegotiate
  var v = cint(fmt)
  if ioctl(fd, SNDCTL_DSP_SETFMT, addr v) < 0: return ecGeneric
  if v != cint(fmt): return ecNegotiate
  v = cint(config.channels)
  if ioctl(fd, SNDCTL_DSP_CHANNELS, addr v) < 0: return ecGeneric
  if v != cint(config.channels): return ecNegotiate
  v = cint(config.sampleRate)
  if ioctl(fd, SNDCTL_DSP_SPEED, addr v) < 0: return ecGeneric
  if v <= 0 or uint32(v) > maxSampleRate: return ecNegotiate
  config.sampleRate = uint32(v) # the driver may pick the nearest rate
  ecOk

proc fluxStart(f: OssFlux, config: var FluxConfig, fb: FluxFeedback): ErrorCode =
  if not f.ctx.isNil: return ecInit
  let v = validate(config)
  if v != ecOk: return v
  let node = if config.node == defaultNode: defaultOssNode else: config.node
  if not validDevPath(node): return ecGeneric
  let capture = config.direction == dirIn
  let fd = posix.open(cstring(node),
    (if capture: O_RDONLY else: O_WRONLY) or O_NONBLOCK or O_CLOEXEC)
  if fd < 0: return ecGeneric
  let ec = negotiate(fd, config)
  if ec != ecOk:
    discard posix.close(fd)
    return ec
  f.fb = fb
  let ctx = createShared(Ctx)
  ctx.fd = fd
  ctx.capture = capture
  ctx.frameBytes = frameSize(config)
  ctx.fb = addr f.fb
  ctx.halt.store(false)
  ctx.paused.store(false)
  f.ctx = ctx
  createThread(f.thread, audioLoop, ctx)
  ecOk

proc listNodes(e: OssEngine): seq[Node] =
  var si: OssSysInfo
  if e.mixer < 0 or not sysInfo(e.mixer, si): return @[]
  var dirs: Table[string, int] # bit 1 = in, bit 2 = out (== ord(Direction))
  for i in 0 ..< min(int(si.numaudios), 256):
    var ai: OssAudioInfo
    ai.dev = cint(i)
    if ioctl(e.mixer, SNDCTL_AUDIOINFO, addr ai) < 0 or
       (ai.caps and PCM_CAP_HIDDEN) != 0: continue
    let id = fixNodeId(cstr(ai.devnode))
    if id.len == 0: continue
    var d = dirs.getOrDefault(id)
    if (ai.caps and PCM_CAP_INPUT) != 0: d = d or ord(dirIn)
    if (ai.caps and PCM_CAP_OUTPUT) != 0: d = d or ord(dirOut)
    dirs[id] = d
  for id, d in dirs:
    let slash = id.rfind('/')
    result.add Node(id: id, name: id[slash + 1 .. ^1], direction: Direction(d))
  result.sort(proc (a, b: Node): int = cmp(a.id, b.id))

proc engineStop(e: OssEngine) =
  if e.mixer >= 0:
    discard posix.close(e.mixer)
    e.mixer = -1

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "OSS",
    version: proc (): string =
      let fd = openMixer()
      if fd < 0: return ""
      defer: discard posix.close(fd)
      var si: OssSysInfo
      if not sysInfo(fd, si): return ""
      let ver = cstr(si.version)
      let prod = cstr(si.product)
      if prod.len > 0: ver & " (" & prod & ")" else: ver,
    init: proc (): ErrorCode = ecOk,
    deinit: proc (): ErrorCode = ecOk,
    engineNew: proc (): BeEngine = OssEngine(mixer: -1),
    engineFree: proc (e: BeEngine): ErrorCode =
      engineStop(OssEngine(e))
      ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode =
      let d = OssEngine(e)
      if d.mixer >= 0: return ecOk
      d.mixer = openMixer()
      if d.mixer < 0: return ecConnect
      var si: OssSysInfo
      if not sysInfo(d.mixer, si):
        let err = errno
        engineStop(d)
        # EINVAL: OSS older than 4.x
        return if err == EINVAL: ecSymbol else: ecGeneric
      ecOk,
    engineStop: proc (e: BeEngine): ErrorCode =
      engineStop(OssEngine(e))
      ecOk,
    engineNameGet: proc (e: BeEngine): string = OssEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      OssEngine(e).name = name
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = listNodes(OssEngine(e)),
    fluxNew: proc (e: BeEngine): BeFlux = OssFlux(),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(OssFlux(f))
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(OssFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(OssFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode =
      let d = OssFlux(f)
      if d.ctx.isNil: return ecInit
      d.ctx.paused.store(on)
      ecOk,
    fluxNameGet: proc (f: BeFlux): string = OssFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      OssFlux(f).name = name
      ecOk)

registerBackend(bkOss, impl())
