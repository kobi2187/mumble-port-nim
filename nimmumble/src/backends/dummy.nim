## Dummy audio backend
## Port from libmumble dummy backend

## Dummy audio backend - used when no real audio device is available

## Dummy handle type
type
  DummyHandle = ptr void

## Dummy audio configuration
type
  DummyConfig = object
    sampleRate: c_uint
    channels: c_uint

## Open dummy device
proc `dummyOpen`(config: DummyConfig): DummyHandle =
    ## Return a dummy handle (no real audio device)
    result = ptr void(nil)

## Close dummy device
proc `dummyClose`(handle: DummyHandle) =
    ## No-op: dummy device has no resources to release

## Write dummy audio data
proc `dummyWrite`(handle: DummyHandle, data: seq[byte]): c_int =
    ## Accept data (no actual playback)
    data.len

## Read dummy audio data
proc `dummyRead`(handle: DummyHandle, data: seq[byte]): c_int =
    ## Return silence (zeroed buffer)
    for i in 0 ..< data.len:
        data[i] = 0u8
    data.len
