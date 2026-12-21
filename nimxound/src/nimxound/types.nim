## Core CrossAudio types (port of `include/crossaudio/*.h`).
##
## Upstream's manual `Node`/`Nodes` ownership (`nodeFree`, `nodesFree`) is
## replaced by Nim value types, so there is no `node.nim`.
##
## Hardening over upstream: `validate` rejects configurations whose sizes would
## later drive buffer allocation in a backend (rate, channels, sample width).

import std/math

const
  channelNum* = 64
    ## Capacity of `FluxConfig.position`.
  defaultNode* = ""
    ## `FluxConfig.node` value that selects the backend's default device.
  maxSampleRate* = 768_000'u32

type
  Backend* = enum
    bkDummy, bkAlsa, bkOss, bkWasapi, bkCoreAudio, bkPulseAudio, bkSndio,
    bkPipeWire

  ErrorCode* = enum
    ecGeneric = -1, ecOk, ecNegotiate, ecNull, ecInit, ecBusy, ecLibrary,
    ecSymbol, ecConnect, ecPermission

  Direction* = enum
    dirNone, dirIn, dirOut, dirBoth

  BitFormat* = enum
    bfNone, bfIntegerSigned, bfIntegerUnsigned, bfFloat

  Channel* = enum
    chUnknown = 0, chMono = 2, chFrontLeft, chFrontRight, chFrontCenter, chLfe,
    chSideLeft, chSideRight, chFrontLeftCenter, chFrontRightCenter,
    chRearCenter, chRearLeft, chRearRight, chTopCenter, chTopFrontLeft,
    chTopFrontCenter, chTopFrontRight, chTopRearLeft, chTopRearCenter,
    chTopRearRight, chRearLeftCenter, chRearRightCenter, chFrontLeftWide,
    chFrontRightWide, chLfe2, chFrontLeftHigh, chFrontCenterHigh,
    chFrontRightHigh, chTopFrontLeftCenter, chTopFrontRightCenter,
    chTopSideLeft, chTopSideRight, chLeftLfe, chRightLfe, chBottomCenter,
    chBottomLeftCenter, chBottomRightCenter

  Node* = object
    id*: string
    name*: string
    direction*: Direction

  FluxConfig* = object
    node*: string
    direction*: Direction
    bitFormat*: BitFormat
    sampleBits*: uint8
    sampleRate*: uint32
    channels*: uint8
    position*: array[channelNum, Channel]

  FluxData* = object
    ## One buffer handed to the `process` callback. For output the callback
    ## fills `frames` frames; setting `frames = 0` or `data = nil` makes the
    ## backend play silence. For input `data` is valid only during the call.
    data*: pointer
    frames*: uint32

  EngineFeedback* = object
    nodeAdded*: proc (node: Node)
    nodeRemoved*: proc (node: Node)

  FluxFeedback* = object
    process*: proc (data: var FluxData)

func text*(ec: ErrorCode): string =
  case ec
  of ecGeneric: "CROSSAUDIO_EC_GENERIC"
  of ecOk: "CROSSAUDIO_EC_OK"
  of ecNegotiate: "CROSSAUDIO_EC_NEGOTIATE"
  of ecNull: "CROSSAUDIO_EC_NULL"
  of ecInit: "CROSSAUDIO_EC_INIT"
  of ecBusy: "CROSSAUDIO_EC_BUSY"
  of ecLibrary: "CROSSAUDIO_EC_LIBRARY"
  of ecSymbol: "CROSSAUDIO_EC_SYMBOL"
  of ecConnect: "CROSSAUDIO_EC_CONNECT"
  of ecPermission: "CROSSAUDIO_EC_PERMISSION"

func text*(d: Direction): string =
  case d
  of dirNone: "CROSSAUDIO_DIR_NONE"
  of dirIn: "CROSSAUDIO_DIR_IN"
  of dirOut: "CROSSAUDIO_DIR_OUT"
  of dirBoth: "CROSSAUDIO_DIR_BOTH"

func text*(bf: BitFormat): string =
  case bf
  of bfNone: "CROSSAUDIO_BF_NONE"
  of bfIntegerSigned: "CROSSAUDIO_BF_INTEGER_SIGNED"
  of bfIntegerUnsigned: "CROSSAUDIO_BF_INTEGER_UNSIGNED"
  of bfFloat: "CROSSAUDIO_BF_FLOAT"

func frameSize*(c: FluxConfig): int =
  ## Bytes per frame. Samples travel in power-of-two containers (24-bit
  ## audio occupies 32 bits), as upstream's `bit_ceil(sampleBits) / 8`.
  if c.sampleBits == 0: return 0
  nextPowerOfTwo(int(c.sampleBits)) div 8 * int(c.channels)

func validate*(c: FluxConfig): ErrorCode =
  ## `ecOk` when the config is safe to hand to a backend. Direction must be
  ## exactly in or out; format, width, rate and channel count must be sane.
  if c.direction notin {dirIn, dirOut}: return ecGeneric
  if c.channels < 1 or int(c.channels) > channelNum: return ecNegotiate
  if c.sampleRate < 1 or c.sampleRate > maxSampleRate: return ecNegotiate
  case c.bitFormat
  of bfNone: return ecNegotiate
  of bfIntegerSigned, bfIntegerUnsigned:
    if c.sampleBits notin {8'u8, 16, 24, 32}: return ecNegotiate
  of bfFloat:
    if c.sampleBits notin {32'u8, 64}: return ecNegotiate
  ecOk
