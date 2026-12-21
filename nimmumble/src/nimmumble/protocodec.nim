## Generic protobuf (proto2) codec for plain Nim objects.
##
## Message types tag each field with its number, `{.pb: N.}`, and this module
## derives `encodeFields`/`decodeFields` from the tags:
##
## - `Option[T]` is written only when set; every other singular field is always
##   written. A field absent on the wire keeps its default from the type.
## - `{.required.}`: decoding fails when the field is missing, as in protobuf.
## - `{.packedList.}`: write the list packed. Both forms are always accepted.
## - `{.pbVersion: (v1, v2).}`: a `Version` spread over the legacy 32-bit and
##   the 64-bit field. v2 wins whenever present, whatever the order.
## - Unknown fields, and known ones with an unexpected wire type, are skipped;
##   the last duplicate wins; unknown enum values are ignored.

import std/[macros, options]
import ./[ip, protowire, types]

template pb*(number: int) {.pragma.}
template pbVersion*(numbers: (int, int)) {.pragma.}
template required*() {.pragma.}
template packedList*() {.pragma.}

proc encodeFields*[T: object](m: T): seq[byte]
proc decodeFields*[T: object](data: openArray[byte], m: var T): bool

# ---- writing ----------------------------------------------------------------

type Scalar = bool | int32 | uint32 | uint64 | float32

func toVarint[T](v: T): uint64 =
  when T is int32: cast[uint64](int64(v)) # sign-extended, as protobuf does
  elif T is bool or T is enum: uint64(ord(v))
  else: uint64(v)

proc put[T](w: var ProtoWriter, n: uint32, v: T) =
  when T is Option:
    if v.isSome: w.put(n, v.get)
  elif T is string: w.putString(n, v)
  elif T is seq[byte]: w.putBytes(n, v)
  elif T is seq:
    for x in v: w.put(n, x)
  elif T is IpAddress: w.putBytes(n, v.toV6Bytes)
  elif T is float32: w.putFloat(n, v)
  elif T is object: w.putBytes(n, encodeFields(v))
  else: w.putVarint(n, toVarint(v))

proc putPacked(w: var ProtoWriter, n: uint32, v: seq[uint32]) =
  if v.len == 0: return
  var body = initProtoWriter()
  for x in v: body.putRawVarint(x)
  w.putBytes(n, body.bytes)

func versionOf(v: Version | Option[Version]): Option[Version] =
  ## An optional version is only sent when valid, as upstream.
  when v is Option:
    if v.isSome and v.get.isValid: v else: none(Version)
  else: some(v)

proc encodeFields*[T: object](m: T): seq[byte] =
  var w = initProtoWriter()
  for name, v in fieldPairs(m):
    when v.hasCustomPragma(pbVersion):
      let ver = versionOf(v)
      if ver.isSome: w.putVarint(uint32(v.getCustomPragmaVal(pbVersion)[0]), ver.get.blob32)
    elif v.hasCustomPragma(packedList): w.putPacked(uint32(v.getCustomPragmaVal(pb)), v)
    else: w.put(uint32(v.getCustomPragmaVal(pb)), v)
  # version_v2 has the highest number in every message that carries one, so
  # writing it last keeps fields in ascending order.
  for name, v in fieldPairs(m):
    when v.hasCustomPragma(pbVersion):
      let ver = versionOf(v)
      if ver.isSome: w.putVarint(uint32(v.getCustomPragmaVal(pbVersion)[1]), ver.get.blob64)
  w.bytes

# ---- reading ----------------------------------------------------------------

func fromVarint[T](v: uint64, dst: var T) =
  when T is bool: dst = v != 0
  elif T is enum:
    if v <= uint64(ord(high(T))): dst = T(v) # unknown values are ignored
  elif T is int32: dst = cast[int32](uint32(v and 0xFFFF_FFFF'u64))
  elif T is uint32: dst = uint32(v and 0xFFFF_FFFF'u64)
  else: dst = v

proc read[T](r: var ProtoReader, wt: WireType, dst: var T): bool =
  ## False, with nothing consumed, when `wt` does not suit `T`.
  when T is Option:
    var v = if dst.isSome: dst.get else: default(typeof(dst.get))
    result = r.read(wt, v)
    if result: dst = some(v)
  elif T is seq[byte]:
    result = wt == wtLen
    if result: dst = r.lenDelimited()
  elif T is string:
    result = wt == wtLen
    if result: dst = asString(r.lenDelimited())
  elif T is seq:
    type E = typeof(dst[0])
    when E is Scalar:
      if wt == wtLen:
        var p = initProtoReader(r.lenDelimited())
        while p.ok and p.remaining > 0:
          var e: E
          discard p.read(when E is float32: wtFixed32 else: wtVarint, e)
          dst.add e
        if not p.ok: r.fail()
        return true
    var e = default(E)
    result = r.read(wt, e)
    if result: dst.add e
  elif T is IpAddress:
    result = wt == wtLen
    if result:
      let ip = ipFromBytes(r.lenDelimited())
      if ip.isSome: dst = ip.get else: r.fail()
  elif T is float32:
    result = wt == wtFixed32
    if result: dst = r.float32Value()
  elif T is object:
    result = wt == wtLen
    if result and not decodeFields(r.lenDelimited(), dst): r.fail()
  else:
    result = wt == wtVarint
    if result: fromVarint(r.varint(), dst)

proc decodeFields*[T: object](data: openArray[byte], m: var T): bool =
  ## Merges the encoded fields into `m`; false (and `m` unspecified) when
  ## malformed. Nesting depth is bounded by the type, never by the input.
  var
    r = initProtoReader(data)
    field: uint32
    wt: WireType
    seen: set[0 .. 63]
  while r.next(field, wt):
    var consumed = false
    for name, v in fieldPairs(m):
      when v.hasCustomPragma(pbVersion):
        const (v1, v2) = v.getCustomPragmaVal(pbVersion)
        if wt == wtVarint and field == uint32(v1):
          let ver = versionFromBlob32(uint32(r.varint() and 0xFFFF_FFFF'u64))
          if v2 notin seen:
            when v is Option: v = some(ver) else: v = ver
          consumed = true
        elif wt == wtVarint and field == uint32(v2):
          let ver = versionFromBlob64(r.varint())
          when v is Option: v = some(ver) else: v = ver
          consumed = true
      else:
        if not consumed and field == uint32(v.getCustomPragmaVal(pb)):
          consumed = r.read(wt, v)
    if not consumed: r.skip(wt)
    elif field <= 63: seen.incl int(field)
  if not r.ok: return false
  for name, v in fieldPairs(m):
    when v.hasCustomPragma(required):
      if v.getCustomPragmaVal(pb) notin seen: return false
  true
