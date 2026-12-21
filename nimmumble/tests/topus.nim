## Port of upstream TestOpus plus signal fidelity, settings and bad input.
import std/[assertions, dynlib, math]

if loadLib("libopus.so.0") == nil:
  echo "SKIP: libopus unavailable"
  quit 0

import nimmumble/[opus, types]

const frameSizes = [120, 240, 480, 960, 1920, 2880] # 2.5 .. 60 ms at 48 kHz

proc roundtrip[T: Sample](channels: int) = # upstream test
  var d: OpusDecoder
  var e: OpusEncoder
  doAssert d.init(channels) == Success and e.init(channels) == Success
  var packet = newSeq[byte](4000)
  for _ in 0 ..< 100:
    for frames in frameSizes:
      let pcm = newSeq[T](frames * channels)
      var output = newSeq[T](frames * channels)
      let n = e.encode(pcm, packet)
      doAssert n > 0
      doAssert d.decode(packet.toOpenArray(0, n - 1), output) == output.len

for channels in 1 .. 2:
  roundtrip[float32](channels)
  roundtrip[int16](channels)

block tone_survives: # silence alone would not notice a broken decode
  var d: OpusDecoder
  var e: OpusEncoder
  doAssert d.init(1) == Success and e.init(1, preset = opAudio) == Success
  doAssert e.setBitrate(64000) and e.bitrate == 64000
  var packet = newSeq[byte](4000)
  var energy, cross0, cross1: float
  for f in 0 ..< 50:
    var pcm, output = newSeq[float32](960)
    for i in 0 ..< 960: pcm[i] = float32(0.5 * sin(2 * PI * 440 * float(f * 960 + i) / 48000))
    let n = e.encode(pcm, packet)
    doAssert packetChannels(packet.toOpenArray(0, n - 1)) in 1 .. 2
    doAssert packetFrames(packet.toOpenArray(0, n - 1), 48000) == 960
    doAssert packetEncodedFrames(packet.toOpenArray(0, n - 1)) == 1
    doAssert packetFramesPerEncodedFrame(packet.toOpenArray(0, n - 1), 48000) == 960
    doAssert d.packetFrames(packet.toOpenArray(0, n - 1)) == 960
    doAssert d.decode(packet.toOpenArray(0, n - 1), output) == 960
    if f >= 10:
      for i in 0 ..< 960: # correlate with 440 Hz, any phase
        let w = 2 * PI * 440 * float(f * 960 + i) / 48000
        energy += output[i] * output[i]
        cross0 += output[i] * sin(w)
        cross1 += output[i] * cos(w)
  let count = 40.0 * 960
  let tone = 2 * (cross0 * cross0 + cross1 * cross1) / count # energy at 440 Hz
  doAssert tone / energy > 0.99
  doAssert abs(sqrt(2 * energy / count) - 0.5) < 0.02 # amplitude kept

block settings:
  var e: OpusEncoder
  doAssert e.init(2, 24000, opLowDelay) == Success
  doAssert e.sampleRate == 24000 and e.channels == 2 and e.preset == opLowDelay
  doAssert e.setPreset(opAudio) and e.preset == opAudio
  doAssert not e.setPreset(opUnknown)
  doAssert e.setVbr(false) and not e.usesVbr
  doAssert e.setVbr(true) and e.usesVbr
  doAssert e.setPhaseInversion(false) and not e.usesPhaseInversion
  doAssert e.setPhaseInversion(true) and e.usesPhaseInversion
  doAssert e.setBitrate(bitrateMax) and e.setBitrate(bitrateAuto)
  doAssert e.reset() == Success and not e.inDtx

block packet_loss:
  var d: OpusDecoder
  doAssert d.init(1) == Success
  var output = newSeq[float32](960)
  doAssert d.decode(newSeq[byte](0), output) == 960 # concealment

block bad_input:
  var d: OpusDecoder
  var e: OpusEncoder
  for ch in [-1, 0, 3, 255]: doAssert d.init(ch) == Invalid and e.init(ch) == Invalid
  for rate in [0'u32, 44100, uint32.high]: doAssert d.init(1, rate) == Invalid
  doAssert e.init(1, preset = opUnknown) == Invalid
  var buf: array[960, float32]
  var bytes: array[100, byte]
  doAssert not d.isInitialized and d.decode(bytes, buf) == 0 # uninitialised use
  doAssert e.encode(buf, bytes) == 0 and e.reset() == Init and e.sampleRate == 0
  doAssert d.init(1) == Success and e.init(2) == Success
  doAssert e.encode(buf.toOpenArray(0, 100), bytes) == 0 # odd length for stereo
  doAssert e.encode(buf.toOpenArray(0, 99), bytes) == 0  # not a legal duration
  var none: seq[byte]
  doAssert packetChannels(none) == 0 and packetFrames(none, 48000) == 0
  doAssert packetFrames(bytes, 0) == 0 # libopus would divide with it
  var small: array[10, float32]
  let ok = e.encode(newSeq[float32](1920), bytes)
  doAssert ok > 0 and d.decode(bytes.toOpenArray(0, ok - 1), small) == 0

block hostile_packets: # must return, never crash
  var d: OpusDecoder
  doAssert d.init(2) == Success
  var output = newSeq[int16](5760 * 2)
  var x = 1'u32
  for len in 1 .. 300:
    var p = newSeq[byte](len)
    for b in p.mitems:
      x = x * 1664525 + 1013904223
      b = byte(x shr 24)
    doAssert d.decode(p, output) in 0 .. output.len
