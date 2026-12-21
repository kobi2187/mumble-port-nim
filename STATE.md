# STATE

## Current milestone

M6 (nimxound core + Dummy + ALSA) done out of order; M1 closed; M2 wire layer NOT started in practice: committed drafts do not compile.

## Progress

- M0 complete: survey decisions appended to DECISIONS.md (supersede older
  OpenSSL-EVP / hand-written-protobuf drafts); ARCHITECTURE updated; packages
  `nimmumble/` and `nimxound/` scaffolded with nimble files, tests/config.nims,
  tests/tester.nim and passing smoke tests (debug).
- Walking skeleton: `tools/mumblecli.nim` (compile: `nim c tools/mumblecli.nim`)
  with `version`, `base64`, `hash`, and `spike list|NAME|all`; verified debug and
  release. Umbrella `nimmumble` re-exports implemented modules.
- M1 complete: all pure-Nim base utilities implemented and tested — `types`,
`endian`, `base64`, `hash`, `chacha20poly1305`, `crypt`, `cryptocb2` — all
passing debug, release, and danger modes.

## Todo (mirror of BACKLOG.md)

- [x] M0 decisions + scaffolding + compile spike
- [x] M1 base utilities (types/endian/base64/hash/crypt/chacha20poly1305/cryptocb2)
- [ ] M2 wire layer (protobuf_serialization + messages + Pack + PacketDataStream)
- [ ] M3 IP/Endpoint
- [ ] M4 Opus + Key/Cert
- [ ] M5 transport + loopback integration
- [ ] M6 nimxound core/Dummy/backends
- [ ] M7 docs/state/handoff

## Next

M2 wire layer: protobuf_serialization, messages, Pack, PacketDataStream;
then `nimxound` audio backends (ALSA/OSS/Pulse/PipeWire dynlib FFI wrappers,
Opus thin FFI wrapper); then IP/Endpoint/transport integration.

## nimxound (2026-12-21)

- Core `types`/`backend`/`engine`/`flux`, `dummy`, and `backends/alsa` implemented;
  `nimxound/tests/tester.nim` passes in debug and `-d:danger`; ALSA test clean
  under valgrind. Remaining backends (oss, pulse, sndio, pipewire, wasapi) PLANNED.
- Removed fabricated placeholder stubs `nimmumble/src/backends/*` (invented API,
  did not compile). nimmumble `message`/`pack`/`packetdatastream`/net skeletons
  are committed but verified NON-COMPILING (`nim check`: ip 35, endpoint 185, socket 44,
  monitor 1, tcp 39, udp 47, connection 43, peer 20, lib 7, pack 11,   message 22, opus 130, tls 2 errors). They look machine-generated pseudo-code; rewrite from
  upstream, test-first. ARCHITECTURE/BACKLOG statuses corrected.

- 2026-12-21: `packetdatastream.nim` rewritten and tested (replaces the non-compiling draft).
  nimxound: oss/pulse/sndio done (oss+sndio device paths unverified); pipewire + wasapi deferred
  (PipeWire dev headers absent here and its SPA pod builder is a large separate port; WASAPI needs Windows).
