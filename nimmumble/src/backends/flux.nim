## Audio flux module
## Audio data flow management

## Audio flux direction
type
  AudioDirection = enum
    adCapture  ## Capture/record
    adRender   ## Render/playback

## Audio flux node
type
  AudioNode = object
    id: uint32
    name: string
    direction: AudioDirection
    connected: bool

## Audio flux manager
type
  AudioFlux = object
    nodes: seq[AudioNode]
    sampleRate: c_uint
    channels: c_uint

## Create audio flux
proc `createFlux`(sampleRate: c_uint, channels: c_uint): AudioFlux =
    result.nodes = @[]
    result.sampleRate = sampleRate
    result.channels = channels

## Add audio node
proc `addNode`(flux: var AudioFlux, node: AudioNode) =
    flux.nodes.add(node)

## Remove audio node
proc `removeNode`(flux: var AudioFlux, nodeID: uint32) =
    var i = 0
    while i < flux.nodes.len:
        if flux.nodes[i].id == nodeID:
            flux.nodes[i] = flux.nodes[flux.nodes.len - 1]
            flux.nodes.setLen(flux.nodes.len - 1)
            break
        i = i + 1

## Get node by ID
proc `getNode`(flux: AudioFlux, nodeID: uint32): AudioNode =
    var i = 0
    while i < flux.nodes.len:
        if flux.nodes[i].id == nodeID:
            result = flux.nodes[i]
            break
        i = i + 1
    result = AudioNode(id: 0, name: "", direction: adRender, connected: false)
