# HANDOFF

M0 closed; M1 complete. All pure-Nim base utilities verified — `types`,
`endian`, `base64`, `hash`, `chacha20poly1305`, `crypt`, `cryptocb2` — all
pass debug, release, and danger modes. Walking skeleton CLI is at
`tools/mumblecli.nim` (compile from repo root: `nim c tools/mumblecli.nim`; run
`spike all`). Spike checklist: `types`, `endian`, `base64`, `hash`, `crypt`,
`ocb2`. Next: M2 wire layer (protobuf_serialization + messages + Pack +
PacketDataStream), then `nimxound` audio backends (ALSA/OSS/Pulse/PipeWire +
Opus thin FFI wrappers). See STATE.md and DECISIONS.md.

2026-12-21: nimxound core + Dummy + ALSA done and tested (see STATE.md). Next:
OSS (plain POSIX ioctl, no dynlib), then Pulse/Sndio/PipeWire via fixed-soname
dynlib, then fix nimmumble M2 (`packetdatastream.nim` has invalid syntax; `lib.nim`
has a `nimmuble` typo; neither is in the umbrella). Untracked ELF binaries and
`nimmumble/src/nimmuble/` (typo dir) are scratch, not to be committed.
