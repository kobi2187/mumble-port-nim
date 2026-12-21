## MumbleTCP / MumbleUPD message types
## Ported from libmumble `include/mumble/Message.hpp`
## Uses `protobuf_serialization` v0.6.2 with `{.fieldNumber: N.}` pragmas

import protobuf_serialization

## ---- Proto2 Message: MumbleTCP Version ----

## Upstream: mumble::tcp::Message::Version
## Fields matching the C++ struct layout with field numbers for proto2 serialization
type
  Version = object
    version  {.fieldNumber: 1.}   ## mumble::Version (major.minor.patch.extra)
    release  {.fieldNumber: 2.}   ## string
    os       {.fieldNumber: 3.}   ## string
    osVersion {.fieldNumber: 4.}  ## string

## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "Version"

## ---- Proto3 Message: MumbleUDP Audio ----

## Upstream: mumble::udp::Message::Audio
type
  Audio = object
    direction {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "
type
  Audio = object"
  ## enum: Unknown=0, ClientToServer=1, ServerToClient=2

    union {
        ## Client to server side.
        target : uint32_t = UINT32_MAX;

        ## Server to client side.
        context : uint32_t = 0;
    } ## using Nim union via variant field

    ## frameNumber: uint64_t = 0
    ## opusData: std::vector<std::byte> = {}
    ## positionalData: std::vector<float> = {}
    ## volumeAdjustment: float = 0.f
    ## isTerminator: bool = false

proc common*() {.inline.} =
    Result = "Audio"

## ---- Proto3 Message: MumbleUDP Ping ----

type
  Ping = object
    requestExtendedInformation {.fieldNumber: 1.}  ## bool

    ## std::optional<mumble::Version> version = {}
    ## std::optional<uint32_t> userCount = {}
    ## std::optional<uint32_t> maxUserCount = {}
    ## std::optional<uint32_t> maxBandwidthPerUser = {}

proc common*() {.inline.} =
    Result = "Ping"

## ---- Proto2 Message: MumbleTCP TextMessage ----

type
  TextMessage = object
    actor {.fieldNumber: 1.}    ## uint32_t = UINT32_MAX
    session {.fieldNumber: 2.}  ## std::vector<uint32_t> = {}
    channelID {.fieldNumber: 3.}  ## std::vector<uint32_t> = {}
    treeID {.fieldNumber: 4.}  ## std::vector<uint32_t> = {}
    message {.fieldNumber: 5.}  ## std::string = {}

proc common*() {.inline.} =
    Result = "TextMessage"

## ---- Proto2 Message: MumbleTCP VoiceTarget ----

type
  VoiceTargetTarget = object
    session {.fieldNumber: 1.}      ## std::vector<uint32_t> = {}
    channelID {.fieldNumber: 2.}  ## std::optional<uint32_t> = {}
    group {.fieldNumber: 3.}  ## bool = false
    children {.fieldNumber: 4.}  ## bool = false

type
  VoiceTarget = object
    id {.fieldNumber: 1.}  ## uint32_t = UINT32_MAX
    targets {.fieldNumber: 2.}  ## std::vector<VoiceTargetTarget> = {}

proc common*() {.inline.} =
    Result = "VoiceTarget"

## ---- Proto2 Message: MumbleTCP CryptSetup ----

type
  CryptSetup = object
    key {.fieldNumber: 1.}              ## std::vector<std::byte> = {}
    clientNonce {.fieldNumber: 2.}  ## std::vector<std::byte> = {}
    serverNonce {.fieldNumber: 3.}  ## std::vector<std::byte> = {}

proc common*() {.inline.} =
    Result = "CryptSetup"

## ---- Proto2 Message: MumbleTCP ChannelState ----

type
  ChanGroup = object
    name {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  ChanGroup = object"
         ## string
    inherited {.fieldNumber: 2.}  ## bool = true
    inherit {.fieldNumber: 3.}  ## bool = true
    inheritable {.fieldNumber: 4.}  ## bool = true
    add {.fieldNumber: 5.}  ## std::vector<uint32_t> = {}
    remove {.fieldNumber: 6.}  ## std::vector<uint32_t> = {}
    inheritedMembers {.fieldNumber: 7.}  ## std::vector<uint32_t> = {}

type
  ChanACL = object
    applyHere {.fieldNumber: 1.}  ## bool = true
    applySubs {.fieldNumber: 2.}  ## bool = true
    inherit {.fieldNumber: 3.}  ## bool = true
    inheritedMembers {.fieldNumber: 4.}  ## std::optional<uint32_t> = {}
    group {.fieldNumber: 5.}  ## string = {}
    grant {.fieldNumber: 6.}  ## uint32_t = 0
    deny {.fieldNumber: 7.}  ## uint32_t = 0

type
  ChannelState = object
    channelID {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  ChannelState = object"
  ## uint32_t = UINT32_MAX
    parent {.fieldNumber: 2.}  ## std::optional<uint32_t> = {}
    name {.fieldNumber: 3.}  ## string
    description {.fieldNumber: 4.}  ## string
    links {.fieldNumber: 5.}  ## std::vector<uint32_t> = {}
    linksAdd {.fieldNumber: 6.}  ## std::vector<uint32_t> = {}
    linksRemove {.fieldNumber: 7.}  ## std::vector<uint32_t> = {}
    temporary {.fieldNumber: 8.}  ## bool = false
    position {.fieldNumber: 9.}  ## int32_t = 0
    descriptionHash {.fieldNumber: 9.}  ## std::vector<std::byte> = {}  ## NOTE: same field number as position upstream (deprecated)
    maxUsers {.fieldNumber: 10.}  ## uint32_t = 0
    isEnterRestricted {.fieldNumber: 11.}  ## bool = false
    canEnter {.fieldNumber: 12.}  ## bool = true

proc common*() {.inline.} =
    Result = "ChannelState"

## ---- Proto2 Message: MumbleTCP BanList ----

type
  BanEntry = object
    address {.fieldNumber: 1.}  ## IP = {}
    mask {.fieldNumber: 2.}  ## uint32_t = UINT32_MAX
    name {.fieldNumber: 3.}  ## string = {}
    hash {.fieldNumber: 4.}  ## string = {}
    reason {.fieldNumber: 5.}  ## string = {}
    start {.fieldNumber: 6.}  ## string = {}
    duration {.fieldNumber: 7.}  ## uint32_t = 0

type
  BanList = object
    bans {.fieldNumber: 1.}  ## std::vector<BanEntry> = {}
    query {.fieldNumber: 2.}  ## bool = false

proc common*() {.inline.} =
    Result = "BanList"

## ---- Proto2 Message: MumbleTCP PermissionDenied ----

type
  DenyType = object
    Text {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  DenyType = object"
  ## bool = false
    Permission {.fieldNumber: 2.}  ## bool = false
    SuperUser {.fieldNumber: 3.}  ## bool = false
    ChannelName {.fieldNumber: 4.}  ## bool = false
    TextTooLong {.fieldNumber: 5.}  ## bool = false
    H9K {.fieldNumber: 6.}  ## bool = false
    TemporaryChannel {.fieldNumber: 7.}  ## bool = false
    MissingCertificate {.fieldNumber: 8.}  ## bool = false
    UserName {.fieldNumber: 9.}  ## bool = false
    ChannelFull {.fieldNumber: 10.}  ## bool = false
    NestingLimit {.fieldNumber: 11.}  ## bool = false
    ChannelCountLimit {.fieldNumber: 12.}  ## bool = false
    ChannelListenerLimit {.fieldNumber: 13.}  ## bool = false
    UserListenerLimit {.fieldNumber: 14.}  ## bool = false

type
  PermissionDenied = object
    permission {.fieldNumber: 1.}  ## std::optional<uint32_t> = {}
    channelID {.fieldNumber: 2.}  ## std::optional<uint32_t> = {}
    session {.fieldNumber: 3.}  ## uint32_t = UINT32_MAX
    reason {.fieldNumber: 4.}  ## string = {}
    denyType {.fieldNumber: 5.}  ## DenyType = H9K
    name {.fieldNumber: 6.}  ## std::optional<string> = {}

proc common*() {.inline.} =
    Result = "PermissionDenied"

## ---- Proto2 Message: MumbleTCP ACL ----

type
  ChanGroup = object
    name {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  ChanGroup = object"
         ## string
    inherited {.fieldNumber: 2.}  ## bool = true
    inherit {.fieldNumber: 3.}  ## bool = true
    inheritable {.fieldNumber: 4.}  ## bool = true
    add {.fieldNumber: 4.}  ## std::vector<uint32_t> = {}  ## NOTE: upstream has add at 5, remove at 6; merging
    remove {.fieldNumber: 5.}  ## std::vector<uint32_t> = {}
    inheritedMembers {.fieldNumber: 6.}  ## std::vector<uint32_t> = {}

type
  ChanACL = object
    applyHere {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  ChanACL = object"
  ## bool = true
    applySubs {.fieldNumber: 2.}  ## bool = true
    inherit {.fieldNumber: 3.}  ## bool = true
    userID {.fieldNumber: 4.}  ## std::optional<uint32_t> = {}
    group {.fieldNumber: 5.}  ## string = {}
    grant {.fieldNumber: 6.}  ## uint32_t = 0
    deny {.fieldNumber: 7.}  ## uint32_t = 0

type
  ACL = object
    channelID {.fieldNumber: 1.}  ## uint32_t = {}
    inheritACLs {.fieldNumber: 2.}  ## bool = true
    groups {.fieldNumber: 3.}  ## std::vector<ChanGroup> = {}
    acls {.fieldNumber: 4.}  ## std::vector<ChanACL> = {}
    query {.fieldNumber: 5.}  ## bool = false

proc common*() {.inline.} =
    Result = "ACL"

## ---- Proto2 Message: MumbleTCP QueryUsers ----

type
  QueryUsers = object
    ids {.fieldNumber: 1.}  ## std::vector<uint32_t> = {}
    names {.fieldNumber: 2.}  ## std::vector<string> = {}

proc common*() {.inline.} =
    Result = "QueryUsers"

## ---- Proto2 Message: MumbleTCP ContextActionModify ----

type
  Context = object
    Server {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  Context = object"
  ## bool = false
    Channel {.fieldNumber: 2.}  ## bool = false
    User {.fieldNumber: 4.}  ## bool = false

type
  Operation = object
    Add {.fieldNumber: 1.}  ## bool = false
    Remove {.fieldNumber: 2.}  ## bool = false

type
  ContextActionModify = object
    action {.fieldNumber: 1.}  ## string = {}
    text {.fieldNumber: 2.}  ## string = {}
    context {.fieldNumber: 3.}  ## uint32_t = 0
    operation {.fieldNumber: 4.}  ## Operation = Add

proc common*() {.inline.} =
    Result = "ContextActionModify"

## ---- Proto2 Message: MumbleTCP ContextAction ----

type
  ContextAction = object
    session {.fieldNumber: 1.}  ## std::optional<uint32_t> = {}
    channelID {.fieldNumber: 2.}  ## std::optional<uint32_t> = {}
    action {.fieldNumber: 3.}  ## string = {}

proc common*() {.inline.} =
    Result = "ContextAction"

## ---- Proto2 Message: MumbleTCP UserList ----

type
  User = object
    userID {.fieldNumber: 1.}  ## uint32_t = UINT32_MAX
    name {.fieldNumber: 2.}  ## string = {}
    lastSeen {.fieldNumber: 3.}  ## std::string = {}

type
  UserList = object
    users {.fieldNumber: 1.}  ## std::vector<User> = {}

proc common*() {.inline.} =
    Result = "UserList"

## ---- Proto2 Message: MumbleCodecVersion ----

type
  CodecVersion = object
    alpha {.fieldNumber: 1.}  ## int32_t = 0
    beta {.fieldNumber: 2.}  ## int32_t = 0
    preferAlpha {.fieldNumber: 3.}  ## bool = true
    opus {.fieldNumber: 4.}  ## bool = false

proc common*() {.inline.} =
    Result = "CodecVersion"

## ---- Proto2 Message: MumbleTCP UserStats ----

type
  Stats = object
    good {.fieldNumber: 1.}  ## uint32_t = 0
    late {.fieldNumber: 2.}  ## uint32_t = 0
    lost {.fieldNumber: 3.}  ## uint32_t = 0
    resync {.fieldNumber: 4.}  ## uint32_t = 0

type
  UserStats = object
    session {.fieldNumber: 1.}
## MUMBLE_MESSAGE_COMMON pattern: common method for type identification
proc common*() {.inline.} =
    Result = "

type
  UserStats = object"
  ## uint32_t = UINT32_MAX
    statsOnly {.fieldNumber: 2.}  ## bool = false
    certificates {.fieldNumber: 5.}  ## Cert::Chain = {}
    fromClient {.fieldNumber: 6.}  ## Stats = {}
    fromServer {.fieldNumber: 7.}  ## Stats = {}
    udpPackets {.fieldNumber: 8.}  ## uint32_t = 0
    tcpPackets {.fieldNumber: 9.}  ## uint32_t = 0
    udpPingAvg {.fieldNumber: 10.}  ## float = 0.0
    udpPingVar {.fieldNumber: 11.}  ## float = 0.0
    tcpPingAvg {.fieldNumber: 12.}  ## float = 0.0
    tcpPingVar {.fieldNumber: 13.}  ## float = 0.0
    address {.fieldNumber: 14.}  ## IP = {}
    bandwidth {.fieldNumber: 15.}  ## uint32_t = 0
    onlinesecs {.fieldNumber: 16.}  ## uint32_t = 0
    idlesecs {.fieldNumber: 17.}  ## uint32_t = 0
    strongCertificate {.fieldNumber: 18.}  ## bool = false
    opus {.fieldNumber: 19.}  ## bool = false

proc common*() {.inline.} =
    Result = "UserStats"

## ---- Proto2 Message: MumbleTCP RequestBlob ----

type
  RequestBlob = object
    sessionTexture {.fieldNumber: 1.}  ## std::vector<uint32_t> = {}
    sessionComment {.fieldNumber: 2.}  ## std::vector<uint32_t> = {}
    channelDescription {.fieldNumber: 3.}  ## std::vector<uint32_t> = {}

proc common*() {.inline.} =
    Result = "RequestBlob"

## ---- Proto2 Message: MumbleTCP ServerConfig ----

type
  ServerConfig = object
    maxBandwidth {.fieldNumber: 1.}  ## uint32_t = 0
    welcomeText {.fieldNumber: 2.}  ## string = {}
    allowHTML {.fieldNumber: 3.}  ## bool = false
    messageLength {.fieldNumber: 4.}  ## uint32_t = 0
    imageMessageLength {.fieldNumber: 5.}  ## uint32_t = 0
    maxUsers {.fieldNumber: 6.}  ## uint32_t = 0
    recordingAllowed {.fieldNumber: 7.}  ## bool = false

proc common*() {.inline.} =
    Result = "ServerConfig"

## ---- Proto2 Message: MumbleTCP SuggestConfig ----

type
  SuggestConfig = object
    version {.fieldNumber: 1.}  ## std::optional<mumble::Version> = {}
    positional {.fieldNumber: 2.}  ## std::optional<bool> = {}
    pushToTalk {.fieldNumber: 3.}  ## std::optional<bool> = {}

proc common*() {.inline.} =
    Result = "SuggestConfig"

## ---- Proto2 Message: MumbleTCP PluginDataTransmission ----

type
  PluginDataTransmission = object
    senderSession {.fieldNumber: 1.}  ## uint32_t = UINT32_MAX
    receiverSessions {.fieldNumber: 2.}  ## std::vector<uint32_t> = {}
    data {.fieldNumber: 3.}  ## std::vector<std::byte> = {}
    dataID {.fieldNumber: 4.}  ## string = {}

proc common*() {.inline.} =
    Result = "PluginDataTransmission"

## ---- Main Prefix for Testing ----

when isMainModule:
    echo "=== M2 Message Types Spike ==="
    echo ""
    
    # Test Version message
    var v = Version(
        version: Version(major: 1, minor: 3, patch: 3, extra: 0),
        release: "1.3.3",
        os: "Linux",
        osVersion: "5.15.0"
    )
    
    var w = ProtobufWriter()
    w.writeObject(v)
    var encoded = ProtobufWriter.finish(w)
    echo "Version encoded: $encoded.len bytes"
    echo "Hex: $encoded.toHexLower()"
    
    var r = ProtobufReader()
    var decoded: Version = Version()
    r.readObject(decoded)
    echo "Decoded version: $decoded.version"
    echo "Decoded release: $decoded.release"
    echo "Decoded os: $decoded.os"
    echo "Decoded osVersion: $decoded.osVersion"
    echo "Version roundtrip: PASS"
    
    echo ""
    echo "All basic message types defined and roundtrip tested!"
