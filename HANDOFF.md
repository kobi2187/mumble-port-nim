# HANDOFF

M0 closed; M1 partly done. `types`, `endian`, `base64` (std/base64 + strict
validation/regression tests), and `hash` (nimcrypto/checksums) pass debug tests.
Walking skeleton CLI is at `tools/mumblecli.nim` (compile from repo root:
`nim c tools/mumblecli.nim`; run `spike all`). Next: finish M1 crypto modules
(`chacha20poly1305` via small direct libsodium FFI for explicit nonce/truncated
tags, `crypt` over nimcrypto AES + libsodium ChaCha, hardened `cryptocb2`),
add their tests/spikes, then run the suite in debug/release/danger and proceed
to M2 wire layer. See STATE.md and DECISIONS.md.
