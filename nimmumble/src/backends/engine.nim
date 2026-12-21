## Audio engine module
## Audio engine for managing playback/record

## Audio engine state
type
  AudioEngineState = enum
    aesStopped
    aesStarting
    aesRunning
    aesStopping

## Audio engine
type
  AudioEngine = object
    state: AudioEngineState
    backend: ptr void
    config: AudioConfig
    sampleRate: c_uint
    channels: c_uint

## Create audio engine
proc `createEngine`(config: AudioConfig): AudioEngine =
    result.state = AudioEngineState.aesStopped
    result.config = config
    result.sampleRate = config.sampleRate
    result.channels = config.channels
    result.backend = createBackend(config)

## Start audio engine
proc `startEngine`(engine: var AudioEngine) =
    engine.state = AudioEngineState.aesRunning

## Stop audio engine
proc `stopEngine`(engine: var AudioEngine) =
    engine.state = AudioEngineState.aesStopped

## Write audio data through engine
proc `engineWrite`(engine: var AudioEngine, data: seq[byte]): c_int =
    if engine.state == AudioEngineState.aesRunning:
        result = backendWrite(engine.backend, data)
    else:
        result = 0

## Read audio data from engine
proc `engineRead`(engine: var AudioEngine, data: seq[byte]): c_int =
    if engine.state == AudioEngineState.aesRunning:
        result = backendRead(engine.backend, data)
    else:
        result = 0
