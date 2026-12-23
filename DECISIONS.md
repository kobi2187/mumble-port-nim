# DECISIONS (append-only)

## 2026-12-19 — Project decomposition and boundaries

**Status:** Accepted (draft for implementation).

Split the port into two independent Nim packages mirroring the upstream libraries,
plus tests/examples:

- `nimmumble/` — port of libmumble. Submodules: base utilities (types/endian/base64/
  hash/crypt/cryptocb2), identity/FFI (key/cert/opus), wire layer (ip/endpoint/
  protobuf/message/pack/packetdatastream), transport (socket/monitor/tcp/udp/tls/
  connection/peer), `lib`.
- `nimxound/` — port of libxound. Submodules: types, backend vtable/dispatch,
  engine, flux, node, dummy backend, platform backends (`backends/alsa`, `oss`,
  `pulse`, `sndio`, `pipewire`, `wasapi`).
- Tests live beside each package; examples reproduce upstream usage patterns.

Rationale: matches upstream dependency direction, keeps each package independently
testable, and puts all native FFI behind narrow internal modules.

## 2026-12-19 — SURVEY: protocol serialization (protobuf)

**Examined:**
- Upstream `libmumble/src/Pack.cpp` + generated protobuf C++ (`protoc` required).
- `protobuf` (PMunch/protobuf-nim): pure Nim, macro-based, supports proto2/3.
- `nimproto3` / `nimpb` / `nimpb_protoc`: rely on `protoc` or C++ runtime.
- `protobuf_serialization`: heavier dependency, less direct control over exact
  presence/default semantics used by `Pack.cpp`.

**Decision:** Build a small pure-Nim protobuf wire reader/writer in
`nimmumble/protobuf.nim` and hand-map the static Mumble schemas (27 TCP, 2 UDP
message types) in `message.nim`/`pack.nim`.

**Why:** No `protoc` installed; user requires network protocol pure Nim; the
schema is fixed and small; exact upstream field-number/wire-type/presence behavior
is directly auditable next to `MumbleTCP.proto`/`MumbleUDP.proto`. Rejected pulling
generated code or a C++ runtime; rejected macro package because it adds a dependency
for a static schema and risks subtle proto2 presence/default differences. Reversible:
wire codec is isolated behind `encode`/`decode` procs.

## 2026-12-19 — SURVEY: crypto and hashing (OpenSSL FFI)

**Examined:** OpenSSL 3 (`libcrypto.so.3`, `libssl.so.3`, dev headers present),
Nim stdlib (`std/sha1`, `std/md5`, no SHA-256/AES/TLS/X509), pure-Nim crypto
packages (`nimcrypto`, etc.).

**Decision:** Adopt OpenSSL via hand-written FFI for `Hash` (EVP_MD), `Crypt`
(EVP_CIPHER incl. AES-GCM), AES block primitive used by OCB2, `Cert`/`Key`
(X509/PEM/EVP_PKEY), and TLS (`SSL_*`). Keep OCB2 mode composition, Base64, and
protocol logic in pure Nim.

**Why:** OpenSSL is the upstream dependency, is mature and installed, and gives
identical behavior/test vectors. Primitive calls stay behind `hash.nim`,
`crypt.nim`, `cert.nim`, `key.nim`, `tls.nim`; OCB2 composition is Nim.

## 2026-12-19 — SURVEY: Opus (libopus dynamic FFI)

**Examined:** upstream `libmumble/src/Opus.cpp` wraps `libopus`; runtime
`libopus.so.0` present, dev headers/symlink absent.

**Decision:** Adopt libopus via `std/dynlib` FFI (`libopus.so.0`, fallback
`libopus.so`/`libopus.0.dylib`/`opus.dll`) with Nim `Opus` wrapper implementing all
upstream logic (presets, DTX/phase inversion/VBR, packet inspection helpers).

**Why:** Reimplementing Opus would be enormous and violate "leverage mature libs";
dynamic loading matches upstream's zero-build-dependency portability and works
without `libopus.so` dev symlink. Isolated behind `opus.nim`.

## 2026-12-19 — SURVEY: IP/Endpoint handling

**Examined:** upstream depends on `ipxx` (header-only C++ wrapper around
sockaddr storage, IPv4/IPv6, scopes, subnet masks). Nim stdlib has `std/net`
(high-level, no direct sockaddr storage/scope semantics) and `std/nativesockets`
(low-level). No mature standalone Nim package matching full API found in nimble
search.

**Decision:** Build pure-Nim `ip.nim`/`endpoint.nim` porting `ipxx` value semantics
(IPv4/IPv6 union, ports, scopes, family/sockaddr conversion, wildcard/loopback,
subnet/mask helpers actually used). Use Nim stdlib where suitable for address
parsing/formatting.

**Why:** Small, stable surface (~900 lines upstream incl. unused extras), pure Nim
requirement for protocol library, avoids C++ dep. Reversible behind `IP`/`Endpoint`
types.

## 2026-12-19 — SURVEY: Base64 / hashing / threading / audio transports

- **Base64:** implement upstream-compatible Base64 in pure Nim (upstream custom
  decoder semantics; verify against TestBase64 vectors) rather than relying on
  `std/base64` differences.
- **Threading/monitor:** use Nim `std/threads`/`std/locks` and POSIX `poll`/`epoll`
  wrapper (upstream has epoll/poll/wepoll abstraction). Isolated in `monitor.nim`,
  `peer.nim`, `connection.nim`.
- **Audio backends:** adopt system libraries through FFI: ALSA (link `-lasound`,
  headers present), PulseAudio/PipeWire/Sndio (dynamic loading via `std/dynlib`
  matching upstream), OSS (POSIX device/ioctl). Native headers for Pulse/PipeWire
  are absent/partial; declare minimal ABI structs/symbols as upstream does with its
  bundled 3rdparty headers.
- **Dummy backend:** upstream references `Dummy_Impl` only under `HAS_DUMMY`, but
  no implementation ships in the repo. We add a pure-Nim `Dummy` backend (virtual
  clock/processed frames, no hardware) enabled for deterministic tests, documented
  as a port extension.

## 2026-12-19 — Wire navigation

Working notes live in `ARCHITECTURE.md`; progress in `STATE.md`/`BACKLOG.md`.
Upstream references cloned under `/tmp/opencode/ref/{libmumble,libxound,ipxx}`.

## 2026-12-19 — REVISED SURVEY: protobuf (adopt `protobuf_serialization`)

**Status:** Supersedes the earlier draft "build a small wire codec" entry after
the completed survey and compile/run spike with Nim 2.3.1.

**Examined:**
- `PMunch/protobuf-nim` 0.5.4 (MIT, last push 2023-10): proto3 only, no
  optional/required; cannot decode MumbleTCP proto2.
- `YesDrX/nimproto3` (new, 5 stars), `oskaritimperi/nimpb` (2021, needs protoc),
  `nimpb_protoc` — too new, stale, or require `protoc`.
- `status-im/nim-protobuf-serialization` v0.6.2 (MIT/Apache-2.0, active 2026,
  Nim >= 2.2.6, pure Nim). deps: faststreams 0.6, npeg 1.3, serialization 0.5.5,
  stew 0.6.5, unittest2 0.3 (all pure Nim and already available).

**Spike results (installed locally with nimble, compiled with Nim 2.3.1):**
- proto2 `PBOption[default]` optional fields with explicit presence, `required`
  fields rejected when missing, default values returned when absent, packed and
  unpacked repeated fields, nested messages, `oneof` + oneof-based message
  merging, unknown fields skipped, proto3 implicit defaults and oneof.
- Enums require `{.ext.}` plus `import protobuf_serialization/std/enums`;
  `PBOption`'s generic parameter is the default *value* (e.g. `PBOption[0'i32]`,
  `PBOption[false]`, `PBOption[default(string)]`, `PBOption[default(MyEnum)]`).
- Library ships conformance/malformed/truncation tests and rejects invalid /
  truncated wire data with `ProtobufReadError`.

**Decision:** Adopt `protobuf_serialization` >= 0.6.2 as a nimble dependency.
Declare the static MumbleTCP proto2 and MumbleUDP proto3 message types manually
in `nimmumble/message.nim` next to field-number comments copied from the upstream
`.proto` files. Keep it behind `nimmumble/proto.nim` (`encode`/`decode` helpers
and error translation) so the dependency can be swapped without touching callers.

**Why reversed:** The earlier draft assumed no suitable library existed; in fact
the Status library supports all proto2/proto3 features Mumble needs and has
battle-tested malformed-input handling. Reusing it reduces bug surface versus
hand-writing a codec, keeps everything pure Nim, and avoids `protoc`/C++ runtime.
Reversible behind `proto.nim`.

## 2026-12-19 — REVISED SURVEY: hashing/ciphers (nimcrypto + pure Nim AEAD)

**Status:** Supersedes the earlier draft OpenSSL-EVP decision for `Hash`/`Crypt`
(OpenSSL remains the choice for X.509/TLS; see next entry).

**Examined:** `cheatfate/nimcrypto` (local 0.6.2, latest 0.7.3; pure Nim, MIT)
provides MD5/SHA1/SHA2/SHA3-Keccak/BLAKE2/RIPEMD160, AES (ECB/CBC/CFB/OFB/CTR/GCM
via `rijndael` + `bcmode`), Blowfish/Twofish, and OS CSPRNG (`sysrand`). No
ChaCha20-Poly1305 in 0.7.3. Nim stdlib has only MD5/SHA1 and wrappers for OpenSSL.

**Decision:**
- `hash.nim`: wrap nimcrypto contexts for upstream test names (SHA512, SHA3-512,
  BLAKE2b512) and common EVP-style digest names (MD5, SHA1, SHA224/256/384/512,
  SHA3-*, BLAKE2b/s); unsupported names return failure.
- `crypt.nim`: wrap nimcrypto AES modes with manual PKCS#7 padding (upstream
  padding toggle) and AES-GCM (no padding); implement ChaCha20-Poly1305 (RFC 8439)
  in pure Nim; support OpenSSL-style names (`AES-128/192/256-{ECB,CBC,CFB,OFB,CTR,
  GCM}`, `ChaCha20-Poly1305`), case-insensitive. Return `false`/`0` for unsupported
  names/operations instead of crashing.
- `cryptocb2.nim`: pure-Nim OCB2 composition using an AES-128-ECB block primitive
  from nimcrypto (no OpenSSL dependency).
- Randomness: stdlib/OS CSPRNG via nimcrypto `sysrand` (maps to getrandom/urandom).

**Why:** Pure Nim crypto keeps hash/cipher/crypto-composition behavior in-repo,
portable, and testable with NIST/RFC/upstream vectors; nimcrypto is mature and
already cached; OpenSSL EVP offers no advantage here and adds FFI surface.
ChaCha20-Poly1305 is small enough to own with RFC 8439 vectors (rejected
BearSSL C primitives for pure-Nim goal; rejected stale `nim-openssl-evp`).

## 2026-12-19 — SURVEY: TLS/X.509/key (OpenSSL 3 behind `TlsTransport` seam)

**Examined:** Nim stdlib `std/openssl` wrapper (present, links libssl/libcrypto),
Nim `std/net` SSL, `nim-bearssl` 0.2.5 (bundled BearSSL C, TLS 1.0–1.2 only,
raw x509 API with pluggable `br_x509_class`, no high-level cert API),
`status-im/nim-chronos` TLS stream (BearSSL, brings async runtime), `nimtls`
(2026, one commit, unproven), upstream libmumble (OpenSSL EVP/SSL/X509).

**Decision:** Use system OpenSSL 3 via the Nim stdlib `std/openssl` wrapper plus a
small internal FFI extension for X.509/PEM/key/verify-callback/fingerprint needs,
wrapped in `tls.nim` behind an internal transport seam. System OpenSSL 3 gives
TLS 1.3, matches upstream behavior and cert/key formats. Reject BearSSL as the
default because TLS 1.2-only and weak high-level cert/key ergonomics; keep seam so
it could be added later. Reject chronos/nimtls (async runtime mismatch / unproven).

**Security deviation from upstream:** upstream's `verifyCallback` always returns 1
(accepts any peer cert). Port exposes an explicit `CertVerifyPolicy`:
`cvMumbleCompat` (default; accept Mumble self-signed certs, record chain and
SHA-256 fingerprint for identity checks), `cvPinned` (require configured
fingerprint), `cvStrict` (CA/hostname verification via OpenSSL). Document that
`cvMumbleCompat` does not authenticate TLS peers by CA; identity relies on
certificate fingerprints/pinning. All policies expose peer chain/fingerprint.

## 2026-12-19 — SURVEY: audio backends (pure core + direct system FFI)

**Examined:** upstream libxound (engine/flux/node + ALSA/OSS/Pulse/Sndio/PipeWire/
WASAPI vtable backends), `beef331/miniaudio` 0.1.2 (MIT, futhark-generated
miniaudio wrapper; submodule uninitialized in checkout; high-level playback/capture
engine, not CrossAudio's engine/flux/node/filters model), `nimble` audio packages
(alsa 0.1.0 wrapper, sdl2), system runtime libs (asound, pulse, pipewire, sndio).

**Decision:** Keep the CrossAudio backend/engine/flux/node model in pure Nim.
Implement Linux backends as narrow modules: ALSA via direct FFI (link/header or
dynlib `libasound.so.2`), OSS via POSIX device/ioctl, PulseAudio/Sndio/PipeWire
via `std/dynlib` loading with minimal ABI declarations. Do not adopt miniaudio:
it does not expose libxound's engine/flux/node/filter semantics and cannot serve
as a drop-in backend for the ported API. Add pure-Nim Dummy backend extension for
deterministic tests (upstream ships no Dummy implementation).

## 2026-12-19 — SECURITY: port hardening and documented deviations

Upstream hazards found during reading, and the port's required handling:
- TLS peer verification disabled (`verifyCallback` returns 1) → explicit
  `CertVerifyPolicy` above; `cvMumbleCompat` is explicit, not silent.
- `CryptOCB2` is the legacy Mumble voice mode; upstream already includes the
  eprint 2019/311 counter-cryptanalysis workarounds. Port keeps OCB2 isolated in
  `cryptocb2.nim`, validates key/nonce/tag/out buffer lengths, uses constant-time
  tag comparison, rejects malformed/truncated inputs, and documents OCB2 as legacy.
- `setCert` ignores `SSL_add1_chain_cert` failures → check every OpenSSL return
  value and fail cleanly on chain/cert errors.
- Raw native handles (`handle()`) and `std::string_view` keys coupling public API
  to lifetimes → do not expose raw handles in public Nim API; use owned value
  types/Nim strings and explicit `openArray`/sink boundaries.
- Untrusted network/DER parsing: bounded lengths, checked integer conversions,
  no panics on malformed input; protobuf/truncation errors become exceptions or
  failed decode results at module boundaries.
- Ignored return values → check and propagate failures at API boundaries;
  document any intentional best-effort behavior.

All deviations from upstream API/behavior must be listed in module docs.

## 2026-12-19 — M0 scaffold and testing convention

Nimble packages `nimmumble` (`src/nimmumble.nim`, submodules under
`src/nimmumble/`) and `nimxound` (`src/nimxound.nim`, submodules/backends under
`src/nimxound/`). Tests per package under `tests/` with `tests/config.nims`
adding `../src`, block/`doAssert` tests named `t*.nim`, and auto-discovering
`tests/tester.nim`. Run debug, `-d:release`, `-d:danger` and ASan where unsafe
code/FFI is involved. Milestones tracked in BACKLOG.md; every milestone starts
with a small spike/PoC and only closes after tests pass.

## 2026-12-19 — Base64 stdlib reuse, libsodium survey, walking-skeleton CLI

- **Base64:** replaced hand-written codec internals with `std/base64`; keep only
  upstream buffer-size helpers and strict validation (`Base64Error`) in
  `base64.nim`, preserving upstream vectors/regression tests.
- **ChaCha20-Poly1305 / nimsodium:** examined `puffball1567/nimsodium` 0.2.4
  (high-level safe wrapper). Public API only exposes XChaCha20-Poly1305 with
  random nonces and 16-byte MAC; no explicit 12-byte IETF nonce or detached
  truncated tag (Mumble uses 3-byte tag prefixes), and raw bindings are private.
  Plan: thin direct libsodium FFI (`libsodium.so`, system package) exposing
  `crypto_aead_chacha20poly1305_ietf_*`, `crypto_stream_chacha20_ietf`, and
  Poly1305 for constant-time truncated-tag verification; keeps internal code
  small and reuses mature crypto. Spike verified RFC 8439 §2.8.2 vector and
  failure on tampered tag. Rejected hand-writing ChaCha20/Poly1305 primitives.
- **Walking skeleton:** added `tools/mumblecli.nim` + `tools/config.nims`, and
  re-exported implemented modules from `nimmumble.nim`. CLI has `version`,
  `base64`, `hash`, and `spike list|NAME|all` commands; spike checks use explicit
  runtime `require` (not compiled-out `doAssert`) so `-d:danger` builds still
  fail correctly. New milestone spikes register in the same dispatch.

## 2026-12-21 — nimxound core design, ALSA hardening

- **Registry by import** (`registerBackend`) replaces upstream's compile-time
  `HAS_*` macros; an unimported backend is absent, same observable `backendExists`.
  Rejected: backend.nim importing every backend (cycle: backends need the vtable type).
- **Value types over manual ownership:** `Node`/`Nodes` are `Node`/`seq[Node]`; `node.nim` dropped.
- **Fail closed:** every Engine/Flux entry point returns `ecNull` for nil or freed
  handles (upstream dereferences unconditionally). `validate(FluxConfig)` rejects
  rate/channel/width values before any backend sizes a buffer.
- **ALSA upstream defects fixed:** signed/unsigned compare on `avail_update`
  (error looked like "plenty of frames"); `m_halt` never reset (no restart);
  `string_view`s into freed hint strings (use-after-free) and null NAME deref in
  node listing; callback-controlled `frames` trusted for writes (now clamped).
- **Security:** fixed soname `libasound.so.2` only; `validNodeId` whitelist before
  `snd_pcm_open` (alsa-lib parses device names as config syntax); bounded
  `snd_pcm_wait` timeout so `stop` always joins; `pump` capped at 10 s of audio.
- **Honesty correction:** PORT_MAP marked all nimxound rows DONE and ARCHITECTURE
  marked key/cert/opus BUILT before they existed; the `nimmumble/src/backends/*`
  stubs were fabricated placeholders. All corrected/removed this session.

- **Draft audit (2026-12-21):** `nim check` on every uncommitted-to-tests nimmumble
  module showed none compile (see STATE.md). Committed as WIP in d1ea426; BACKLOG M2
  boxes and ARCHITECTURE statuses reverted to reflect that. Policy: a module is BUILT
  only after its tests pass; drafts stay marked DRAFT.

## 2026-12-21 — OSS backend

- OSS4 ioctl numbers/structs are `importc`'d from `<sys/soundcard.h>` rather than
  copied (encoding differs per OS). Linux's header is OSS3-only, so the backend is
  opt-in there (`-d:withOss`, OSS4 include path); `nimxound.nim` imports it on FreeBSD.
  Rejected: vendoring upstream's 2137-line OSS4 header (licence/size) and hand-coded ioctl numbers.
- Upstream defects fixed: unchecked `open` (ioctl on fd -1); ignored negotiated
  format/channels/rate (now `ecNegotiate`, rate reported via config); uninterruptible
  blocking `read`/`write` (now non-blocking + bounded `poll`); arbitrary node paths
  (now `/dev/` whitelist, no `..`); `strrchr(...)+1` null deref in node listing.
- **Unverified:** no OSS device on the dev machine; device streaming is untested.

## 2026-12-21 — PulseAudio backend

- **Foreign-thread rule (applies to Pipewire/Sndio too):** libpulse invokes callbacks on
  its own thread; Nim's allocator is uninitialised there and segfaults on first
  allocation (`rawAlloc`). Every `{.cdecl.}` callback starts with `setupForeignThreadGc()`.
  Found by gdb backtrace, confirmed by the fix.
- **Threaded mainloop cannot be restarted** after `stop` (libpulse asserts
  `state == PASSIVE`). Each `engineStart` builds a new mainloop, `engineStop` frees it, and
  live fluxes are stopped first (their streams need the mainloop). Engine restart is tested.
- `engineStart` now waits for READY *and* the first node enumeration, so `engineNodes` is
  complete on return (upstream raced); bounded 10 s, `ecConnect` on failure (upstream
  returned OK even on a FAILED context and could wait forever).
- Upstream defects fixed: 24-bit frame size (3 vs 4 bytes) over-reporting frames; unclamped
  callback `frames`; sink/source index collision in the node map; callbacks not cleared
  before `stream_unref`; null-stream deref in pause/nameSet.
- Header-imported structs/constants (`<pulse/pulseaudio.h>`) so layouts are correct by
  construction; opt-in `-d:withPulse` because the headers must exist at compile time.
- Tests touch a real user session: they only ever **play silence**; capture is never opened
  (it would record the microphone).

## 2026-12-21 — Sndio backend

- Same shape as OSS: header-imported `sio_par`, fixed-soname dynlib, opt-in `-d:withSndio`.
- Upstream defects fixed: unchecked `getpar` (and unset `le`/`msb`, so endianness/24-bit
  alignment were whatever the server chose); `poll(-1)` uninterruptible by `stop`; any
  device string accepted (now whitelisted to local `snd/N`, `rsnd/N`, `default`; remote
  `snd@host/...` rejected); float reported as generic error (now `ecNegotiate`).
- Unverified on a device: no `sndiod` on the dev machine.

## 2026-12-21 — PacketDataStream rewrite

- Replaced the draft (456 compile errors, invented `proc \`name*()\`` syntax) with a value-type
  cursor: `initWriter(capacity)` / `initReader(data)`, typed `put`/`get`, sticky `ok`.
- Upstream defects fixed (it parses untrusted network data): unbounded recursion on `F8 F8 ...`
  (stack-overflow DoS; test feeds 1,000,000 `F8` bytes), unspecified C++ evaluation order in
  `next() << 24 | next() << 16 ...`, length prefix truncated to 32 bits before the bounds check
  (2^32+3 read as 3), and truncated payloads returned after a failed length check.
- Kept for wire compatibility: non-canonical/overlong varints and prefixes `F1..F3`, `F5..F7`
  are accepted exactly as upstream's `switch (tmp & 0xFC)` does.
- Deliberately a mutable value type (a cursor is inherently stateful); no `ref`, no hidden sharing.

## 2026-12-21 — Pack split: framing vs payload

- `pack.nim` is now framing only (opaque payload bytes). Upstream's `Pack` also fused
  protobuf conversion for ~35 message types (1220 lines in Pack.cpp); that belongs to
  `message.nim` and is **not decided yet**: either (a) hand-port upstream's wrapper structs, or
  (b) use types generated from `MumbleTCP.proto`/`MumbleUDP.proto` via `protobuf_serialization`
  and expose them directly. This changes nimmumble's public interface, so it needs a decision
  with the human before work starts (open question recorded in VISION.md).
- `TcpFramer`: length is validated when the 6 header bytes arrive (never wait for or allocate a
  peer-sized payload); violation is sticky and releases the buffer. Default cap 65535 equals
  upstream `Connection::process`; real servers may exceed it (up to 8 MiB), hence configurable.
- Bytewise big-endian instead of `reinterpret_cast` of the header struct (aliasing/alignment).

## 2026-12-21 — Spike: protobuf_serialization 0.6.2 against MumbleTCP.proto

Question (VISION open question "message typing"): can generated types replace hand-ported wrappers?
Result, run in scratchpad (not committed):
- `import_proto2` exists only under `-d:ConformanceTest` (proto2 support is gated behind a test flag).
- Parser rejects the real upstream file: hex enum values (`Server = 0x01;`, MumbleTCP.proto:397). Works
  after rewriting to decimal, i.e. we would have to vendor a patched copy of the .proto.
- With both workarounds, `Version` encodes byte-identical to the hand-derived reference
  (`08 85 86 04 12 03 6e 69 6d`) and decodes back. Optional fields are `PBOption` (`init`/`get`/`isSome`).
- Dependency weight: serialization, stew, faststreams, results.
Verdict: viable but fragile (test-flag feature + patched .proto + heavy deps). Not adopted yet;
decision is a public-interface call, so it is held for dialogue with the human.
Alternative on the table: a small in-repo protobuf wire codec (varint/len-delimited/fixed, ~150 lines,
reusing the hardened varint code) plus hand-written message types — no deps, full control over
bounds checks on untrusted input, but we own ~35 message definitions.

## 2026-12-21 — Message typing: option (b) chosen by human
Own minimal protobuf wire codec (`protowire.nim`: varint ≤10 bytes with overflow check, fixed32/64,
length-delimited with remaining-bytes check, groups/wire 6-7/field 0 rejected, sticky failure) plus
hand-written message types in `message.nim`. Rejected: protobuf_serialization (test-flag-gated proto2,
needs patched .proto, 4 heavy deps). Next: port messages one at a time (Version, Authenticate, Ping,
UserState...) against byte vectors from MumbleTCP.proto field numbers.

## 2026-12-21 — message.nim: Version and Authenticate

- Replaced the pseudo-code draft. Plain value types named `*Msg` (`Version` is already the version
  tuple in `types.nim`), one `encode`/`decode` pair each; no `Message` base class or timestamp.
- Test vectors come from Google's protobuf (Python, upb), not from our own reading of the spec.
- Kept from upstream: all optional fields are always written, v1 saturates minor/patch, v2 wins over
  v1 when present (even if 0), UTF-8 not enforced. Kept from protobuf: packed `celt_versions`
  accepted, last duplicate wins, known field with wrong wire type is skipped.
- Differs from upstream: `decode` replaces list contents instead of appending, leaves the output
  untouched on failure, and `$AuthenticateMsg` omits password and tokens (log safety).
- PORT_MAP.md marked unbuilt nimmumble modules DONE; corrected to match ARCHITECTURE.md.

## 2026-12-21 — All messages, IP and Endpoint

- `protocodec.nim`: field numbers are pragmas on plain objects and one generic codec derives the wire
  format, instead of ~1200 lines of per-message conversion. UDP (proto3, 2 messages) is hand-written.
- Presence: ids upstream marks unset with `UINT32_MAX`, and every optional field of ChannelState,
  UserState and ServerConfig, are `Option`. Upstream always writes all fields and reads absent ones as
  0, so a partial UserState ("muted") decodes as also renamed and moved to channel 0. Deliberate divergence.
- Missing `required` fields fail decoding; unknown enum values are ignored (both as protobuf).
- Certificates in UserStats stay DER bytes: a bad certificate does not fail the message, and the wire
  layer does not depend on OpenSSL.
- Reference vectors: Google protobuf + the real .proto files (`tests/data/gen_messages.py`), every field
  distinct, plus all truncations and all single-bit flips.
- `IP` is the stdlib `IpAddress` (ipxx rejected: stdlib covers it); 4/16-byte forms normalize mapped
  addresses. `Endpoint` converts through `sockaddr_in6`; scope ids unsupported.
- Legacy ping is parsed bytewise; upstream casts the packet to a struct in host byte order.

## 2026-12-21 — Identity, TLS and transport

- Key, Cert and TLS use OpenSSL 3 through a small own binding (`openssl3.nim`); the stdlib wrapper lacks
  most of what is needed. TLS works on memory buffers, so it can be tested without sockets.
- Peer verification is explicit: `vpCa` is the default, `vpPinned` compares SHA-256 fingerprints, and
  `vpAcceptAny` has to be asked for. Upstream leaves the check to the caller.
- One event loop (`Peer.poll`) replaces upstream's threads, monitor and locks; only `wakeup` may be
  called from another thread. `Monitor`, `TCP`, `UDP` and `Lib` have no module of their own.
- `send` never blocks: unsent bytes are queued and a peer that lets 4 MiB pile up is dropped.
  Handshake and idle timeouts, a payload cap and a connection cap are on by default.
- `protobuf_serialization` removed; it was unused after the message typing decision.

## 2026-12-21 — Voice encryption and examples

- `voicecrypt.nim` is library code, although upstream has it only in its example server: every client
  and server needs it, and nonce handling is easy to get wrong. Replays are refused with a 32-bit window.
- The protocol's 3-byte tag cannot be strengthened without breaking compatibility: a forged packet
  passes once in about 16 million tries. Documented in the module.
- The example server relays voice and text (upstream's only answers pings). It always overwrites the
  sender a client claims. The example client refuses to continue without a server fingerprint.

## 2026-12-21 — Exit handlers in tests

- Nim frees module-level strings before exit handlers run. The certificate test helper deleted its
  temporary directory through such a freed string (found by valgrind); it now keeps its own copy.

## 2026-12-21 — Optional audio libraries and PipeWire

- Nim's `dynlib` pragma loads at program start and quits if the library is absent, so importing nimxound
  made libasound mandatory and `ecLibrary` could never be returned. `optlib.nim` binds on first use.
- PipeWire's format builder and object methods are inline C, so the backend compiles against the headers
  (like Pulse and Sndio) rather than re-implementing SPA in Nim. Rejected: a pure-Nim pod builder and
  vtable calls, which would duplicate a large ABI.
- An unknown device name is refused. PipeWire falls back to the default device, and for capture that
  could be a different microphone from the one the user chose.
- Only `media.class` "Audio/..." nodes are listed; upstream lists every node, other programs' streams
  included.
- Capture was checked on a private PipeWire server with virtual sinks (440 Hz tone played and recorded
  back without a gap), never on a real microphone. This check is manual, not in the test suite.

## 2026-12-21 — WASAPI

- Built with mingw and run with Wine. From Linux: `nim c --os:windows -d:mingw
  --gcc.exe:x86_64-w64-mingw32-gcc --gcc.linkerexe:x86_64-w64-mingw32-gcc tests/tbackend_wasapi.nim`.
- Falls back from the low-latency `IAudioClient3` call to plain `Initialize`; Wine has only the latter.
- Formats that Windows would misread (24-bit, unsigned 16/32-bit) are answered with `ecNegotiate` and a
  usable proposal instead of being converted.
- version.dll is not used and avrt.dll is loaded only from the system directory: both are common names
  for planted DLLs.
- Capture was checked like PipeWire's, with a tone through virtual devices. Manual, not in the suite.

## 2026-12-23 — Windows sockets

- `socket.nim` keeps its own `Code`-returning, non-blocking design on `std/nativesockets` (which starts
  Winsock and creates non-inheritable sockets) plus `winlean` or `posix` for the calls it lacks.
  Rejected: `std/net` (raises exceptions, buffers, hides datagram truncation); asyncdispatch and
  chronos (their own event loops, while `Peer` already uses `std/selectors`, which works on Windows).
- Winsock error numbers are declared under their POSIX names, so `toCode` stays one table.
- Listening sockets use SO_EXCLUSIVEADDRUSE on Windows. SO_REUSEADDR there lets another program bind
  the same port and steal connections.
- UDP sockets turn off SIO_UDP_CONNRESET; otherwise an ICMP reply about one gone client fails the next
  receive for everyone.
- A datagram larger than the buffer fails with WSAEMSGSIZE on Windows (POSIX: MSG_TRUNC); both map
  to `Memory` and the datagram is dropped.
- Built with mingw and tested with Wine: `tests/tsocket.nim`, which needs neither OpenSSL nor Opus.

## 2026-12-23 — Security review of what came over from upstream

- Oversize TCP messages: protobuf cannot be decoded in pieces, so "streaming" means dropping. A frame
  over `maxPayload` (64 KiB) but within 8 MiB is reported at once (`ConnectionFeedback.skipped`) and
  its bytes are discarded as they arrive; larger frames still end the connection. Rejected: raising the
  buffer to 8 MiB by default (memory per connection), and disconnecting as upstream did (any user's
  large image message on a real server kicked nimmumble clients).
- Unauthenticated pings: one global token bucket in `Peer` (`maxPingsPerSecond`, default 100), not a
  per-source table, because sources are forged. Reflected traffic stays near 2.4 KB/s; the cost is that
  a flood can make the server look offline in server lists. Rejected: refusing replies larger than the
  request (real clients send short extended-info requests).
- Voice resync: `VoiceCrypt.resyncDue` (5 s without a decryptable packet, at most once per 5 s). Forged
  UDP can at most cause one small TCP request per 5 s to the server already connected. The example
  server answers each user at most once per second. A resync resets the replay window to "everything
  before is seen", so old packets cannot be replayed through it.
- Not fixable: the protocol's OCB2 and 3-byte tag.
