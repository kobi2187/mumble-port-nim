## Mumble TCP message types (port of `include/mumble/Message.hpp` and the
## conversions in `src/Pack.cpp`). Field numbers come from `MumbleTCP.proto`;
## `protocodec` derives the wire format from them.
##
## Use `encode`/`decode` for the payload and `toFrame` for a complete frame.
## `decode` returns false on malformed input and then leaves its output
## untouched. Strings are raw peer bytes: UTF-8 is not enforced, as upstream.
##
## Differs from upstream: ids it initialises to `UINT32_MAX` to mean "unset" are
## `Option` here, and so is every optional field of `ChannelStateMsg` and
## `UserStateMsg`. Those two are partial updates: upstream always writes all
## fields and reads absent ones as 0, which turns "user muted" into "user
## muted, renamed to '' and moved to the root channel".

import std/[macros, options]
import ./[ip, pack, protocodec, types]
export options

type
  TcpMessageType* = enum
    ## Wire ids (upstream `tcp::Message::Type`).
    tmVersion, tmUdpTunnel, tmAuthenticate, tmPing, tmReject, tmServerSync,
    tmChannelRemove, tmChannelState, tmUserRemove, tmUserState, tmBanList,
    tmTextMessage, tmPermissionDenied, tmAcl, tmQueryUsers, tmCryptSetup,
    tmContextActionModify, tmContextAction, tmUserList, tmVoiceTarget,
    tmPermissionQuery, tmCodecVersion, tmUserStats, tmRequestBlob,
    tmServerConfig, tmSuggestConfig, tmPluginDataTransmission

  Permission* = enum
    ## Bit positions (upstream `Perm`); see `toMask`/`toPermissions`.
    permWrite, permTraverse, permEnter, permSpeak, permMuteDeafen, permMove,
    permMakeChannel, permLinkChannel, permWhisper, permTextMessage,
    permMakeTempChannel, permListen,
    permKick = 16, permBan, permRegister, permSelfRegister, permResetUserContent

  RejectType* = enum
    rtNone, rtWrongVersion, rtInvalidUsername, rtWrongUserPw, rtWrongServerPw,
    rtUsernameInUse, rtServerFull, rtNoCertificate, rtAuthenticatorFail

  DenyType* = enum
    dtText, dtPermission, dtSuperUser, dtChannelName, dtTextTooLong, dtH9K,
    dtTemporaryChannel, dtMissingCertificate, dtUserName, dtChannelFull,
    dtNestingLimit, dtChannelCountLimit, dtChannelListenerLimit,
    dtUserListenerLimit

  ContextOperation* = enum coAdd, coRemove

const # bits of ContextActionModifyMsg.context
  contextServer* = 1'u32
  contextChannel* = 2'u32
  contextUser* = 4'u32

template message(kind: TcpMessageType) {.pragma.}

type
  VersionMsg* {.message: tmVersion.} = object
    version* {.pbVersion: (1, 5).}: Version
    release* {.pb: 2.}: string
    os* {.pb: 3.}: string
    osVersion* {.pb: 4.}: string

  UdpTunnelMsg* {.message: tmUdpTunnel.} = object
    ## Voice over TCP. The payload is the raw UDP packet, not protobuf.
    packet*: seq[byte]

  AuthenticateMsg* {.message: tmAuthenticate.} = object
    username* {.pb: 1.}: string
    password* {.pb: 2.}: string
    tokens* {.pb: 3.}: seq[string]
    celtVersions* {.pb: 4.}: seq[int32]
    opus* {.pb: 5.}: bool

  PingMsg* {.message: tmPing.} = object
    timestamp* {.pb: 1.}: uint64 ## opaque to the peer, which echoes it
    good* {.pb: 2.}: uint32
    late* {.pb: 3.}: uint32
    lost* {.pb: 4.}: uint32
    resync* {.pb: 5.}: uint32
    udpPackets* {.pb: 6.}: uint32
    tcpPackets* {.pb: 7.}: uint32
    udpPingAvg* {.pb: 8.}: float32
    udpPingVar* {.pb: 9.}: float32
    tcpPingAvg* {.pb: 10.}: float32
    tcpPingVar* {.pb: 11.}: float32

  RejectMsg* {.message: tmReject.} = object
    kind* {.pb: 1.}: RejectType
    reason* {.pb: 2.}: string

  ServerSyncMsg* {.message: tmServerSync.} = object
    session* {.pb: 1.}: Option[uint32]
    maxBandwidth* {.pb: 2.}: uint32
    welcomeText* {.pb: 3.}: string
    permissions* {.pb: 4.}: uint64

  ChannelRemoveMsg* {.message: tmChannelRemove.} = object
    channelId* {.pb: 1, required.}: uint32

  ChannelStateMsg* {.message: tmChannelState.} = object
    channelId* {.pb: 1.}: Option[uint32]
    parent* {.pb: 2.}: Option[uint32]
    name* {.pb: 3.}: Option[string]
    links* {.pb: 4.}: seq[uint32]
    description* {.pb: 5.}: Option[string]
    linksAdd* {.pb: 6.}: seq[uint32]
    linksRemove* {.pb: 7.}: seq[uint32]
    temporary* {.pb: 8.}: Option[bool]
    position* {.pb: 9.}: Option[int32]
    descriptionHash* {.pb: 10.}: Option[seq[byte]]
    maxUsers* {.pb: 11.}: Option[uint32]
    isEnterRestricted* {.pb: 12.}: Option[bool]
    canEnter* {.pb: 13.}: Option[bool]

  UserRemoveMsg* {.message: tmUserRemove.} = object
    session* {.pb: 1, required.}: uint32
    actor* {.pb: 2.}: Option[uint32]
    reason* {.pb: 3.}: string
    ban* {.pb: 4.}: bool

  UserStateMsg* {.message: tmUserState.} = object
    session* {.pb: 1.}: Option[uint32]
    actor* {.pb: 2.}: Option[uint32]
    name* {.pb: 3.}: Option[string]
    userId* {.pb: 4.}: Option[uint32]
    channelId* {.pb: 5.}: Option[uint32]
    mute* {.pb: 6.}: Option[bool]
    deaf* {.pb: 7.}: Option[bool]
    suppress* {.pb: 8.}: Option[bool]
    selfMute* {.pb: 9.}: Option[bool]
    selfDeaf* {.pb: 10.}: Option[bool]
    texture* {.pb: 11.}: Option[seq[byte]]
    pluginContext* {.pb: 12.}: Option[seq[byte]]
    pluginIdentity* {.pb: 13.}: Option[string]
    comment* {.pb: 14.}: Option[string]
    hash* {.pb: 15.}: Option[string]
    commentHash* {.pb: 16.}: Option[seq[byte]]
    textureHash* {.pb: 17.}: Option[seq[byte]]
    prioritySpeaker* {.pb: 18.}: Option[bool]
    recording* {.pb: 19.}: Option[bool]
    temporaryAccessTokens* {.pb: 20.}: seq[string]
    listeningChannelAdd* {.pb: 21.}: seq[uint32]
    listeningChannelRemove* {.pb: 22.}: seq[uint32]

  BanEntry* = object
    address* {.pb: 1, required.}: IP
    mask* {.pb: 2, required.}: uint32 ## prefix length over the 128-bit form
    name* {.pb: 3.}: string
    hash* {.pb: 4.}: string
    reason* {.pb: 5.}: string
    start* {.pb: 6.}: string
    duration* {.pb: 7.}: uint32

  BanListMsg* {.message: tmBanList.} = object
    bans* {.pb: 1.}: seq[BanEntry]
    query* {.pb: 2.}: bool

  TextMessageMsg* {.message: tmTextMessage.} = object
    actor* {.pb: 1.}: Option[uint32]
    session* {.pb: 2.}: seq[uint32]
    channelId* {.pb: 3.}: seq[uint32]
    treeId* {.pb: 4.}: seq[uint32]
    message* {.pb: 5, required.}: string

  PermissionDeniedMsg* {.message: tmPermissionDenied.} = object
    permission* {.pb: 1.}: Option[uint32]
    channelId* {.pb: 2.}: Option[uint32]
    session* {.pb: 3.}: Option[uint32]
    reason* {.pb: 4.}: string
    kind* {.pb: 5.}: DenyType
    name* {.pb: 6.}: Option[string]

  ChanGroup* = object
    name* {.pb: 1, required.}: string
    inherited* {.pb: 2.}: bool = true
    inherit* {.pb: 3.}: bool = true
    inheritable* {.pb: 4.}: bool = true
    add* {.pb: 5.}: seq[uint32]
    remove* {.pb: 6.}: seq[uint32]
    inheritedMembers* {.pb: 7.}: seq[uint32]

  ChanAcl* = object
    applyHere* {.pb: 1.}: bool = true
    applySubs* {.pb: 2.}: bool = true
    inherited* {.pb: 3.}: bool = true
    userId* {.pb: 4.}: Option[uint32]
    group* {.pb: 5.}: Option[string] ## set for group rules, unset for user rules
    grant* {.pb: 6.}: uint32
    deny* {.pb: 7.}: uint32

  AclMsg* {.message: tmAcl.} = object
    channelId* {.pb: 1, required.}: uint32
    inheritAcls* {.pb: 2.}: bool = true
    groups* {.pb: 3.}: seq[ChanGroup]
    acls* {.pb: 4.}: seq[ChanAcl]
    query* {.pb: 5.}: bool

  QueryUsersMsg* {.message: tmQueryUsers.} = object
    ids* {.pb: 1.}: seq[uint32]
    names* {.pb: 2.}: seq[string]

  CryptSetupMsg* {.message: tmCryptSetup.} = object
    ## Unset key and nonces request a resync.
    key* {.pb: 1.}: Option[seq[byte]]
    clientNonce* {.pb: 2.}: Option[seq[byte]]
    serverNonce* {.pb: 3.}: Option[seq[byte]]

  ContextActionModifyMsg* {.message: tmContextActionModify.} = object
    action* {.pb: 1, required.}: string
    text* {.pb: 2.}: string
    context* {.pb: 3.}: uint32
    operation* {.pb: 4.}: ContextOperation

  ContextActionMsg* {.message: tmContextAction.} = object
    session* {.pb: 1.}: Option[uint32]
    channelId* {.pb: 2.}: Option[uint32]
    action* {.pb: 3, required.}: string

  RegisteredUser* = object
    userId* {.pb: 1, required.}: uint32
    name* {.pb: 2.}: Option[string] ## unset asks to unregister the user
    lastSeen* {.pb: 3.}: Option[string]
    lastChannel* {.pb: 4.}: Option[uint32]

  UserListMsg* {.message: tmUserList.} = object
    users* {.pb: 1.}: seq[RegisteredUser]

  VoiceTargetEntry* = object
    session* {.pb: 1.}: seq[uint32]
    channelId* {.pb: 2.}: Option[uint32]
    group* {.pb: 3.}: Option[string]
    links* {.pb: 4.}: bool
    children* {.pb: 5.}: bool

  VoiceTargetMsg* {.message: tmVoiceTarget.} = object
    id* {.pb: 1.}: Option[uint32]
    targets* {.pb: 2.}: seq[VoiceTargetEntry]

  PermissionQueryMsg* {.message: tmPermissionQuery.} = object
    channelId* {.pb: 1.}: Option[uint32]
    permissions* {.pb: 2.}: uint32
    flush* {.pb: 3.}: bool

  CodecVersionMsg* {.message: tmCodecVersion.} = object
    alpha* {.pb: 1, required.}: int32
    beta* {.pb: 2, required.}: int32
    preferAlpha* {.pb: 3, required.}: bool = true
    opus* {.pb: 4.}: bool

  PacketStats* = object
    good* {.pb: 1.}: uint32
    late* {.pb: 2.}: uint32
    lost* {.pb: 3.}: uint32
    resync* {.pb: 4.}: uint32

  UserStatsMsg* {.message: tmUserStats.} = object
    session* {.pb: 1.}: Option[uint32]
    statsOnly* {.pb: 2.}: bool
    certificates* {.pb: 3.}: seq[seq[byte]] ## DER; parse with `cert.parseDer`
    fromClient* {.pb: 4.}: Option[PacketStats]
    fromServer* {.pb: 5.}: Option[PacketStats]
    udpPackets* {.pb: 6.}: uint32
    tcpPackets* {.pb: 7.}: uint32
    udpPingAvg* {.pb: 8.}: float32
    udpPingVar* {.pb: 9.}: float32
    tcpPingAvg* {.pb: 10.}: float32
    tcpPingVar* {.pb: 11.}: float32
    version* {.pb: 12.}: Option[VersionMsg]
    celtVersions* {.pb: 13.}: seq[int32]
    address* {.pb: 14.}: Option[IP]
    bandwidth* {.pb: 15.}: uint32
    onlineSecs* {.pb: 16.}: uint32
    idleSecs* {.pb: 17.}: uint32
    strongCertificate* {.pb: 18.}: bool
    opus* {.pb: 19.}: bool

  RequestBlobMsg* {.message: tmRequestBlob.} = object
    sessionTexture* {.pb: 1.}: seq[uint32]
    sessionComment* {.pb: 2.}: seq[uint32]
    channelDescription* {.pb: 3.}: seq[uint32]

  ServerConfigMsg* {.message: tmServerConfig.} = object
    ## Also a partial update: unset means "unchanged".
    maxBandwidth* {.pb: 1.}: Option[uint32]
    welcomeText* {.pb: 2.}: Option[string]
    allowHtml* {.pb: 3.}: Option[bool]
    messageLength* {.pb: 4.}: Option[uint32]
    imageMessageLength* {.pb: 5.}: Option[uint32]
    maxUsers* {.pb: 6.}: Option[uint32]
    recordingAllowed* {.pb: 7.}: Option[bool]

  SuggestConfigMsg* {.message: tmSuggestConfig.} = object
    version* {.pbVersion: (1, 4).}: Option[Version]
    positional* {.pb: 2.}: Option[bool]
    pushToTalk* {.pb: 3.}: Option[bool]

  PluginDataTransmissionMsg* {.message: tmPluginDataTransmission.} = object
    senderSession* {.pb: 1.}: Option[uint32]
    receiverSessions* {.pb: 2, packedList.}: seq[uint32]
    data* {.pb: 3.}: seq[byte]
    dataId* {.pb: 4.}: string

  TcpMessage* = VersionMsg | UdpTunnelMsg | AuthenticateMsg | PingMsg |
    RejectMsg | ServerSyncMsg | ChannelRemoveMsg | ChannelStateMsg |
    UserRemoveMsg | UserStateMsg | BanListMsg | TextMessageMsg |
    PermissionDeniedMsg | AclMsg | QueryUsersMsg | CryptSetupMsg |
    ContextActionModifyMsg | ContextActionMsg | UserListMsg | VoiceTargetMsg |
    PermissionQueryMsg | CodecVersionMsg | UserStatsMsg | RequestBlobMsg |
    ServerConfigMsg | SuggestConfigMsg | PluginDataTransmissionMsg

func msgType*[T: TcpMessage](_: typedesc[T]): TcpMessageType =
  T.getCustomPragmaVal(message)

func msgType*[T: TcpMessage](_: T): TcpMessageType = msgType(T)

proc encode*[T: TcpMessage](m: T): seq[byte] =
  ## The payload, without the frame header.
  when T is UdpTunnelMsg: m.packet else: encodeFields(m)

proc decode*[T: TcpMessage](data: openArray[byte], msg: var T): bool =
  var m = default(T)
  when T is UdpTunnelMsg:
    m.packet = @data
    result = data.len > 0 # needs at least the UDP type byte
  else: result = decodeFields(data, m)
  if result: msg = m

proc toFrame*[T: TcpMessage](m: T, maxPayload = maxTcpPayload): seq[byte] =
  ## Header + payload, ready to send. Raises `PackError` when too large.
  encodeTcp(uint16(ord(msgType(T))), encode(m), maxPayload)

func `$`*(m: AuthenticateMsg): string =
  ## Omits the password and tokens so that logging a message cannot leak them.
  "AuthenticateMsg(username: " & m.username.repr & ", tokens: " & $m.tokens.len &
    ", celtVersions: " & $m.celtVersions & ", opus: " & $m.opus & ")"

func `$`*(m: CryptSetupMsg): string =
  ## Omits the key and nonces, for the same reason.
  "CryptSetupMsg(key: " & (if m.key.isSome: "set" else: "unset") &
    ", clientNonce: " & (if m.clientNonce.isSome: "set" else: "unset") &
    ", serverNonce: " & (if m.serverNonce.isSome: "set" else: "unset") & ")"

func toMask*(p: set[Permission]): uint32 =
  for x in p: result = result or (1'u32 shl ord(x))

func toPermissions*(mask: uint32): set[Permission] =
  ## Unknown bits are dropped.
  for x in [permWrite, permTraverse, permEnter, permSpeak, permMuteDeafen,
            permMove, permMakeChannel, permLinkChannel, permWhisper,
            permTextMessage, permMakeTempChannel, permListen, permKick, permBan,
            permRegister, permSelfRegister, permResetUserContent]:
    if (mask and (1'u32 shl ord(x))) != 0: result.incl x
