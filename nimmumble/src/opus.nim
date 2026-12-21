## Opus codec FFI wrapper
## Port from libopus library for Mumble voice encoding/decoding

## Sample rate constants
const opus_sampling_rate: cint = 48000

## Channel count constants
const opus_max_channels: cint = 2

## Application constants
const opus_application_audio: cint = 2048
const opus_application_lowdelay: cint = 96

## Error handling
var opus_error: cint

## Encoding procs

## opus_encoder_create
foreign proc opus_encoder_create(sample_rate: cint, channels: cint, application: cint, var error: cint): ptr cvoid = "opus_encoder_create"

## opus_encoder_destroy
foreign proc opus_encoder_destroy(encoder: ptr cvoid) = "opus_encoder_destroy"

## opus_encode
foreign proc opus_encode(encoder: ptr cvoid, pcm: ptr c_int, len: cint, encoded: ptr c_uchar, max_data_bytes: cint, force: cint): cint = "opus_encode"

## opus_decode
foreign proc opus_decode(decoder: ptr cvoid, encoded: ptr c_uchar, len: cint, pcm: ptr c_int, channels: cint, force: cint): cint = "opus_decode"

## opus_decoder_create
foreign proc opus_decoder_create(sample_rate: cint, channels: cint, var error: cint): ptr cvoid = "opus_decoder_create"

## opus_decoder_destroy
foreign proc opus_decoder_destroy(decoder: ptr cvoid) = "opus_decoder_destroy"

## opus_get_version
foreign proc opus_get_version(): cint = "opus_get_version"

## Helper procs

proc initEncoder(sampleRate: int = 48000, channels: int = 2): ptr cvoid =
    opus_error = 0
    let enc = opus_encoder_create(sampleRate, channels, opus_application_audio, opus_error)
    if opus_error != 0:
      raise newException(Exception, "Opus encoder creation failed with error: $opus_error")
    return enc

proc destroyEncoder(encoder: ptr cvoid) =
    opus_encoder_destroy(encoder)

proc encode(encoder: ptr cvoid, pcm: seq[int]): seq[byte] =
    ## Encode PCM samples to Opus frames
    var pcmPtr: ptr c_int = @pcm[0]
    var len = opus_encode(encoder, pcmPtr, length pcm, nil, 0, 0)
    if len < 0:
      raise newException(Exception, "Opus encode failed")
    result = newSeq[byte](len)
    let encodedLen = opus_encode(encoder, pcmPtr, length pcm, addr result[0], len, 0)
    if encodedLen < 0:
      raise newException(Exception, "Opus encode failed")
    return result

proc initDecoder(sampleRate: int = 48000, channels: int = 2): ptr cvoid =
    opus_error = 0
    let dec = opus_decoder_create(sampleRate, channels, opus_error)
    if opus_error != 0:
      raise newException(Exception, "Opus decoder creation failed with error: $opus_error")
    return dec

proc destroyDecoder(decoder: ptr cvoid) =
    opus_decoder_destroy(decoder)

proc decode(decoder: ptr cvoid, encoded: seq[byte]): seq[int] =
    ## Decode Opus frames to PCM samples
    var result = newSeq[int](opus_sampling_rate div 50)  ## 20ms frames
    var len = opus_decoder_decode(decoder, addr encoded[0], length encoded, addr result[0], opus_max_channels, 0)
    if len < 0:
      raise newException(Exception, "Opus decode failed")
    return result[0..<len]
