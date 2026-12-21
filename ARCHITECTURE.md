# ARCHITECTURE (living map)

## 1. Module tree

### Package `nimmumble` (port of libmumble)

| Module | Responsibility | Status |
|---|---|---|
| `types.nim` | `Code`, `Version`, byte/string helpers | BUILT once verified |
| `endian.nim` | network/host byte swaps | BUILT once verified |
| `base64.nim` | upstream-compatible Base64 encode/decode | BUILT once verified |
| `hash.nim` | digest wrapper over nimcrypto (SHA2/SHA3/BLAKE2/etc.) | BUILT once verified |
| `crypt.nim` | cipher wrapper: nimcrypto AES modes/GCM + pure-Nim ChaCha20-Poly1305 | BUILT once verified |
| `cryptocb2.nim` | pure-Nim OCB2 on AES-128-ECB (nimcrypto), hardened | BUILT once verified |
| `protowire.nim` | Protobuf wire codec: `ProtoWriter`/`ProtoReader`, bounds-checked, sticky `ok` | BUILT (tested) |
| `message.nim` | Hand-written TCP message types over `protowire`: `msgType`/`encode`/`decode` per type, `TcpMessageType` ids. Ported: Version, Authenticate | PARTIAL (2 of 27 TCP types, tested against Google protobuf vectors; UDP types not started) |
| `packetdatastream.nim` | Bounded cursor + Mumble varint codec over `seq[byte]` (`initWriter`/`initReader`, `put`/`get`, sticky `ok`, `undersize`); iterative decode, 64-bit length checks | BUILT (tested: upstream cases + wire vectors + hostile input) |
| `pack.nim` | Wire framing only: TCP `encodeTcp` + incremental `TcpFramer` (u16 type + u32 len, big-endian, length cap checked at header time), UDP `encodeUdp`/`decodeUdp`. Payload bytes are opaque (no protobuf here) | BUILT (tested) |
| `protobuf_serialization` | proto2/proto3 behind `proto.nim`; manual msg decls with field-number comments | SPIKED - v0.6.2 spike confirmed; roundtrip + Mumble msg types sub-spikes |
| `key.nim` | OpenSSL EVP_PKEY wrapper | PLANNED (file does not exist) |
| `cert.nim` | OpenSSL X509 wrapper | PLANNED (file does not exist) |
| `opus.nim` | libopus dynamic FFI + upstream wrapper semantics | DRAFT - does not compile (130 errors in `nim check`, 2026-12-21); rewrite needed |
| `ip.nim` | pure Nim `IP` (IPv4/IPv6 address) | DRAFT - does not compile (35 errors in `nim check`, 2026-12-21); rewrite needed |
| `endpoint.nim` | pure Nim `Endpoint` (IP + port, sockaddr conversion) | DRAFT - does not compile (185 errors in `nim check`, 2026-12-21); rewrite needed |
| `lib.nim` | global init/deinit/version refcount | DRAFT - does not compile (7 errors in `nim check`, 2026-12-21); rewrite needed |
| `socket.nim` | POSIX socket wrapper helpers | DRAFT - does not compile (44 errors in `nim check`, 2026-12-21); rewrite needed |
| `monitor.nim` | poll/epoll readiness monitor + trigger | DRAFT - does not compile (1 errors in `nim check`, 2026-12-21); rewrite needed |
| `tcp.nim` | `SocketTCP` | DRAFT - does not compile (39 errors in `nim check`, 2026-12-21); rewrite needed |
| `udp.nim` | `SocketUDP` | DRAFT - does not compile (47 errors in `nim check`, 2026-12-21); rewrite needed |
| `tls.nim` | OpenSSL `SocketTLS` + explicit `CertVerifyPolicy` | DRAFT - does not compile (2 errors in `nim check`, 2026-12-21); rewrite needed |
| `connection.nim` | TLS connection read/write/process + feedback | DRAFT - does not compile (43 errors in `nim check`, 2026-12-21); rewrite needed |
| `peer.nim` | TCP accept/dispatch threads + UDP loop | DRAFT - does not compile (20 errors in `nim check`, 2026-12-21); rewrite needed |

### Package `nimxound` (port of libxound)

| Module | Responsibility | Status |
|---|---|---|
| `types.nim` | Backend/ErrorCode/Direction/BitFormat/Channel/Node/FluxConfig/feedback types, `validate`, `frameSize` | BUILT (tested) |
| `backend.nim` | `BackendImpl` vtable + registry (`registerBackend`, `backendExists`/name/version/init/deinit) | BUILT (tested) |
| `engine.nim` | `Engine` handle; nil/freed handles fail closed with `ecNull` | BUILT (tested) |
| `flux.nim` | `Flux` handle; same fail-closed rule | BUILT (tested) |
| `dummy.nim` | deterministic no-thread test backend, driven by `pump` (extension) | BUILT (tested) |
| `backends/alsa.nim` | ALSA via fixed-soname dynlib, threaded audio loop | BUILT (tested on `null` PCM, valgrind clean) |
| `backends/oss.nim` | OSS4 via POSIX fd/ioctl (constants from `<sys/soundcard.h>`); opt-in on Linux (`-d:withOss`), auto on FreeBSD | PARTIAL (helpers/failure paths tested; device path UNVERIFIED, no OSS hardware) |
| `backends/pulse.nim` | PulseAudio via fixed-soname dynlib + header-imported structs; opt-in `-d:withPulse` | BUILT (tested vs real server: playback of silence only; valgrind clean) |
| `backends/sndio.nim` | Sndio via fixed-soname dynlib + header-imported `sio_par`; opt-in `-d:withSndio`; no node enumeration (as upstream) | PARTIAL (helpers/failure paths tested; device path UNVERIFIED, no sndiod) |
| `backends/pipewire.nim` | PipeWire dynamic backend | PLANNED |
| `backends/wasapi.nim` | WASAPI (Windows) | PLANNED |

`node.nim` was dropped: `Node`/`Nodes` are value types, upstream's manual free is moot.

### Tools

| Module | Responsibility | Status |
|---|---|---|
| `tools/mumblecli.nim` | walking-skeleton CLI: package version, flag utilities, deterministic spike runner | BUILT |

## 2. Assembly plan

- `tools/mumblecli.nim` imports the umbrella `nimmumble` and `nimxound` modules
  via `tools/config.nims`; new spikes are added to its `spikeNames`/`runSpike`
  dispatch as modules land.
- `nimmumble` imports only its own modules + stdlib + nimcrypto + `protobuf_serialization`;
  native deps are isolated to `proto`/`message` (none at link time), `key`, `cert`, `tls`
  (OpenSSL), `opus` (libopus), `chacha20poly1305` (libsodium), `socket`/`monitor`
  (POSIX). Hash/AES/GCM/OCB2 are pure Nim (nimcrypto).
- `nimxound` core has no backend dependency: `backend.nim` holds `BackendImpl`
  vtable and asks backend modules for implementations; missing/unavailable backends
  return nil so `backendExists` is false. `engine`/`flux` operate purely on vtables.
- Examples and integration tests depend on both packages via `--path`.

## 3. Seams under tension

- Buffer/view types: Nim `seq[byte]`/`openArray[byte]` vs upstream `std::span`.
  APIs accept `openArray` where possible; ownership returns `seq[byte]`.
- Callback/threading model in `Connection`/`Peer`: upstream uses C++ `std::function`
  + `boost::thread`. Nim port uses closures + `std/threads` or `std/poll` loop;
  callback signatures may evolve as long as observable behavior (open/close/fail,
  timeouts, packs, UDP dispatch) matches.
- Audio backends may need per-backend internal state opaque outside module.

## 4. Drift log

- 2026-12-21: nimxound core/Dummy/ALSA built; `node.nim` folded into `types.nim`; backend
  selection is import-time registration instead of compile-time `HAS_*`. Fabricated
  stubs in `nimmumble/src/backends/` removed. nimmumble statuses corrected (key/cert
  never existed; opus draft broken; 13 committed nimmumble drafts verified non-compiling).
  See DECISIONS.md.

- 2026-12-19: Initial map created from SURVEY of upstream repos; Dummy backend
  added as port extension (see DECISIONS.md).
- 2026-12-19: Library survey closed. `protobuf_serialization` adopted behind `proto.nim`;
  `hash`/`crypt`/`cryptocb2` moved to pure Nim (nimcrypto + own ChaCha20-Poly1305);
  OpenSSL retained for TLS/X.509/keys; audio backends via direct FFI; security
  hardening policy recorded (see superseding DECISIONS.md entries). Packages scaffolded.
- 2026-12-19: Base64 now delegates codec to `std/base64`; added walking-skeleton
  CLI `tools/mumblecli.nim` and umbrella re-exports. ChaCha20-Poly1305 backend
  re-surveyed toward libsodium (nimsodium public API doesn't fit explicit nonces).
  See DECISIONS.md.
