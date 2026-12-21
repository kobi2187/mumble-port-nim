## Pure-Nim port of `mumble-voip/libxound` (CrossAudio).
##
## The package is split into small modules under `nimxound/`; this umbrella
## module re-exports the public surface as modules are implemented.

const nimxoundVersion* = "0.1.0"

import ./nimxound/[types, backend, engine, flux, dummy]
export types, backend, engine, flux, dummy

when defined(linux):
  import ./nimxound/backends/alsa
  export alsa

when defined(windows):
  import ./nimxound/backends/wasapi
  export wasapi

when defined(freebsd):
  import ./nimxound/backends/oss
  export oss

when defined(linux) and defined(withPulse):
  import ./nimxound/backends/pulse
  export pulse

when defined(linux) and defined(withPipeWire):
  import ./nimxound/backends/pipewire
  export pipewire

when defined(withSndio):
  import ./nimxound/backends/sndio
  export sndio
