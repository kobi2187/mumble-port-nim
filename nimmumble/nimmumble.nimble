# Package
version       = "0.1.0"
author        = "mumble_port contributors"
description   = "Pure-Nim port of mumble-voip/libmumble (Mumble protocol, crypto, transport, Opus)"
license       = "BSD-3-Clause"
srcDir        = "src"
skipDirs      = @["tests"]

# Dependencies
requires "nim >= 2.2.6",
         "checksums >= 0.2.1",
         "nimcrypto >= 0.6.2",
         "protobuf_serialization >= 0.6.2"

task test, "Run all tests":
  exec "nim c -r tests/tester.nim"
  exec "nim c -d:release -r tests/tester.nim"
  exec "nim c -d:danger -r tests/tester.nim"
