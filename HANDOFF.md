# HANDOFF

M0 closed; M1 complete. All pure-Nim base utilities verified — `types`,
`endian`, `base64`, `hash`, `chacha20poly1305`, `crypt`, `cryptocb2` — all
pass debug, release, and danger modes. Walking skeleton CLI is at
`tools/mumblecli.nim` (compile from repo root: `nim c tools/mumblecli.nim`; run
`spike all`). Spike checklist: `types`, `endian`, `base64`, `hash`, `crypt`,
`ocb2`. Next: M2 wire layer (protobuf_serialization + messages + Pack +
PacketDataStream), then `nimxound` audio backends (ALSA/OSS/Pulse/PipeWire +
Opus thin FFI wrappers). See STATE.md and DECISIONS.md.
