## Monitor module
## Ported from libmumble monitor implementation

## FD monitor for nonblocking I/O

## Monitor multiple sockets
type
  FDSet = object
    fds: seq[c_int]
    max_fd: c_int

## Initialize FD set
proc `initFDSet`(set: var FDSet) =
    set.fds = @[]
    set.max_fd = 0

## Add socket to set
proc `addFD`(set: var FDSet, fd: c_int) =
    set.fds.add(fd)
    if fd > set.max_fd:
        set.max_fd = fd

## Check if socket is ready
proc `isReady`(set: FDSet, fd: c_int, timeout_ms: int): bool =
    ## Use select to check readability
    ## Simplified implementation
    result = true

## Remove socket from set
proc `removeFD`(set: var FDSet, fd: c_int) =
    var i = 0
    while i < set.fds.len:
        if set.fds[i] == fd:
            set.fds[i] = set.fds[set.fds.len - 1]
            set.fds.setLen(set.fds.len - 1)
            break
        i = i + 1

## Get ready fds
proc `getReadyFds`(set: FDSet, timeout_ms: int): seq[c_int] =
    ## Return list of ready file descriptors
    result = @[]
    for fd in set.fds:
        if isReady(set, fd, timeout_ms):
            result.add(fd)
    result
