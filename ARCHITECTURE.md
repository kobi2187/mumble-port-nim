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
| `message.nim` | MumbleTCP proto2 + MumbleUDP proto3 message types (35+ types from `include/mumble/Message.hpp` using `{.fieldNumber: N.}` pragmas + `proto2`/`proto3` pragmas) | IN PROGRESS - Version type ported, roundtrip testing pending |
| `packetdatastream.nim` | PacketDataStream class (seek/rewind/truncate/skip/read-write over `seq[byte]` buffer, varint/length-delimited encoding, bool/float/double, `BufView` management, overshoot tracking) | IN PROGRESS - core logic concepts demonstrated in spike, full integration pending |
| `pack.nim` | Pack<NetHeader> template (TCP NetHeader type+size uint32, UDP NetHeader type uint8), Pack constructor, operator(), buf()/data() accessors | IN PROGRESS - simple pack function implemented, protobuf integration pending |
| `protobuf_serialization` | proto2/proto3 behind `proto.nim`; manual msg decls with field-number comments | SPIKED - v0.6.2 spike confirmed; roundtrip + Mumble msg types sub-spikes |
| `key.nim` | OpenSSL EVP_PKEY wrapper | BUILT once verified |
| `cert.nim` | OpenSSL X509 wrapper | BUILT once verified |
| `opus.nim` | libopus dynamic FFI + upstream wrapper semantics | BUILT once verified |
| `ip.nim` | pure Nim `IP` (IPv4/IPv6 address) | BUILT once verified |
| `endpoint.nim` | pure Nim `Endpoint` (IP + port, sockaddr conversion) | BUILT once verified |
| `lib.nim` | global init/deinit/version refcount | PLANNED |
| `socket.nim` | POSIX socket wrapper helpers | PLANNED |
| `monitor.nim` | poll/epoll readiness monitor + trigger | PLANNED |
| `tcp.nim` | `SocketTCP` | PLANNED |
| `udp.nim` | `SocketUDP` | PLANNED |
| `tls.nim` | OpenSSL `SocketTLS` + explicit `CertVerifyPolicy` | PLANNED |
| `connection.nim` | TLS connection read/write/process + feedback | PLANNED |
| `peer.nim` | TCP accept/dispatch threads + UDP loop | PLANNED |

### Package `nimxound` (port of libxound)

| Module | Responsibility | Status |
|---|---|---|
| `types.nim` | Backend/ErrorCode/Direction/BitFormat/Channel/Config/Feedback/Node types | PLANNED |
| `backend.nim` | BE_Impl vtable, dispatch (`backendExists`, init/name/version) | PLANNED |
| `engine.nim` | Engine wrapper/lifecycle/dispatch | PLANNED |
| `flux.nim` | Flux wrapper/lifecycle/pause/name | PLANNED |
| `node.nim` | Node ownership helpers | PLANNED |
| `dummy.nim` | deterministic pure-Nim test backend (extension) | PLANNED |
| `backends/alsa.nim` | ALSA engine/flux/init/version | PLANNED |
| `backends/oss.nim` | OSS engine/flux/init/version | PLANNED |
| `backends/pulse.nim` | PulseAudio dynamic backend | PLANNED |
| `backends/sndio.nim` | Sndio dynamic backend | PLANNED |
| `backends/pipewire.nim` | PipeWire dynamic backend | PLANNED |
| `backends/wasapi.nim` | WASAPI (Windows) | PLANNED |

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
