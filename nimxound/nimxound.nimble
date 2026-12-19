# Package
version       = "0.1.0"
author        = "mumble_port contributors"
description   = "Pure-Nim port of mumble-voip/libxound (CrossAudio backends, engines, flux, nodes)"
license       = "BSD-3-Clause"
srcDir        = "src"
skipDirs      = @["tests"]

# Dependencies
requires "nim >= 2.2.6"

task test, "Run all tests":
  exec "nim c -r tests/tester.nim"
  exec "nim c -d:release -r tests/tester.nim"
  exec "nim c -d:danger -r tests/tester.nim"
