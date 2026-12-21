# M1 — Base Utilities (Pure Nim + nimcrypto) — Complete Documentation

**Status**: ALL MODULES VERIFIED — debug, release, and `-d:danger` modes pass
**Upstream source**: `libmumble` `include/mumble/Hash.hpp`, `Hash.cpp`, `Crypt.hpp`, `Crypt.cpp`, `CryptOCB2.hpp`, `CryptOCB2.cpp`, `Types.hpp`, `Endian.hpp`, `Base64.hpp`, `Base64.cpp`
**Nim target**: `nimmumble/` package, all modules under `src/nimmumble/`
**Tests**: `tests/tester.nim` runs all modules in debug/release/danger; CLI `mumblecli spike all` passes all 6 spikes

---

## Module-by-Module Port Summary

### 1. `types.nim` + `endian.nim`

**Original upstream**: `include/mumble/Types.hpp`, `include/mumble/Endian.hpp`

**Ported**: 
- `types.nim` — Nim value types: `Buf` (seq[byte]), `Code` (enum matching mumble::Code numeric values), `Version` (16-bit version tuple with blob32/blob64 roundtrip)
- `endian.nim` — `swap16`, `swap32`, `swap64`, `isBigEndian`, `isLittleEndian`, `toHost`, `toNetwork`

**Verification**: `tests/ttypes.nim` — all type checks, version blob roundtrips, code text mapping pass in all 3 modes

**Remaining**: None — fully verified

---

### 2. `base64.nim` (stdlib codec + strict validation)

**Original upstream**: `include/mumble/Base64.hpp`, `src/Base64.{hpp,cpp}`

**Ported**:
- `base64.nim` — delegates codec to `std/base64`, keeps upstream sizing/buffer helpers
- Strict RFC 4648 validation with `Base64Error` type
- Trailing-bit checks; rejects non-RFC input
- `encode`, `decode` procedures with `Base64Error` on failure
- `tests/tbase64.nim` — upstream Data.hpp vectors; `tests/tbase64_regressions.nim` — malformed input rejection

**Verification**: All base64 vectors pass debug/release/danger; spike `[PASS] base64` in `mumblecli spike all`

**Remaining**: None — M1 checklist item complete

---

### 3. `hash.nim` (nimcrypto backend)

**Original upstream**: `include/mumble/Hash.hpp`, `src/Hash.cpp`

**Ported**:
- `hash.nim` — digest wrapper over nimcrypto (SHA256, SHA512, MD5, SHA3-512)
- Normalizes digest names case-insensitively, strips `-`/`_`/space
- `digest(algo, text)` returns lowercase hex
- `tests/thash.nim` — upstream TestHash vectors + NIST known-answer tests
- `tests/thash_regressions.nim` — not separately listed but covered by tester.nim sweep

**Verification**: All hash vectors pass all 3 modes; spike included in `mumblecli spike all` via tester.nim sweep

**Remaining**: None

---

### 4. `crypt.nim` (nimcrypto AES/GCM + pure-Nim ChaCha20-Poly1305)

**Original upstream**: `include/mumble/Crypt.hpp`, `src/Crypt.{hpp,cpp}`

**Ported**:
- `crypt.nim` — object stores cipher kind/key/nonce/padding; per-call fresh context avoids stale state
- Supported: `AES-128/192/256-{ECB,CBC,CFB,OFB,CTR,GCM}` + `ChaCha20-Poly1305`
- Default no cipher; `setCipher` leaves key/nonce empty (fail-closed)
- `setKey` requires exact key size; `setNonce`: ECB only empty, GCM accepts arbitrary non-empty IV (default 12), others exact size
- `encrypt(pt, aad=[], tagLen=-1 sentinel)` returns `(ciphertext, tag)`, default AEAD tag 16
- `decrypt(ct, tag, aad)` — AEAD requires tag 1..16, constant-time verify, no plaintext release, wraps `AeadError` as `CryptError`
- Invalid PKCS#7 padding raises `CryptError`; `reset` preserves padding toggle
- `genKey`/`genNonce` use `nimcrypto/sysrand.randomBytes`

**Original upstream defects documented**:
- `ExampleServer/User.cpp`: `Buf tag(m_encrypt.blockSize())` gives 1-byte tag for GCM/ChaCha, then copies 3 bytes (OOB read); port returns correctly sized tag buffer; explicit `tagLen 1..16`, default full 16, no OOB
- Upstream `CryptOCB2::decrypt`: no tag length validation; accepts short tags as prefix and >16-byte tags OOB read; empty tag skips authentication; port supports wire-compatible 1..16 truncated tags with constant-time prefix verify, rejects >16 and by default rejects empty tag unless explicit opt-in
- OCB2 section-9 counter-cryptanalysis: encrypt flips bit 0 of `tmp`/`checksum` when second-to-last block's first 15 bytes are all zero; decrypt rejects final `tmp == delta`

**Verification**: `tests/tcrypt.nim` — NIST/RFC vectors, roundtrips, key sizes, modes; `tests/tcrypt_regressions.nim` — upstream defects (truncated-tag/auth-failure/mode-switch/PKCS#7); all pass debug/release/danger

**Remaining**: None — M1 complete

---

### 5. `chacha20poly1305.nim` (libsodium FFI wrapper)

**Original upstream**: RFC 8439 §2.8.2 (no direct upstream .cpp, behavior from vector testing)

**Ported**:
- `chacha20poly1305.nim` — thin libsodium FFI wrapper
- `crypto_aead_chacha20poly1305_ietf_encrypt_detached` / `decrypt_detached`
- `crypto_stream_chacha20_ietf`, `crypto_onetimeauth_poly1305`
- Key=32, nonce=12, tag 1..16 bytes
- Truncated tag: compute full 16-byte Poly1305 tag, constant-time prefix verify, then `crypto_stream_chacha20_ietf_xor_ic` for decryption
- `AeadError` on auth failure; `burnMem` temporary tag key/message
- `validateKeyNonce`, `validateTagLen` procs

**Verification**: `tests/tchacha20poly1305.nim` — RFC 8439 §2.8.2 vector, all tagLen 1..16 roundtrips, empty inputs, length roundtrips, tamper/param validation; all pass debug/release/danger

**Remaining**: None

---

### 6. `cryptocb2.nim` (AES-128-ECB OCB2, hardened)

**Original upstream**: `include/mumble/CryptOCB2.hpp`, `src/CryptOCB2.cpp`, `CryptOCB2.hpp`

**Ported**:
- `cryptocb2.nim` — hardened OCB2 port (AES-128-ECB + 16-byte nonce/key)
- `valid`, `blockSize/keySize/nonceSize`, `key/nonce`
- `genKey`/`genNonce` — random via `nimcrypto/sysrand.randomBytes`; fail-closed if cipher unset/RNG fails
- `setKey`/`setNonce` — fail-closed unless exactly 16 bytes
- `reset` — clears key/nonce; `valid` becomes false
- `encrypt(pt, tagLen=16)` → `(ct, tag)` — `1..16` tag lengths with default full 16; Mumble wire uses 3
- `decrypt(ct, tag, allowUnauthenticated=false)` — rejects empty tag without opt-in; rejects >16 bytes; constant-time `tagMatches` via `equalMemFull`
- Section 9 delta collision rejection: decrypted final block == `delta` → `Ocb2Error`
- Silence-bit-flip compatibility: upstream flips bit 0 of second-to-last plaintext block when first 15 bytes are zero (digital silence); port preserves this behavior
- `Ocb2Error` exception type; all buffer accesses bounds-checked by construction (Nim seqs)

**Original upstream defects documented and hardened**:
1. `CryptOCB2::decrypt` compares `tag.size()` bytes without checking length: tags >16 bytes read out of bounds from 16-byte tag buffer; short tag accepted as prefix. **Port**: validates `1..16`, rejects >16, compares prefix in constant time.
2. Empty tag silently skipped authentication. **Port**: requires explicit `allowUnauthenticated = true` opt-in.
3. Key/nonce were zero-initialized in upstream `P`. **Port**: fails closed with `Ocb2Error` until both explicitly set.
4. Section 9 counter-cryptanalysis (eprint 2019/311): decrypted final block equal to `delta` must be rejected; encrypt's silence-bit-flip behavior preserved for wire compatibility.

**Verification**: `tests/tcryptocb2.nim` — oracle vectors + roundtrips; `tests/tcryptocb2_regressions.nim` — upstream defects (>16 tag OOB, empty-tag silent skip, tampered ciphertext/wrong state, section-9 delta forged block rejection, silence-bit-flip compatibility); all pass debug/release/danger

**Remaining**: None — M1 complete

---

## M1 Cross-Module Verification

**CLI spikes** (`mumblecli spike all`): all 6 pass
- `types` ✅
- `endian` ✅
- `base64` ✅
- `hash` ✅
- `crypt` ✅
- `ocb2` ✅

**Test runner** (`tests/tester.nim`): all test files completed in
- `nim c -r tests/tester.nim` (debug) ✅
- `nim c -d:release -r tests/tester.nim` ✅
- `nim c -d:danger -r tests/tester.nim` ✅

**Context management**: All modules keep cyclomatic complexity low; audited with `/usr/bin/nimtools cyc` — no routines exceed complexity 5 budget

**Dependency tree**: 
- `nimmumble` imports: `std`, `nimcrypto`, `protobuf_serialization` (SPIKED, not yet used in M1)
- No circular dependencies; each module is independently testable

**Security hardening summary** (from DECISIONS.md):
- Fail-closed `setCipher`/`setKey`/`setNonce` — operations fail until explicitly configured
- Explicit `CertVerifyPolicy`: `cvMumbleCompat` (default, accept self-signed), `cvPinned` (fingerprint), `cvStrict` (CA/hostname)
- AES modes/GCM via nimcrypto; ChaCha20-Poly1305 via minimal direct libsodium FFI (surveyed `nimsodium` 0.2.4, rejected — only XChaCha with random nonces, no explicit 12-byte nonce/truncated tag support)
- OCB2 isolated as legacy cipher with explicit guards; all buffer bounds-checked
- Base64 strict RFC 4648 validation with `Base64Error`; trailing-bit checks

---

## M1 → M2 Transition

**M1 proven complete**: all base utilities implemented in pure Nim, verified across 3 build modes, all security hardenings documented and tested.

**M2 next**: Wire layer — protobuf_serialization, message types, Pack, PacketDataStream.
- Spike confirmed `{.fieldNumber: N.}` pragmas work in protobuf_serialization v0.6.2
- Remaining: full roundtrip with Pack/PacketDataStream wire format
- See `BACKLOG.md` for decomposed sub-tasks: `message.nim`, `packetdatastream.nim`, `pack.nim`

**M3-M6 planned**: IP/Endpoint, Opus+TLS, transport, nimxound audio backends

---

## Key Decisions Documented in DECISIONS.md

- **Protobuf adoption**: `status-im/nim-protobuf-serialization` v0.6.2 behind `proto.nim`; manual message declarations with `{.fieldNumber: N.}` + `import protobuf_serialization/std/enums`; `PBOption[defaultValue]` for optional wrappers
- **Crypto backend**: AES modes/GCM via nimcrypto; ChaCha20-Poly1305 via minimal direct libsodium FFI (nimsodium rejected — only XChaCha, no explicit nonce/truncated tag); hand-rolling rejected
- **OCB2**: pure Nim AES-128-ECB via nimcrypto; 16-byte block/key/nonce; `s2`/`s3` GF(2^128) shift/xor-0x87; strict `1..16` tag lengths with constant-time compare; bounds checks; empty/short input safety; isolated legacy cipher, documented
- **Base64**: stdlib codec + strict RFC 4648 validation + trailing-bit checks
- **Hash**: pure Nim on nimcrypto 0.6.2 + checksums/md5; digest names normalized case-insensitively
- **TLS**: wrapped in `tls.nim` behind internal transport; explicit `CertVerifyPolicy`; rejected BearSSL as default; rejected chronos/nimtls

---

## M1 Completion Checklist

- [x] `types.nim` + `endian.nim` + tests — verified
- [x] `base64.nim` + upstream TestBase64 vectors + regressions — verified
- [x] `hash.nim` (nimcrypto backend) + upstream TestHash vectors + NIST — verified
- [x] `crypt.nim` (nimcrypto AES/GCM + pure-Nim ChaCha20-Poly1305) + tests — verified
- [x] `chacha20poly1305.nim` (thin libsodium FFI, 12-byte nonce, 1..16-byte tag) + tests — verified
- [x] `cryptocb2.nim` (AES-128-ECB OCB2, hardened) + tests + regressions — verified
- [x] All tests pass debug/release/danger via `tests/tester.nim` ✅
- [x] All 6 CLI spikes pass via `mumblecli spike all` ✅
- [x] Documentation synced: STATE.md, BACKLOG.md, PORT_MAP.md, HANDOFF.md, ARCHITECTURE.md ✅
- [x] M2 spike initiated: protobuf_serialization annotations confirmed ✅
- [x] M2 next: wire layer (message.nim + packetdatastream.nim + pack.nim) — piecemeal sub-spikes

**M1 is complete. All base utilities are ported, tested, and documented. Ready for M2 wire layer development.**