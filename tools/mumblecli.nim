## Walking-skeleton CLI for exercising `nimmumble` and `nimxound` spikes.
##
## Commands:
##   version                    show package versions
##   base64 encode|decode TEXT  run Base64 through the library
##   hash ALGO TEXT             print a digest as lowercase hex
##   spike list                 list available spike checks
##   spike NAME|all             run deterministic spike checks
##
## Compile from the repo root with `nim c tools/mumblecli.nim` (the adjacent
## `config.nims` adds both package `src/` directories to the search path).

import std/[os, strutils]

import nimmumble
import nimxound

type CliError = object of CatchableError

proc fail(msg: string) {.noreturn.} =
  raise newException(CliError, msg)

proc require(condition: bool, msg: string) =
  if not condition:
    fail(msg)

proc toHexLower(data: openArray[byte]): string =
  result = newString(data.len * 2)
  for i, b in data:
    result[i * 2] = toHex(b shr 4, 1)[0].toLowerAscii()
    result[i * 2 + 1] = toHex(b and 0x0F, 1)[0].toLowerAscii()

proc joinText(args: seq[string]): string =
  ## Use remaining arguments as text, or stdin when none are given.
  if args.len == 0:
    stdin.readAll()
  else:
    args.join(" ")

proc usage(): string =
  """
mumblecli — walking skeleton for the nimmumble/nimxound port

Usage:
  mumblecli version
  mumblecli base64 encode <text>       (or pipe text on stdin)
  mumblecli base64 decode <base64>
  mumblecli hash <algorithm> <text>    (or pipe text on stdin)
  mumblecli spike list
  mumblecli spike <name>
  mumblecli spike all
  mumblecli help
"""

proc spikeTypes() =
  require(ord(Code.Ssl) == -12, "Code.Ssl value changed")
  require(ord(Code.Disconnect) == 4, "Code.Disconnect value changed")
  require(text(Code.Success) == "Success", "Code.text mismatch")
  let v = initVersion(1'u16, 2'u16, 3'u16, 4'u16)
  require(blob64(v) == 0x0001_0002_0003_0004'u64, "Version blob64 mismatch")
  require(versionFromBlob64(blob64(v)) == v, "Version blob64 roundtrip failed")
  require(versionFromBlob32(blob32(v)) ==
    initVersion(1'u16, 2'u16, 3'u16, 0'u16), "Version blob32 mismatch")

proc spikeEndian() =
  require(swap(0x1234'u16) == 0x3412'u16, "swap16 failed")
  require(swap(0x0102_0304'u32) == 0x0403_0201'u32, "swap32 failed")
  require(swap(0x0102_0304_0506_0708'u64) ==
    0x0807_0605_0403_0201'u64, "swap64 failed")
  require(isBigEndian() != isLittleEndian(), "host endianness is inconsistent")
  require(toHost(toNetwork(0x1234'u16)) == 0x1234'u16, "u16 roundtrip failed")
  require(toHost(toNetwork(0x0102_0304'u32)) == 0x0102_0304'u32,
    "u32 roundtrip failed")
  require(toHost(toNetwork(0x0102_0304_0506_0708'u64)) ==
    0x0102_0304_0506_0708'u64, "u64 roundtrip failed")

proc spikeBase64() =
  let plain = "Hello World"
  let encoded = encode(plain)
  require(encoded == "SGVsbG8gV29ybGQ=", "Base64 encode mismatch")
  let decoded = decode(encoded)
  require(asString(decoded) == plain, "Base64 decode mismatch")
  var rejected = false
  try:
    discard decode("not!valid")
  except Base64Error:
    rejected = true
  require(rejected, "Base64 accepted malformed input")

proc spikeHash() =
  require(toHexLower(digest("SHA256", "abc")) ==
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "SHA256 vector mismatch")
  require(toHexLower(digest("SHA512", "abc")) ==
    "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a" &
    "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
    "SHA512 vector mismatch")
  require(toHexLower(digest("MD5", "")) ==
    "d41d8cd98f00b204e9800998ecf8427e", "MD5 vector mismatch")
  require(toHexLower(digest("SHA3-512", "abc")) ==
    "b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e" &
    "10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0",
    "SHA3-512 vector mismatch")

const spikeNames = ["types", "endian", "base64", "hash"]

proc runSpike(name: string) =
  case name
  of "types": spikeTypes()
  of "endian": spikeEndian()
  of "base64": spikeBase64()
  of "hash": spikeHash()
  else:
    fail("unknown spike '" & name & "' (use `mumblecli spike list`)")

proc runSpikeCommand(args: seq[string]) =
  if args.len != 1:
    fail("usage: mumblecli spike <name>|all|list")
  let target = args[0]
  if target == "list":
    for name in spikeNames:
      echo name
  elif target == "all":
    for name in spikeNames:
      runSpike(name)
      echo "[PASS] ", name
  else:
    runSpike(target)
    echo "[PASS] ", target

proc runBase64(args: seq[string]) =
  if args.len < 1:
    fail("usage: mumblecli base64 encode|decode <text>")
  let action = args[0]
  let text = joinText(args[1 .. ^1])
  case action
  of "encode":
    echo encode(text)
  of "decode":
    let decoded = decode(text)
    stdout.write(asString(decoded))
    if decoded.len == 0 or decoded[^1] != byte('\n'):
      stdout.write("\n")
  else:
    fail("unknown base64 action '" & action & "'")

proc runHash(args: seq[string]) =
  if args.len < 1:
    fail("usage: mumblecli hash <algorithm> <text>")
  let algorithm = args[0]
  let data = joinText(args[1 .. ^1])
  echo toHexLower(digest(algorithm, data))

proc main(): int =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["help", "-h", "--help"]:
    echo usage()
    return 0
  try:
    case args[0]
    of "version":
      echo "mumblecli nimmumble=" & nimmumbleVersion &
        " nimxound=" & nimxoundVersion
    of "base64":
      runBase64(args[1 .. ^1])
    of "hash":
      runHash(args[1 .. ^1])
    of "spike":
      runSpikeCommand(args[1 .. ^1])
    else:
      stderr.writeLine("unknown command: " & args[0])
      echo usage()
      return 2
  except CatchableError as exc:
    stderr.writeLine("error: " & exc.msg)
    return 1
  0

when isMainModule:
  quit(main())
