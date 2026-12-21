## Audio node module
## Individual audio node implementation

## Audio node types
type
  NodeType = enum
    nCapture  ## Microphone input
    nRender   ## Speaker output
    nMixer    ## Audio mixer
    nProcessor  ## Audio processor

## Audio node
type
  AudioNodeInfo = object
    type: NodeType
    name: string
    sampleRate: c_uint
    channels: c_uint
    active: bool

## Audio node manager
type
  AudioNodeManager = object
    nodes: seq[AudioNodeInfo]

## Create audio node manager
proc `createNodeManager`: AudioNodeManager =
    result.nodes = @[]

## List available nodes
proc `listNodes`: seq[AudioNodeInfo] =
    ## Return list of available audio nodes
    result = @[
        AudioNodeInfo(type: nCapture, name: "Default Microphone", sampleRate: 48000, channels: 2, active: true),
        AudioNodeInfo(type: nRender, name: "Default Speaker", sampleRate: 48000, channels: 2, active: true)
    ]

## Get node by type
proc `getNodeByType`(manager: AudioNodeManager, nodeType: NodeType): AudioNodeInfo =
    var i = 0
    while i < manager.nodes.len:
        if manager.nodes[i].type == nodeType:
            result = manager.nodes[i]
            break
        i = i + 1
    result = AudioNodeInfo(type: nRender, name: "Default", sampleRate: 48000, channels: 2, active: true)

## Set node active
proc `setNodeActive`(manager: var AudioNodeManager, nodeType: NodeType, active: bool) =
    var i = 0
    while i < manager.nodes.len:
        if manager.nodes[i].type == nodeType:
            manager.nodes[i].active = active
            break
        i = i + 1
