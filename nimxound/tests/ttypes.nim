import std/assertions

import nimxound/types

block error_codes:
  doAssert ord(ecGeneric) == -1
  doAssert ord(ecOk) == 0
  doAssert ord(ecPermission) == 8
  doAssert text(ecOk) == "CROSSAUDIO_EC_OK"
  doAssert text(ecPermission) == "CROSSAUDIO_EC_PERMISSION"

block direction_and_bitformat:
  doAssert ord(dirNone) == 0 and ord(dirBoth) == 3
  doAssert text(dirOut) == "CROSSAUDIO_DIR_OUT"
  doAssert text(bfFloat) == "CROSSAUDIO_BF_FLOAT"

block channel_values_match_upstream:
  doAssert ord(chUnknown) == 0
  doAssert ord(chMono) == 2
  doAssert ord(chFrontLeft) == 3
  doAssert ord(chBottomRightCenter) == 37
  doAssert channelNum == 64

block backend_values:
  doAssert ord(bkDummy) == 0 and ord(bkAlsa) == 1 and ord(bkPipeWire) == 7

block frame_size:
  var c = FluxConfig(sampleBits: 16, channels: 2)
  doAssert frameSize(c) == 4
  c.sampleBits = 24 # 24-bit samples travel in 32-bit containers (as upstream)
  doAssert frameSize(c) == 8
  c.sampleBits = 32
  c.channels = 1
  doAssert frameSize(c) == 4
  c.sampleBits = 0
  doAssert frameSize(c) == 0

block validate_rejects_unsafe_configs:
  var c = FluxConfig(direction: dirOut, bitFormat: bfIntegerSigned,
                     sampleBits: 16, sampleRate: 48000, channels: 2)
  doAssert validate(c) == ecOk
  var b = c; b.direction = dirBoth
  doAssert validate(b) == ecGeneric
  b = c; b.direction = dirNone
  doAssert validate(b) == ecGeneric
  b = c; b.channels = 0
  doAssert validate(b) == ecNegotiate
  b = c; b.channels = 65
  doAssert validate(b) == ecNegotiate
  b = c; b.channels = 255
  doAssert validate(b) == ecNegotiate
  b = c; b.sampleRate = 0
  doAssert validate(b) == ecNegotiate
  b = c; b.sampleRate = high(uint32)
  doAssert validate(b) == ecNegotiate
  b = c; b.sampleBits = 12
  doAssert validate(b) == ecNegotiate
  b = c; b.bitFormat = bfNone
  doAssert validate(b) == ecNegotiate
  b = c; b.bitFormat = bfFloat; b.sampleBits = 16
  doAssert validate(b) == ecNegotiate
  b = c; b.bitFormat = bfFloat; b.sampleBits = 32
  doAssert validate(b) == ecOk
