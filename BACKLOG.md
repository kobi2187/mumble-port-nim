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
- [ ] Spike: verify nimcrypto API (SHA family, AES-ECB raw blocks, RNG).
- [ ] `types.nim` + `endian.nim` + tests.
- [ ] `base64.nim` + upstream TestBase64 vectors.
- [ ] `hash.nim` (nimcrypto backend) + upstream TestHash vectors.
- [ ] `crypt.nim` (nimcrypto AES/GCM + pure-Nim ChaCha20-Poly1305) + tests.
- [ ] `cryptocb2.nim` (AES-128-ECB OCB2 port, hardened) + tests.

## M2 — Wire layer (protobuf + Mumble messages + Pack + PacketDataStream)
- [ ] Spike: `protobuf_serialization` proto2/proto3 semantics (required,
      PBOption/defaults, unknown fields, oneof, nested/repeated messages).
- [ ] `packetdatastream.nim` + upstream TestPacketDataStream vectors.
- [ ] `message.nim` (MumbleTCP proto2 + MumbleUDP proto3 types) + tests.
- [ ] `pack.nim` (TCP/UDP headers, pack/unpack) + tests.

## M3 — IP / Endpoint (pure Nim)
- [ ] Spike: map ipxx semantics to Nim std/net + sockaddr helpers.
- [ ] `ip.nim` / `endpoint.nim` + tests.

## M4 — Opus + identity (Key/Cert) via mature libraries
- [ ] Spike: libopus.so.0 dynlib encode/decode roundtrip.
- [ ] `opus.nim` (safe wrapper over libopus) + tests.
- [ ] Spike: OpenSSL via Nim stdlib wrapper + minimal ext FFI for cert/key.
- [ ] `key.nim` / `cert.nim` + tests (PEM/DER/attributes/time/keys).

## M5 — Transport (sockets, monitor, TLS, Connection, Peer, lib)
- [ ] Spike: nonblocking OpenSSL loopback handshake with poll/selectors.
- [ ] `socket.nim` / `monitor.nim` / `tcp.nim` / `udp.nim` + tests.
- [ ] `tls.nim` (explicit verification policy, peer chain/fingerprint).
- [ ] `connection.nim` / `peer.nim` / `lib.nim`.
- [ ] Loopback integration test (TLS TCP + UDP voice/ping) and examples.

## M6 — nimxound (core + Dummy + system backends)
- [ ] Spike: compile/link ALSA minimal probe with available headers/lib.
- [ ] `types.nim`, `backend.nim`, `engine.nim`, `flux.nim`, `node.nim`.
- [ ] `dummy.nim` + core tests.
- [ ] `backends/alsa.nim` + tests (graceful skip without device).
- [ ] `backends/oss.nim`, `pulse.nim`, `sndio.nim`, `pipewire.nim`.
- [ ] `backends/wasapi.nim` structured (verification OPEN — needs Windows).

## M7 — Docs / state / handoff kept current
- [ ] Update ARCHITECTURE/DECISIONS/STATE/HANDOFF after each verified milestone.
