## Port of upstream TestLoopback on the Dummy backend: an input flux feeds a
## ring buffer that an output flux drains. Deterministic (driven by `pump`),
## so it never opens a real microphone.
import std/assertions

import nimxound

type Ring = object
  data: seq[byte]
  head, size: int

proc newRing(cap: int): Ring = Ring(data: newSeq[byte](cap))

proc push(r: var Ring, p: pointer, n: int): bool =
  ## False (and nothing written) when it would overflow.
  if r.size + n > r.data.len: return false
  let src = cast[ptr UncheckedArray[byte]](p)
  for i in 0 ..< n:
    r.data[(r.head + r.size + i) mod r.data.len] = src[i]
  r.size += n
  true

proc pop(r: var Ring, p: pointer, n: int): int =
  ## Bytes copied; the rest of `n` is zero-filled (underrun plays silence).
  let dst = cast[ptr UncheckedArray[byte]](p)
  let take = min(n, r.size)
  for i in 0 ..< take: dst[i] = r.data[(r.head + i) mod r.data.len]
  for i in take ..< n: dst[i] = 0
  r.head = (r.head + take) mod r.data.len
  r.size -= take
  take

var ring = newRing(1 shl 16)
var inBytes, outBytes, overflows: int

proc cfg(dir: Direction): FluxConfig =
  FluxConfig(direction: dir, bitFormat: bfIntegerSigned, sampleBits: 16,
             sampleRate: 48000, channels: 2)

proc onIn(d: var FluxData) =
  let n = int(d.frames) * 4
  if ring.push(d.data, n): inBytes += n else: inc overflows

proc onOut(d: var FluxData) =
  outBytes += ring.pop(d.data, int(d.frames) * 4)

let e = engineNew(bkDummy)
let fin = fluxNew(e)
let fout = fluxNew(e)
var ci = cfg(dirIn)
var co = cfg(dirOut)
doAssert fluxStart(fin, ci, FluxFeedback(process: onIn)) == ecOk
doAssert fluxStart(fout, co, FluxFeedback(process: onOut)) == ecOk

for _ in 0 ..< 100:
  doAssert pump(fin, 480) == ecOk
  doAssert pump(fout, 480) == ecOk

doAssert overflows == 0
doAssert inBytes == 100 * 480 * 4
doAssert outBytes == inBytes # everything captured was played, nothing invented
doAssert ring.size == 0

doAssert fluxStop(fin) == ecOk
doAssert fluxStop(fout) == ecOk
doAssert fluxFree(fin) == ecOk
doAssert fluxFree(fout) == ecOk
doAssert engineFree(e) == ecOk
