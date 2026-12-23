# BACKLOG / Milestone todo

Working rule: for every milestone, run a small spike/PoC first to verify the
chosen library or upstream behavior, then write unit tests, then implement and
verify in debug/release. Only mark a box done after its test command passes.

## M0 — Survey closure, decisions, scaffolding
- [x] Record final survey decisions (protobuf, TLS/X.509, crypto, Opus, audio).
- [x] Scaffold `nimmumble/` and `nimxound/` (`src/`, `tests/config.nims`,
      `tests/tester.nim`, `tests/t*.nim`, `.nimble`).
- [x] Spike: compile+run `nimmumble` hello test with Nim 2.3.1 and local deps.
- [x] Walking-skeleton CLI `tools/mumblecli.nim` (`version`, `base64`, `hash`,
      extensible `spike list|NAME|all` runner) wired through umbrella packages.

## M1 — nimmumble base utilities (pure Nim + nimcrypto)
- [x] Spike: verify nimcrypto API (SHA family, AES-ECB raw blocks, RNG).
- [x] `types.nim` + `endian.nim` + tests.
- [x] `base64.nim` + upstream TestBase64 vectors.
- [x] `hash.nim` (nimcrypto/backend) + upstream TestHash vectors.
- [x] `crypt.nim` (nimcrypto AES/GCM + pure-Nim ChaCha20-Poly1305) + tests.
- [x] `cryptocb2.nim` (AES-128-ECB OCB2 port, hardened) + tests.

## M2 — Wire layer (protobuf + Mumble messages + Pack + PacketDataStream)
- [x] Spike: `protobuf_serialization` proto2/proto3 semantics (annotations supported,
      PBOption/defaults, unknown fields, oneof investigated; roundtrip via stream setup
      pending — library v0.6.2 confirms annotation pragmas work).
- [x] `packetdatastream.nim` (rewritten 2026-12-21, tested) — port `mumble::PacketDataStream` class: seek/rewind/truncate/skip/read-write over `seq[byte]` buffer, varint/length-delimited encoding, bool/float/double, `BufView` management, overshoot tracking. Supports both read and write directions.
- [x] `message.nim` (all TCP types), `udpmessage.nim`, over `protowire.nim` and `protocodec.nim`.
- [x] `pack.nim` (framing only; rewritten 2026-12-21) — Pack<NetHeader> template implemented: TCP NetHeader (type uint16 + size uint32) and UDP NetHeader (type uint8), pack function with header+payload layout, basic pack() operator. Protobuf message integration pending.

## M3 — IP / Endpoint (pure Nim)
- [x] Spike: map ipxx semantics to Nim std/net + sockaddr helpers.
- [x] `ip.nim` / `endpoint.nim` + tests.

## M4 — Opus + identity (Key/Cert) via mature libraries
- [x] Spike: libopus.so.0 dynlib encode/decode roundtrip.
- [x] `opus.nim` (safe wrapper over libopus) + tests.
- [x] Spike: OpenSSL via Nim stdlib wrapper + minimal ext FFI for cert/key.
- [x] `key.nim` / `cert.nim` + tests (PEM/DER/attributes/time/keys).

## M5 — Transport (sockets, monitor, TLS, Connection, Peer, lib)
- [x] Spike: nonblocking OpenSSL loopback handshake with poll/selectors.
- [x] `socket.nim` (TCP and UDP) + tests; upstream `Monitor` became `std/selectors` in `peer.nim`.
- [x] `tls.nim` (explicit verification policy, peer chain/fingerprint).
- [x] `connection.nim` / `peer.nim` (`lib` dropped: nothing to initialize).
- [x] `voicecrypt.nim`, `examples/{server,client}.nim`, loopback integration test (TLS + UDP voice/ping).

## M6 — nimxound (core + Dummy + system backends)
- [x] Spike: ALSA probe — `null` PCM gives a device-free deterministic test target.
- [x] `types.nim`, `backend.nim`, `engine.nim`, `flux.nim` (`node.nim` folded into `types.nim`).
- [x] `dummy.nim` + core tests.
- [x] `backends/alsa.nim` + tests (null PCM; graceful skip without libasound).
- [~] `backends/oss.nim` (done, device path unverified); [x] `pulse.nim`; [~] `sndio.nim` (device path unverified); [x] `pipewire.nim`.
- [~] `backends/wasapi.nim` (done; tested with Wine, not on Windows).

## M7 — Docs / state / handoff kept current
- [ ] Update ARCHITECTURE/DECISIONS/STATE/HANDOFF after each verified milestone.

## M8 — Beyond the port (OPEN)
- [x] Try the example client against a real Mumble server (1.5.517 on loopback: join, UDP, voice loopback).
- [ ] Try a real Mumble client against the example server.
- [ ] Pre-1.5 voice format, if servers older than 1.5 must work (upstream does not support them either).
- [x] Windows sockets (socket layer passes under Wine).
- [ ] Full nimmumble suite on real Windows, with OpenSSL and Opus DLLs.
- [ ] ChaCha20-Poly1305 through OpenSSL instead of libsodium (one dependency fewer; unblocks Windows).
- [ ] Run the WASAPI tests on real Windows.
