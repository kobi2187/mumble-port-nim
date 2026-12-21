# STATE

## Current milestone

M1 — nimmumble base utilities (pure Nim + nimcrypto). M0 closed.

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
