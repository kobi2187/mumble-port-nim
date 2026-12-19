## Base64 encoding and decoding (port of `libmumble`'s `Base64`).
##
## The codec itself comes from Nim's `std/base64`; this module adds the
## upstream buffer-size helpers and strict input validation.
##
## Deviations from upstream:
## - Input is validated strictly: non-alphabet characters (other than ASCII
##   whitespace, which is ignored), misplaced padding, missing padding, and
##   non-canonical trailing bits are rejected with `Base64Error` instead of
##   returning zero.
## - Callers cannot cause out-of-bounds writes: output buffers are checked.

import std/base64 as stdb64
import std/strutils

import ./types

type
  Base64Error* = object of ValueError
    ## Raised when Base64 input is malformed or an output buffer is too small.

const
  alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

func isWhitespace(b: byte): bool {.inline.} =
  b in [byte(' '), byte('\t'), byte('\r'), byte('\n')]

func encodedSize*(inLen: int): int =
  ## Size of the output buffer needed by `encodeInto`, including the trailing
  ## NUL terminator. Matches upstream `Base64::encode({}, in)`.
  if inLen < 0:
    raise newException(Base64Error, "negative input length")
  4 * ((inLen + 2) div 3) + 1

func decodedSize*(inLen: int): int =
  ## Upper bound for decoded output size, matching upstream
  ## `Base64::decode({}, in)` (`inLen div 4 * 3`).
  if inLen < 0:
    raise newException(Base64Error, "negative input length")
  (inLen div 4) * 3

proc encode*(data: openArray[byte]): string =
  ## Encode `data` as padded standard Base64 (no trailing NUL).
  stdb64.encode(data)

proc encode*(data: string): string =
  ## Encode the raw bytes of `data` as padded standard Base64.
  stdb64.encode(data)

proc encodeInto*(outBuf: var openArray[byte], input: openArray[byte]): int =
  ## Encode `input` into `outBuf` and append a NUL terminator.
  ##
  ## Returns the number of bytes written including the NUL terminator, matching
  ## upstream's `Base64::encode` convention (callers subtract one for the text
  ## length). Raises `Base64Error` if `outBuf` is too small.
  let text = encode(input)
  let needed = text.len + 1
  if outBuf.len < needed:
    raise newException(Base64Error, "output buffer too small")
  for i in 0 ..< text.len:
    outBuf[i] = byte(ord(text[i]))
  outBuf[text.len] = 0'u8
  needed

proc normalizedInput(input: openArray[byte]): string =
  ## Drop ASCII whitespace and check alphabet and padding placement.
  result = newStringOfCap(input.len)
  for b in input:
    if isWhitespace(b):
      continue
    let c = char(b)
    if c != '=' and alphabet.find(c) < 0:
      raise newException(Base64Error, "invalid base64 character")
    result.add(c)
  if (result.len and 3) != 0:
    raise newException(Base64Error, "base64 length is not a multiple of 4")
  var dataLen = result.len
  while dataLen > 0 and result[dataLen - 1] == '=':
    dec dataLen
  if result.len - dataLen > 2:
    raise newException(Base64Error, "misplaced base64 padding")
  if '=' in result.toOpenArray(0, dataLen - 1):
    raise newException(Base64Error, "misplaced base64 padding")

func symbolValue(c: char): int =
  alphabet.find(c)

proc checkCanonical(input: string) =
  ## Reject non-canonical encodings whose unused trailing bits are set.
  if input.len == 0:
    return
  if input[^1] == '=':
    let dataLen = input.len - 1 - int(input[^2] == '=')
    let unusedMask = if input[^1] == '=' and input[^2] == '=': 0x0F else: 0x03
    if (symbolValue(input[dataLen - 1]) and unusedMask) != 0:
      raise newException(Base64Error, "non-canonical base64 trailing bits")

proc decodeInto*(outBuf: var openArray[byte], input: openArray[byte]): int =
  ## Decode strict Base64 `input` into `outBuf`.
  ##
  ## Returns the number of bytes written (`0` for empty input). Raises
  ## `Base64Error` on malformed input or if `outBuf` is too small.
  let normalized = normalizedInput(input)
  if normalized.len == 0:
    return 0
  checkCanonical(normalized)
  let text = try:
    stdb64.decode(normalized)
  except ValueError as exc:
    raise newException(Base64Error, exc.msg)
  if outBuf.len < text.len:
    raise newException(Base64Error, "output buffer too small")
  for i in 0 ..< text.len:
    outBuf[i] = byte(ord(text[i]))
  text.len

proc decode*(input: openArray[byte]): seq[byte] =
  ## Decode strict Base64 `input` and return the decoded bytes.
  ##
  ## Raises `Base64Error` on malformed input.
  let maxLen = (input.len div 4 + 1) * 3
  result = newSeq[byte](maxLen)
  let written = decodeInto(result, input)
  result.setLen(written)

proc decode*(outBuf: var openArray[byte], input: openArray[byte]): int {.inline.} =
  ## Decode strict Base64 `input` into `outBuf` (alias of `decodeInto`).
  decodeInto(outBuf, input)

proc decode*(input: string): seq[byte] =
  ## Decode strict Base64 `input` (as raw ASCII bytes).
  decode(toBytes(input))
