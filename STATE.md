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
- M1 partial: `types`, `endian`, `base64` (stdlib codec + validation; upstream +
  regression tests), `hash` (nimcrypto/checksums; upstream vectors) passing debug.
- Spikes verified: protobuf_serialization proto2/proto3; Nim 2.3.1 with local
  packages; OpenSSL EVP cipher names/lengths (AES modes/GCM/ChaCha20-Poly1305);
  libsodium RFC 8439 ChaCha20-Poly1305 IETF vector + truncated-tag probe.

## Todo (mirror of BACKLOG.md)

- [x] M0 decisions + scaffolding + compile spike
- [ ] M1 base utilities (types/endian/base64/hash/crypt/ChaCha20-Poly1305/OCB2)
- [ ] M2 wire layer (protobuf_serialization + messages + Pack + PacketDataStream)
- [ ] M3 IP/Endpoint
- [ ] M4 Opus + Key/Cert
- [ ] M5 transport + loopback integration
- [ ] M6 nimxound core/Dummy/backends
- [ ] M7 docs/state/handoff

## Next

M1 remaining: `chacha20poly1305.nim` (thin libsodium FFI wrapper, explicit
12-byte nonce, 1..16-byte tag truncation support), `crypt.nim` (nimcrypto AES
modes/GCM + libsodium ChaCha20-Poly1305), `cryptocb2.nim` (OCB2 hardened),
with tests (upstream vectors + RFC/NIST) and regression tests; register `crypt`
and `ocb2` spikes in `tools/mumblecli.nim`.
