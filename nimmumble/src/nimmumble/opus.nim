## Opus encoder/decoder (port of `mumble::Opus`) over the system libopus.
##
## Not part of the umbrella module: importing it makes libopus a requirement at
## program start. The library name is fixed, never caller-supplied.
##
## Audio is interleaved `float32` or `int16`. `encode`/`decode` write into the
## caller's buffer and return how many elements they wrote, 0 on failure.
##
## Over upstream: bad channel counts and rates are reported by `init` instead of
## leaving a zero-sized codec state, using an uninitialised codec is an error
## result rather than undefined behaviour, and the packet helpers accept empty
## packets (upstream reads the first byte unconditionally).

import ./types

const libOpus =
  when defined(windows): "opus.dll"
  elif defined(macosx): "libopus.0.dylib"
  else: "libopus.so.0"

type
  OpusPreset* = enum opUnknown, opVoip, opAudio, opLowDelay

  CDec {.incompleteStruct.} = object
  CEnc {.incompleteStruct.} = object

  OpusDecoder* = object
    ctx: ptr CDec
    channels: int

  OpusEncoder* = object
    ctx: ptr CEnc
    channels: int

  Sample* = float32 | int16

const
  bitrateAuto* = 0'u32             ## let libopus choose
  bitrateMax* = uint32.high        ## as much as fits in the packet
  reqSetApplication = 4000.cint
  reqGetApplication = 4001.cint
  reqSetBitrate = 4002.cint
  reqGetBitrate = 4003.cint
  reqSetVbr = 4006.cint
  reqGetVbr = 4007.cint
  reqResetState = 4028.cint
  reqGetSampleRate = 4029.cint
  reqSetPhaseInversionDisabled = 4046.cint
  reqGetPhaseInversionDisabled = 4047.cint
  reqGetInDtx = 4049.cint
  application: array[opVoip .. opLowDelay, cint] = [2048.cint, 2049, 2051]

{.push cdecl, dynlib: libOpus, importc.}
proc opus_decoder_create(rate: int32, channels: cint, err: ptr cint): ptr CDec
proc opus_decoder_destroy(d: ptr CDec)
proc opus_decode(d: ptr CDec, data: ptr byte, len: int32, pcm: ptr int16, frames, fec: cint): cint
proc opus_decode_float(d: ptr CDec, data: ptr byte, len: int32, pcm: ptr float32, frames, fec: cint): cint
proc opus_decoder_get_nb_samples(d: ptr CDec, data: ptr byte, len: int32): cint
proc opus_encoder_create(rate: int32, channels, app: cint, err: ptr cint): ptr CEnc
proc opus_encoder_destroy(e: ptr CEnc)
proc opus_encode(e: ptr CEnc, pcm: ptr int16, frames: cint, data: ptr byte, max: int32): int32
proc opus_encode_float(e: ptr CEnc, pcm: ptr float32, frames: cint, data: ptr byte, max: int32): int32
proc opus_packet_get_nb_channels(data: ptr byte): cint
proc opus_packet_get_nb_frames(data: ptr byte, len: int32): cint
proc opus_packet_get_nb_samples(data: ptr byte, len, rate: int32): cint
proc opus_packet_get_samples_per_frame(data: ptr byte, rate: int32): cint
{.pop.}
proc decoderCtl(d: ptr CDec, req: cint): cint {.
  cdecl, varargs, dynlib: libOpus, importc: "opus_decoder_ctl".}
proc encoderCtl(e: ptr CEnc, req: cint): cint {.
  cdecl, varargs, dynlib: libOpus, importc: "opus_encoder_ctl".}

proc `=destroy`(d: OpusDecoder) =
  if d.ctx != nil: opus_decoder_destroy(d.ctx)
proc `=destroy`(e: OpusEncoder) =
  if e.ctx != nil: opus_encoder_destroy(e.ctx)
proc `=copy`(a: var OpusDecoder, b: OpusDecoder) {.error.}
proc `=copy`(a: var OpusEncoder, b: OpusEncoder) {.error.}

func toCode(ret: cint): Code =
  case ret
  of 0: Code.Success
  of -1, -4, -6: Code.Invalid # bad argument, invalid packet, invalid state
  of -2, -7: Code.Memory      # buffer too small, allocation failure
  of -3: Code.Failure
  of -5: Code.Unsupport
  else: Code.Unknown

func dataPtr[T](a: openArray[T]): ptr T =
  if a.len == 0: nil else: unsafeAddr a[0]

# ---- both codecs ------------------------------------------------------------

proc init*(d: var OpusDecoder, channels: int, sampleRate = 48000'u32): Code =
  ## `channels` 1 or 2; `sampleRate` 8000, 12000, 16000, 24000 or 48000.
  if channels notin 1 .. 2 or sampleRate > 48000: return Code.Invalid
  var err: cint
  let ctx = opus_decoder_create(int32(sampleRate), cint(channels), addr err)
  if ctx == nil: return toCode(err)
  d = OpusDecoder(ctx: ctx, channels: channels)
  Code.Success

proc init*(e: var OpusEncoder, channels: int, sampleRate = 48000'u32,
           preset = opVoip): Code =
  if channels notin 1 .. 2 or sampleRate > 48000 or preset == opUnknown:
    return Code.Invalid
  var err: cint
  let ctx = opus_encoder_create(int32(sampleRate), cint(channels),
                                application[preset], addr err)
  if ctx == nil: return toCode(err)
  e = OpusEncoder(ctx: ctx, channels: channels)
  Code.Success

proc ctl(d: OpusDecoder, req: cint): cint = decoderCtl(d.ctx, req)
proc ctl(e: OpusEncoder, req: cint): cint = encoderCtl(e.ctx, req)
proc ctl(d: OpusDecoder, req: cint, v: cint): cint = decoderCtl(d.ctx, req, v)
proc ctl(e: OpusEncoder, req: cint, v: cint): cint = encoderCtl(e.ctx, req, v)
proc ctl(d: OpusDecoder, req: cint, v: ptr cint): cint = decoderCtl(d.ctx, req, v)
proc ctl(e: OpusEncoder, req: cint, v: ptr cint): cint = encoderCtl(e.ctx, req, v)

type OpusCodec* = OpusDecoder | OpusEncoder

proc get(c: OpusCodec, req: cint): int =
  ## The setting, or 0 when unavailable.
  var v: cint
  if c.ctx != nil and c.ctl(req, addr v) == 0: result = int(v)

proc set(c: OpusCodec, req: cint, v: int): bool =
  c.ctx != nil and c.ctl(req, cint(v)) == 0

func isInitialized*(c: OpusCodec): bool = c.ctx != nil
func channels*(c: OpusCodec): int = c.channels
proc sampleRate*(c: OpusCodec): uint32 = uint32(c.get(reqGetSampleRate))
proc inDtx*(c: OpusCodec): bool = c.get(reqGetInDtx) != 0
proc usesPhaseInversion*(c: OpusCodec): bool =
  c.ctx != nil and c.get(reqGetPhaseInversionDisabled) == 0
proc setPhaseInversion*(c: OpusCodec, on: bool): bool =
  c.set(reqSetPhaseInversionDisabled, ord(not on))
proc reset*(c: OpusCodec): Code =
  ## Forget the signal history, keeping the settings.
  if c.ctx == nil: Code.Init else: toCode(c.ctl(reqResetState))

# ---- encoder ----------------------------------------------------------------

proc encode*[T: Sample](e: OpusEncoder, pcm: openArray[T], output: var openArray[byte]): int =
  ## `pcm` must hold exactly 2.5, 5, 10, 20, 40 or 60 ms.
  if e.ctx == nil or pcm.len == 0 or output.len == 0 or pcm.len mod e.channels != 0:
    return 0
  let
    frames = cint(min(pcm.len div e.channels, int(cint.high)))
    cap = int32(min(output.len, int(int32.high)))
    ret = when T is float32: opus_encode_float(e.ctx, dataPtr(pcm), frames, dataPtr(output), cap)
          else: opus_encode(e.ctx, dataPtr(pcm), frames, dataPtr(output), cap)
  max(int(ret), 0)

proc preset*(e: OpusEncoder): OpusPreset =
  let v = e.get(reqGetApplication)
  for p, app in application:
    if int(app) == v: return p

proc setPreset*(e: OpusEncoder, p: OpusPreset): bool =
  ## libopus refuses this once audio has been encoded.
  p != opUnknown and e.set(reqSetApplication, int(application[p]))

proc bitrate*(e: OpusEncoder): uint32 = uint32(max(e.get(reqGetBitrate), 0))

proc setBitrate*(e: OpusEncoder, bitsPerSecond: uint32): bool =
  ## Also takes `bitrateAuto` and `bitrateMax`.
  let v = if bitsPerSecond == bitrateMax: -1
          elif bitsPerSecond == bitrateAuto: -1000
          else: int(min(bitsPerSecond, uint32(cint.high)))
  e.set(reqSetBitrate, v)

proc usesVbr*(e: OpusEncoder): bool = e.get(reqGetVbr) != 0
proc setVbr*(e: OpusEncoder, on: bool): bool = e.set(reqSetVbr, ord(on))

# ---- decoder ----------------------------------------------------------------

proc decode*[T: Sample](d: OpusDecoder, packet: openArray[byte], output: var openArray[T],
                        fec = false): int =
  ## Elements written (frames * channels). An empty `packet` conceals a lost one:
  ## `output` must then be exactly as long as the missing audio.
  if d.ctx == nil or output.len < d.channels: return 0
  let
    frames = cint(min(output.len div d.channels, int(cint.high)))
    len = int32(min(packet.len, int(int32.high)))
    ret = when T is float32: opus_decode_float(d.ctx, dataPtr(packet), len, dataPtr(output), frames, cint(fec))
          else: opus_decode(d.ctx, dataPtr(packet), len, dataPtr(output), frames, cint(fec))
  max(int(ret), 0) * d.channels

proc packetFrames*(d: OpusDecoder, packet: openArray[byte]): int =
  ## Frames (samples per channel) at the decoder's rate; 0 when invalid.
  if d.ctx == nil or packet.len == 0: return 0
  max(int(opus_decoder_get_nb_samples(d.ctx, dataPtr(packet), int32(packet.len))), 0)

# ---- packet inspection (0 when invalid) ---------------------------------------

func validRate(rate: uint32): bool = rate in [8000'u32, 12000, 16000, 24000, 48000]

proc packetChannels*(packet: openArray[byte]): int =
  if packet.len > 0: result = max(int(opus_packet_get_nb_channels(dataPtr(packet))), 0)

proc packetEncodedFrames*(packet: openArray[byte]): int =
  if packet.len > 0:
    result = max(int(opus_packet_get_nb_frames(dataPtr(packet), int32(packet.len))), 0)

proc packetFrames*(packet: openArray[byte], sampleRate: uint32): int =
  if packet.len > 0 and validRate(sampleRate):
    result = max(int(opus_packet_get_nb_samples(dataPtr(packet), int32(packet.len), int32(sampleRate))), 0)

proc packetFramesPerEncodedFrame*(packet: openArray[byte], sampleRate: uint32): int =
  if packet.len > 0 and validRate(sampleRate):
    result = max(int(opus_packet_get_samples_per_frame(dataPtr(packet), int32(sampleRate))), 0)
