## WASAPI backend (port of `src/backends/WASAPI/*`), Windows 10 or later.
##
## `nimxound.nim` imports it on Windows. Importing registers `bkWasapi`.
##
## Shared mode accepts few formats. When the device wants another one,
## `fluxStart` returns `ecNegotiate` and stores the proposal in `config`; call
## it again with that. A device id is the endpoint id string of Windows.
##
## STATUS: tested with Wine only, never on Windows.
##
## Fixes over upstream:
## - a callback that delivered 0 frames made the audio thread spin forever; it
##   now plays silence, as the other backends do;
## - unsigned 16/32-bit samples were labelled as the signed PCM Windows expects
##   (loud noise) and are refused;
## - 24-bit samples are low-aligned in this library and high-aligned in Windows
##   (almost inaudible); a 32-bit format is proposed instead;
## - a partly filled buffer was cleared by a frame count used as a byte count;
## - the proposed format was read as WAVEFORMATEXTENSIBLE without checking that
##   it is one;
## - failed starts leaked the device and the client, and errors of the audio
##   thread's set-up were lost; the set-up now happens in `fluxStart`;
## - missing feedback callbacks were called;
## - a removed device was looked up after its removal, so its event was lost,
##   and one device could be announced twice;
## - `CoUninitialize` was called although `CoInitializeEx` had failed.
##
## Deviations: hardware offload is not requested, because it adds latency.
## `version` is that of Windows, because reading the file version of
## MMDevAPI.dll needs version.dll, a common target for planted DLLs. For the
## same reason avrt.dll is only loaded from the system directory.

import std/[atomics, locks, tables, widestrs]
import ../[types, backend]

{.localPassC: "-DCOBJMACROS -DINITGUID".}
{.passL: "-lole32 -lksuser -lntdll".}

const
  hdr = """#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <mmreg.h>
#include <ksmedia.h>
#include <functiondiscoverykeys_devpkey.h>"""
  waitMs = 1_000'u32
  extensibleExtra = 22 ## `cbSize` of WAVEFORMATEXTENSIBLE

type
  HResult = int32
  Guid {.importc: "GUID", header: hdr.} = object
  PropertyKey {.importc: "PROPERTYKEY", header: hdr, bycopy.} = object
  PropVariant {.importc: "PROPVARIANT", header: hdr.} = object
    vt: uint16
    pwszVal: pointer
  OsVersion {.importc: "RTL_OSVERSIONINFOW", header: hdr.} = object
    dwOSVersionInfoSize, dwMajorVersion, dwMinorVersion, dwBuildNumber: uint32
  WaveFormat {.importc: "WAVEFORMATEXTENSIBLE", header: hdr.} = object
    tag {.importc: "Format.wFormatTag".}: uint16
    channels {.importc: "Format.nChannels".}: uint16
    rate {.importc: "Format.nSamplesPerSec".}: uint32
    bytesPerSec {.importc: "Format.nAvgBytesPerSec".}: uint32
    frameBytes {.importc: "Format.nBlockAlign".}: uint16
    bits {.importc: "Format.wBitsPerSample".}: uint16
    extra {.importc: "Format.cbSize".}: uint16
    validBits {.importc: "Samples.wValidBitsPerSample".}: uint16
    channelMask {.importc: "dwChannelMask".}: uint32
    subFormat {.importc: "SubFormat".}: Guid
  ClientProperties {.importc: "AudioClientProperties", header: hdr.} = object
    cbSize: uint32
    eCategory {.importc.}: cint
    Options {.importc.}: cint

  Enumerator {.importc: "IMMDeviceEnumerator", header: hdr, incompleteStruct.} = object
  Collection {.importc: "IMMDeviceCollection", header: hdr, incompleteStruct.} = object
  Device {.importc: "IMMDevice", header: hdr, incompleteStruct.} = object
  Endpoint {.importc: "IMMEndpoint", header: hdr, incompleteStruct.} = object
  PropertyStore {.importc: "IPropertyStore", header: hdr, incompleteStruct.} = object
  AudioClient {.importc: "IAudioClient3", header: hdr, incompleteStruct.} = object
  CaptureClient {.importc: "IAudioCaptureClient", header: hdr, incompleteStruct.} = object
  RenderClient {.importc: "IAudioRenderClient", header: hdr, incompleteStruct.} = object

{.push importc, header: hdr.}
let S_OK, S_FALSE, E_ACCESSDENIED, E_NOINTERFACE, RPC_E_CHANGED_MODE: HResult
let AUDCLNT_E_DEVICE_IN_USE, AUDCLNT_E_NOT_STOPPED: HResult
let AUDCLNT_E_DEVICE_INVALIDATED: HResult
let CLSID_MMDeviceEnumerator, IID_IMMDeviceEnumerator, IID_IMMEndpoint: Guid
let IID_IUnknown, IID_IMMNotificationClient: Guid
let IID_IAudioClient3, IID_IAudioCaptureClient, IID_IAudioRenderClient: Guid
let KSDATAFORMAT_SUBTYPE_PCM, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT: Guid
let PKEY_Device_FriendlyName: PropertyKey
let CLSCTX_ALL, COINIT_MULTITHREADED, COINIT_DISABLE_OLE1DDE, STGM_READ: uint32
let eRender, eCapture, eAll, eCommunications: cint
let DEVICE_STATE_ACTIVE, AUDCLNT_STREAMFLAGS_EVENTCALLBACK: uint32
let AUDCLNT_BUFFERFLAGS_SILENT, LOAD_LIBRARY_SEARCH_SYSTEM32: uint32
let AUDCLNT_SHAREMODE_SHARED: cint
let AudioCategory_Communications, AUDCLNT_STREAMOPTIONS_MATCH_FORMAT: cint
let WAVE_FORMAT_EXTENSIBLE, WAVE_FORMAT_PCM, WAVE_FORMAT_IEEE_FLOAT, VT_LPWSTR: uint16
let WAIT_FAILED: uint32

proc CoInitializeEx(reserved: pointer, flags: uint32): HResult
proc CoUninitialize()
proc CoCreateGuid(g: ptr Guid): HResult
proc CoCreateInstance(clsid: ptr Guid, outer: pointer, ctx: uint32,
                      iid: ptr Guid, res: ptr pointer): HResult
proc CoTaskMemFree(p: pointer)
proc PropVariantClear(p: ptr PropVariant): HResult
proc CreateEventW(security: pointer, manual, initial: cint, name: pointer): pointer
proc SetEvent(h: pointer): cint
proc CloseHandle(h: pointer): cint
proc WaitForSingleObject(h: pointer, ms: uint32): uint32
proc LoadLibraryExW(name: WideCString, file: pointer, flags: uint32): pointer
proc GetProcAddress(lib: pointer, name: cstring): pointer

proc IMMDeviceEnumerator_Release(e: ptr Enumerator): uint32
proc IMMDeviceEnumerator_EnumAudioEndpoints(e: ptr Enumerator, flow: cint,
  states: uint32, res: ptr ptr Collection): HResult
proc IMMDeviceEnumerator_GetDefaultAudioEndpoint(e: ptr Enumerator, flow, role: cint,
  res: ptr ptr Device): HResult
proc IMMDeviceEnumerator_GetDevice(e: ptr Enumerator, id: WideCString,
  res: ptr ptr Device): HResult
proc IMMDeviceEnumerator_RegisterEndpointNotificationCallback(e: ptr Enumerator,
  client: pointer): HResult
proc IMMDeviceEnumerator_UnregisterEndpointNotificationCallback(e: ptr Enumerator,
  client: pointer): HResult
proc IMMDeviceCollection_Release(c: ptr Collection): uint32
proc IMMDeviceCollection_GetCount(c: ptr Collection, n: ptr uint32): HResult
proc IMMDeviceCollection_Item(c: ptr Collection, i: uint32, res: ptr ptr Device): HResult
proc IMMDevice_Release(d: ptr Device): uint32
proc IMMDevice_QueryInterface(d: ptr Device, iid: ptr Guid, res: ptr pointer): HResult
proc IMMDevice_Activate(d: ptr Device, iid: ptr Guid, ctx: uint32, params: pointer,
                        res: ptr pointer): HResult
proc IMMDevice_OpenPropertyStore(d: ptr Device, access: uint32,
                                 res: ptr ptr PropertyStore): HResult
proc IMMDevice_GetId(d: ptr Device, res: ptr WideCString): HResult
proc IMMDevice_GetState(d: ptr Device, state: ptr uint32): HResult
proc IMMEndpoint_GetDataFlow(e: ptr Endpoint, flow: ptr cint): HResult
proc IMMEndpoint_Release(e: ptr Endpoint): uint32
proc IPropertyStore_GetValue(s: ptr PropertyStore, key: ptr PropertyKey,
                             v: ptr PropVariant): HResult
proc IPropertyStore_Release(s: ptr PropertyStore): uint32

proc IAudioClient3_Release(c: ptr AudioClient): uint32
proc IAudioClient3_Start(c: ptr AudioClient): HResult
proc IAudioClient3_Stop(c: ptr AudioClient): HResult
proc IAudioClient3_SetClientProperties(c: ptr AudioClient, p: ptr ClientProperties): HResult
proc IAudioClient3_IsFormatSupported(c: ptr AudioClient, mode: cint, f, closest: pointer): HResult
proc IAudioClient3_GetSharedModeEnginePeriod(c: ptr AudioClient, f: pointer,
  standard, step, smallest, largest: ptr uint32): HResult
proc IAudioClient3_InitializeSharedAudioStream(c: ptr AudioClient, flags, period: uint32,
  f: pointer, session: ptr Guid): HResult
proc IAudioClient3_Initialize(c: ptr AudioClient, mode: cint, flags: uint32,
  duration, period: int64, f: pointer, session: ptr Guid): HResult
proc IAudioClient3_GetService(c: ptr AudioClient, iid: ptr Guid, res: ptr pointer): HResult
proc IAudioClient3_SetEventHandle(c: ptr AudioClient, h: pointer): HResult
proc IAudioClient3_GetBufferSize(c: ptr AudioClient, frames: ptr uint32): HResult
proc IAudioClient3_GetCurrentPadding(c: ptr AudioClient, frames: ptr uint32): HResult
proc IAudioCaptureClient_GetNextPacketSize(c: ptr CaptureClient, frames: ptr uint32): HResult
proc IAudioCaptureClient_GetBuffer(c: ptr CaptureClient, data: pointer,
  frames, flags: ptr uint32, devicePos, qpcPos: pointer): HResult
proc IAudioCaptureClient_ReleaseBuffer(c: ptr CaptureClient, frames: uint32): HResult
proc IAudioCaptureClient_Release(c: ptr CaptureClient): uint32
proc IAudioRenderClient_GetBuffer(c: ptr RenderClient, frames: uint32, data: pointer): HResult
proc IAudioRenderClient_ReleaseBuffer(c: ptr RenderClient, frames, flags: uint32): HResult
proc IAudioRenderClient_Release(c: ptr RenderClient): uint32
{.pop.}

proc RtlGetVersion(v: ptr OsVersion): int32 {.importc, stdcall, nodecl.}

type
  Listener = object
    ## COM object implementing IMMNotificationClient; `vtable` must be first.
    vtable: pointer
    engine: pointer
    refs: Atomic[uint32]

  WasapiEngine = ref object of BeEngine
    name: string
    enumerator: ptr Enumerator
    session: Guid
    listener: Listener
    isStarted: bool
    lock: Lock
    known: Table[string, Node] # announced devices; guarded by `lock`
    feedback: EngineFeedback

  WasapiFlux = ref object of BeFlux
    engine: WasapiEngine
    name: string
    client: ptr AudioClient # nil when stopped
    capture: ptr CaptureClient
    render: ptr RenderClient
    event: pointer
    bufferFrames, frameBytes: int
    silence: seq[byte] # handed out for captured packets marked silent
    fb: FluxFeedback
    halt: Atomic[bool]
    thread: Thread[pointer]

func toError(hr: HResult): ErrorCode =
  {.cast(noSideEffect).}:
    if hr == S_OK: ecOk
    elif hr == E_ACCESSDENIED: ecPermission
    elif hr == AUDCLNT_E_DEVICE_IN_USE: ecBusy
    else: ecGeneric

proc enterCom(): tuple[ok, mustLeave: bool] =
  let hr = CoInitializeEx(nil, COINIT_MULTITHREADED or COINIT_DISABLE_OLE1DDE)
  if hr == S_OK or hr == S_FALSE: (true, true)
  elif hr == RPC_E_CHANGED_MODE: (true, false) # already set up differently
  else: (false, false)

proc `==`(a, b: Guid): bool = equalMem(unsafeAddr a, unsafeAddr b, sizeof(Guid))

# ---- devices ----------------------------------------------------------------

proc directionOf(d: ptr Device): Direction =
  var endpoint: ptr Endpoint
  if IMMDevice_QueryInterface(d, unsafeAddr IID_IMMEndpoint,
                              cast[ptr pointer](addr endpoint)) != S_OK: return dirNone
  var flow: cint = -1
  let hr = IMMEndpoint_GetDataFlow(endpoint, addr flow)
  discard IMMEndpoint_Release(endpoint)
  if hr != S_OK: dirNone
  elif flow == eRender: dirOut
  elif flow == eCapture: dirIn
  elif flow == eAll: dirBoth
  else: dirNone

proc nameOf(d: ptr Device): string =
  var store: ptr PropertyStore
  if IMMDevice_OpenPropertyStore(d, STGM_READ, addr store) != S_OK: return
  var v: PropVariant
  zeroMem(addr v, sizeof(v))
  if IPropertyStore_GetValue(store, unsafeAddr PKEY_Device_FriendlyName, addr v) == S_OK:
    if v.vt == VT_LPWSTR and not v.pwszVal.isNil: result = $cast[WideCString](v.pwszVal)
    discard PropVariantClear(addr v)
  discard IPropertyStore_Release(store)

proc toNode(d: ptr Device): Node =
  ## `id` is empty on failure.
  var id: WideCString
  if IMMDevice_GetId(d, addr id) != S_OK or id.isNil: return
  result = Node(id: $id, name: nameOf(d), direction: directionOf(d))
  CoTaskMemFree(cast[pointer](id))

proc listNodes(e: WasapiEngine): seq[Node] =
  var devices: ptr Collection
  if IMMDeviceEnumerator_EnumAudioEndpoints(e.enumerator, eAll, DEVICE_STATE_ACTIVE,
                                            addr devices) != S_OK: return
  var count: uint32
  if IMMDeviceCollection_GetCount(devices, addr count) != S_OK: count = 0
  for i in 0'u32 ..< count:
    var d: ptr Device
    if IMMDeviceCollection_Item(devices, i, addr d) != S_OK: continue
    let node = toNode(d)
    if node.id.len > 0: result.add node
    discard IMMDevice_Release(d)
  discard IMMDeviceCollection_Release(devices)

# ---- device notifications (called on a thread of Windows) -------------------

proc announce(e: WasapiEngine, node: Node) =
  var isNew = false
  withLock e.lock: isNew = not e.known.hasKeyOrPut(node.id, node)
  if isNew and not e.feedback.nodeAdded.isNil: e.feedback.nodeAdded(node)

proc retract(e: WasapiEngine, id: string) =
  var node: Node
  var wasKnown = false
  withLock e.lock: wasKnown = e.known.pop(id, node)
  if wasKnown and not e.feedback.nodeRemoved.isNil: e.feedback.nodeRemoved(node)

proc addRef(self: ptr Listener): uint32 {.stdcall.} = self.refs.fetchAdd(1) + 1
proc releaseRef(self: ptr Listener): uint32 {.stdcall.} =
  ## Counts only: the object is part of its engine.
  self.refs.fetchSub(1) - 1

proc queryInterface(self: ptr Listener, iid: ptr Guid, res: ptr pointer): HResult {.stdcall.} =
  if iid[] == IID_IUnknown or iid[] == IID_IMMNotificationClient:
    res[] = self
    discard addRef(self)
    S_OK
  else:
    res[] = nil
    E_NOINTERFACE

proc onStateChanged(self: ptr Listener, id: WideCString, state: uint32): HResult {.stdcall.} =
  setupForeignThreadGc()
  let e {.cursor.} = cast[WasapiEngine](self.engine)
  if state != DEVICE_STATE_ACTIVE:
    e.retract($id)
    return S_OK
  var d: ptr Device
  if IMMDeviceEnumerator_GetDevice(e.enumerator, id, addr d) == S_OK:
    let node = toNode(d)
    discard IMMDevice_Release(d)
    if node.id.len > 0: e.announce(node)
  S_OK

proc onAdded(self: ptr Listener, id: WideCString): HResult {.stdcall.} =
  let e {.cursor.} = cast[WasapiEngine](self.engine)
  var d: ptr Device
  if IMMDeviceEnumerator_GetDevice(e.enumerator, id, addr d) != S_OK: return S_OK
  var state: uint32
  let hr = IMMDevice_GetState(d, addr state)
  discard IMMDevice_Release(d)
  if hr == S_OK and state == DEVICE_STATE_ACTIVE: onStateChanged(self, id, state) else: S_OK

proc onRemoved(self: ptr Listener, id: WideCString): HResult {.stdcall.} =
  setupForeignThreadGc()
  let e {.cursor.} = cast[WasapiEngine](self.engine)
  e.retract($id)
  S_OK

proc onDefaultChanged(self: ptr Listener, flow, role: cint, id: WideCString): HResult {.stdcall.} = S_OK
proc onPropertyChanged(self: ptr Listener, id: WideCString, key: PropertyKey): HResult {.stdcall.} = S_OK

let listenerVtable = [ # order of IMMNotificationClient
  cast[pointer](queryInterface), cast[pointer](addRef), cast[pointer](releaseRef),
  cast[pointer](onStateChanged), cast[pointer](onAdded), cast[pointer](onRemoved),
  cast[pointer](onDefaultChanged), cast[pointer](onPropertyChanged)]

# ---- engine -----------------------------------------------------------------

proc engineNew(): WasapiEngine =
  if not enterCom().ok: return nil # stays initialized while the thread lives
  let e = WasapiEngine()
  if CoCreateGuid(addr e.session) != S_OK or
     CoCreateInstance(unsafeAddr CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL,
                      unsafeAddr IID_IMMDeviceEnumerator,
                      cast[ptr pointer](addr e.enumerator)) != S_OK: return nil
  initLock(e.lock)
  e

proc engineStart(e: WasapiEngine, fb: EngineFeedback): ErrorCode =
  if e.isStarted: return ecInit
  e.feedback = fb
  e.listener.vtable = unsafeAddr listenerVtable
  e.listener.engine = cast[pointer](e)
  e.listener.refs.store(1)
  if IMMDeviceEnumerator_RegisterEndpointNotificationCallback(
      e.enumerator, addr e.listener) != S_OK: return ecGeneric
  e.isStarted = true
  for node in listNodes(e): e.announce(node)
  ecOk

proc engineStop(e: WasapiEngine) =
  if not e.isStarted: return
  # Waits for running notifications.
  discard IMMDeviceEnumerator_UnregisterEndpointNotificationCallback(
    e.enumerator, addr e.listener)
  e.isStarted = false
  withLock e.lock: e.known.clear()

proc engineFree(e: WasapiEngine) =
  engineStop(e)
  discard IMMDeviceEnumerator_Release(e.enumerator)
  e.enumerator = nil
  deinitLock(e.lock)

# ---- formats ----------------------------------------------------------------

const maskOrder = [ # bit i of a channel mask; samples are stored in this order
  chFrontLeft, chFrontRight, chFrontCenter, chLfe, chRearLeft, chRearRight,
  chFrontLeftCenter, chFrontRightCenter, chRearCenter, chSideLeft, chSideRight,
  chTopCenter, chTopFrontLeft, chTopFrontCenter, chTopFrontRight,
  chTopRearLeft, chTopRearCenter, chTopRearRight]

func toMask(positions: openArray[types.Channel]): uint32 =
  ## 0 (unspecified) when Windows cannot express the layout.
  case positions.len
  of 1: return 4 # front center
  of 2: return 3 # front left and right
  else: discard
  var last = -1
  for p in positions:
    let bit = maskOrder.find(p)
    if bit <= last: return 0 # unknown, repeated or in another order
    result = result or (1'u32 shl bit)
    last = bit

func fromMask(mask: uint32, channels: int): array[channelNum, types.Channel] =
  if channels == 1: result[0] = chMono
  else:
    var i = 0
    for bit, channel in maskOrder:
      if (mask and (1'u32 shl bit)) != 0 and i < channels:
        result[i] = channel
        inc i

proc toWaveFormat(c: FluxConfig): WaveFormat =
  zeroMem(addr result, sizeof(result))
  let container = c.frameSize div int(c.channels)
  result.tag = WAVE_FORMAT_EXTENSIBLE
  result.extra = extensibleExtra
  result.channels = c.channels
  result.rate = c.sampleRate
  result.bits = uint16(container * 8)
  result.validBits = c.sampleBits
  result.frameBytes = uint16(c.frameSize)
  result.bytesPerSec = c.sampleRate * uint32(c.frameSize)
  result.channelMask = toMask(c.position.toOpenArray(0, int(c.channels) - 1))
  result.subFormat = if c.bitFormat == bfFloat: KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
                     else: KSDATAFORMAT_SUBTYPE_PCM

proc propose(c: var FluxConfig, f: ptr WaveFormat) =
  ## Copies the format Windows proposes, unless this library cannot express it.
  var isFloat = f.tag == WAVE_FORMAT_IEEE_FLOAT
  var isPcm = f.tag == WAVE_FORMAT_PCM
  var bits = f.bits
  var mask = 0'u32
  if f.tag == WAVE_FORMAT_EXTENSIBLE and f.extra >= extensibleExtra:
    isFloat = f.subFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
    isPcm = f.subFormat == KSDATAFORMAT_SUBTYPE_PCM
    mask = f.channelMask
    # High-aligned 24 in 32 bits is the same as 32 bits.
  if f.channels < 1 or int(f.channels) > channelNum: return
  var proposal = c
  proposal.bitFormat = if isFloat: bfFloat
                       elif not isPcm: bfNone
                       elif bits == 8: bfIntegerUnsigned
                       else: bfIntegerSigned
  if bits > 64: return
  proposal.sampleBits = uint8(bits)
  proposal.sampleRate = f.rate
  proposal.channels = uint8(f.channels)
  proposal.position = fromMask(mask, int(f.channels))
  if validate(proposal) == ecOk: c = proposal

func isExpressible(c: FluxConfig): bool =
  ## Windows PCM is unsigned for 8 bits and signed for more.
  case c.bitFormat
  of bfIntegerSigned: c.sampleBits in {16'u8, 32}
  of bfIntegerUnsigned: c.sampleBits == 8
  of bfFloat: true
  of bfNone: false

# ---- flux -------------------------------------------------------------------

proc offset(p: pointer, n: int): pointer = cast[pointer](cast[uint](p) + uint(n))

proc captureOnce(f: WasapiFlux): bool =
  ## Hands out all waiting packets; false when the device is gone.
  while not f.halt.load:
    var frames, flags: uint32
    if IAudioCaptureClient_GetNextPacketSize(f.capture, addr frames) != S_OK: return false
    if frames == 0: return true
    var data: pointer
    let hr = IAudioCaptureClient_GetBuffer(f.capture, addr data, addr frames, addr flags, nil, nil)
    if hr != S_OK: return hr > 0 # a success code other than S_OK: nothing there yet
    var fd = FluxData(data: data, frames: frames)
    if (flags and AUDCLNT_BUFFERFLAGS_SILENT) != 0:
      # The contents are undefined, and could be old audio.
      fd = FluxData(data: addr f.silence[0], frames: min(frames, uint32(f.bufferFrames)))
    if not f.fb.process.isNil and fd.frames > 0: f.fb.process(fd)
    if IAudioCaptureClient_ReleaseBuffer(f.capture, frames) != S_OK: return false
  true

proc renderOnce(f: WasapiFlux): bool =
  ## Fills the free part of the buffer; false when the device is gone.
  while not f.halt.load:
    var pending: uint32
    if IAudioClient3_GetCurrentPadding(f.client, addr pending) != S_OK: return false
    let free = f.bufferFrames - int(pending)
    if free <= 0: return true
    var data: pointer
    if IAudioRenderClient_GetBuffer(f.render, uint32(free), addr data) != S_OK: return false
    var fd = FluxData(data: data, frames: uint32(free))
    if f.fb.process.isNil: fd.frames = 0
    else: f.fb.process(fd)
    let filled = if fd.data.isNil: 0 else: min(int(fd.frames), free)
    zeroMem(data.offset(filled * f.frameBytes), (free - filled) * f.frameBytes)
    if IAudioRenderClient_ReleaseBuffer(f.render, uint32(free), 0) != S_OK: return false
  true

proc raisePriority() =
  ## Asks for realtime scheduling; without it audio still works. It ends with
  ## the thread.
  let lib = LoadLibraryExW(newWideCString("avrt.dll"), nil, LOAD_LIBRARY_SEARCH_SYSTEM32)
  if lib.isNil: return
  let request = cast[proc (task: WideCString, index: ptr uint32): pointer {.stdcall, gcsafe, raises: [].}](
    GetProcAddress(lib, "AvSetMmThreadCharacteristicsW"))
  if request.isNil: return
  var index: uint32
  discard request(newWideCString("Pro Audio"), addr index)

proc audioLoop(data: pointer) {.thread.} =
  let f {.cursor.} = cast[WasapiFlux](data)
  let com = enterCom()
  if not com.ok: return
  raisePriority()
  {.cast(gcsafe).}:
    while not f.halt.load:
      if not (if f.capture.isNil: renderOnce(f) else: captureOnce(f)): break
      if WaitForSingleObject(f.event, waitMs) == WAIT_FAILED: break
  if com.mustLeave: CoUninitialize()

proc closeClient(f: WasapiFlux) =
  if not f.capture.isNil: discard IAudioCaptureClient_Release(f.capture)
  if not f.render.isNil: discard IAudioRenderClient_Release(f.render)
  if not f.client.isNil: discard IAudioClient3_Release(f.client)
  if not f.event.isNil: discard CloseHandle(f.event)
  f.capture = nil
  f.render = nil
  f.client = nil
  f.event = nil

proc openDevice(e: WasapiEngine, config: FluxConfig, d: var ptr Device): ErrorCode =
  if config.node == defaultNode:
    let flow = if config.direction == dirIn: eCapture else: eRender
    if IMMDeviceEnumerator_GetDefaultAudioEndpoint(e.enumerator, flow, eCommunications,
                                                   addr d) != S_OK: return ecConnect
  else:
    if IMMDeviceEnumerator_GetDevice(e.enumerator, newWideCString(config.node),
                                     addr d) != S_OK: return ecConnect
    if directionOf(d) != config.direction:
      discard IMMDevice_Release(d)
      return ecConnect
  ecOk

proc negotiate(f: WasapiFlux, config: var FluxConfig, format: var WaveFormat): ErrorCode =
  var closest: ptr WaveFormat
  let hr = IAudioClient3_IsFormatSupported(f.client, AUDCLNT_SHAREMODE_SHARED,
                                           addr format, addr closest)
  if not closest.isNil:
    if hr == S_FALSE: config.propose(closest)
    CoTaskMemFree(closest)
  if hr == S_OK: ecOk
  elif hr == E_ACCESSDENIED: ecPermission
  else: ecNegotiate

template check(hr: HResult) =
  let res = toError(hr)
  if res != ecOk: return res

proc initialize(f: WasapiFlux, format: ptr WaveFormat): HResult =
  ## Low latency where available, else the classic call with its default buffer
  ## (Wine has only that one).
  let flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK
  var standard, step, smallest, largest: uint32
  if IAudioClient3_GetSharedModeEnginePeriod(f.client, format, addr standard, addr step,
                                             addr smallest, addr largest) == S_OK and
     IAudioClient3_InitializeSharedAudioStream(f.client, flags, standard, format,
                                               addr f.engine.session) == S_OK: return S_OK
  IAudioClient3_Initialize(f.client, AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, format,
                           addr f.engine.session)

proc openClient(f: WasapiFlux, config: var FluxConfig): ErrorCode =
  var d: ptr Device
  result = openDevice(f.engine, config, d)
  if result != ecOk: return
  let hr = IMMDevice_Activate(d, unsafeAddr IID_IAudioClient3, CLSCTX_ALL, nil,
                              cast[ptr pointer](addr f.client))
  discard IMMDevice_Release(d)
  check hr
  var props: ClientProperties
  zeroMem(addr props, sizeof(props))
  props.cbSize = uint32(sizeof(props))
  props.eCategory = AudioCategory_Communications
  props.Options = AUDCLNT_STREAMOPTIONS_MATCH_FORMAT
  # Only a hint for ducking and effects, so a refusal is no reason to fail.
  discard IAudioClient3_SetClientProperties(f.client, addr props)

  var format = toWaveFormat(config)
  result = f.negotiate(config, format)
  if result != ecOk: return
  check initialize(f, addr format)
  var frames: uint32
  check IAudioClient3_GetBufferSize(f.client, addr frames)
  f.bufferFrames = int(frames)
  f.frameBytes = frameSize(config)
  f.event = CreateEventW(nil, 0, 0, nil)
  if f.event.isNil: return ecGeneric
  check IAudioClient3_SetEventHandle(f.client, f.event)
  if config.direction == dirIn:
    f.silence = newSeq[byte](max(1, f.bufferFrames * f.frameBytes))
    check IAudioClient3_GetService(f.client, unsafeAddr IID_IAudioCaptureClient,
                                   cast[ptr pointer](addr f.capture))
  else:
    check IAudioClient3_GetService(f.client, unsafeAddr IID_IAudioRenderClient,
                                   cast[ptr pointer](addr f.render))
  result = toError(IAudioClient3_Start(f.client))

proc fluxStart(f: WasapiFlux, config: var FluxConfig, fb: FluxFeedback): ErrorCode =
  if not f.client.isNil: return ecInit
  result = validate(config)
  if result != ecOk: return
  if not isExpressible(config):
    config.bitFormat = bfIntegerSigned
    config.sampleBits = if config.sampleBits > 16: 32 else: 16
    return ecNegotiate
  result = openClient(f, config)
  if result != ecOk:
    closeClient(f)
    return
  f.fb = fb
  f.halt.store(false)
  GC_ref(f) # the thread uses `f` until fluxStop
  createThread(f.thread, audioLoop, cast[pointer](f))

proc fluxStop(f: WasapiFlux): ErrorCode =
  if f.client.isNil: return ecInit
  f.halt.store(true)
  discard SetEvent(f.event)
  joinThread(f.thread)
  discard IAudioClient3_Stop(f.client)
  closeClient(f)
  GC_unref(f)
  ecOk

proc fluxPause(f: WasapiFlux, on: bool): ErrorCode =
  if f.client.isNil: return ecInit
  let hr = if on: IAudioClient3_Stop(f.client) else: IAudioClient3_Start(f.client)
  if hr == S_OK or hr == S_FALSE or hr == AUDCLNT_E_NOT_STOPPED: ecOk
  elif hr == AUDCLNT_E_DEVICE_INVALIDATED: ecConnect
  else: ecGeneric

proc windowsVersion(): string =
  var v: OsVersion
  zeroMem(addr v, sizeof(v))
  v.dwOSVersionInfoSize = uint32(sizeof(v))
  if RtlGetVersion(addr v) != 0: return ""
  $v.dwMajorVersion & "." & $v.dwMinorVersion & "." & $v.dwBuildNumber

proc impl(): BackendImpl =
  BackendImpl(
    name: proc (): string = "WASAPI",
    version: windowsVersion,
    init: proc (): ErrorCode = (if enterCom().ok: ecOk else: ecInit),
    deinit: proc (): ErrorCode = ecOk, # COM stays up: engines may be alive
    engineNew: proc (): BeEngine = engineNew(),
    engineFree: proc (e: BeEngine): ErrorCode =
      engineFree(WasapiEngine(e))
      ecOk,
    engineStart: proc (e: BeEngine, fb: EngineFeedback): ErrorCode =
      engineStart(WasapiEngine(e), fb),
    engineStop: proc (e: BeEngine): ErrorCode =
      engineStop(WasapiEngine(e))
      ecOk,
    engineNameGet: proc (e: BeEngine): string = WasapiEngine(e).name,
    engineNameSet: proc (e: BeEngine, name: string): ErrorCode =
      WasapiEngine(e).name = name
      ecOk,
    engineNodesGet: proc (e: BeEngine): seq[Node] = listNodes(WasapiEngine(e)),
    fluxNew: proc (e: BeEngine): BeFlux = WasapiFlux(engine: WasapiEngine(e)),
    fluxFree: proc (f: BeFlux): ErrorCode =
      discard fluxStop(WasapiFlux(f))
      ecOk,
    fluxStart: proc (f: BeFlux, config: var FluxConfig,
                     fb: FluxFeedback): ErrorCode =
      fluxStart(WasapiFlux(f), config, fb),
    fluxStop: proc (f: BeFlux): ErrorCode = fluxStop(WasapiFlux(f)),
    fluxPause: proc (f: BeFlux, on: bool): ErrorCode = fluxPause(WasapiFlux(f), on),
    fluxNameGet: proc (f: BeFlux): string = WasapiFlux(f).name,
    fluxNameSet: proc (f: BeFlux, name: string): ErrorCode =
      WasapiFlux(f).name = name
      ecOk)

registerBackend(bkWasapi, impl())
