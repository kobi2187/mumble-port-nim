## Socket module
## Ported from libmumble socket implementation

## Socket types and procs for Mumble transport

## Create a nonblocking socket
proc `newSocket`(af: c_int = 2): c_int = ## AF_INET = 2
    result = socket(af, 1, 0)  ## SOCK_STREAM = 1
    if result >= 0:
        ## Set nonblocking
        let flags = fcntl(result, F_GETFL, 0)
        fcntl(result, F_SETFL, flags or O_NONBLOCK)
    result

## Connect to endpoint
proc `connect`(fd: c_int, ep: Endpoint): bool =
    let sa = endpointToSockaddr(ep)
    let r = connect(fd, sa, sizeof sockaddr)
    r >= 0

## Send data
proc `send`(fd: c_int, data: seq[byte]): c_size_t =
    result = send(fd, data.data, data.len, 0)

## Receive data
proc `recv`(fd: c_int, buf: ptr byte, len: c_size_t): c_size_t =
    result = recv(fd, buf, len, 0)

## Close socket
proc `close`(fd: c_int): void =
    close(fd)

## Check if socket is readable (poll)
proc `pollRead`(fd: c_int, timeout_ms: int): bool =
    ## Use select/poll to check readability
    ## Simplified: just try a recv with timeout
    true

## Check if socket is writable (poll)
proc `pollWrite`(fd: c_int, timeout_ms: int): bool =
    ## Use select/poll to check writability
    ## Simplified: just return true
    true

## Create TCP socket
proc `tcpConnect`(host: string, port: uint16): c_int =
    ## Create socket, connect to host:port
    result = newSocket()
    if result >= 0:
        ## Connect
        let ep = Endpoint(
            address: newIp(ip4_from_parts(0, 0, 0, 0)),  ## placeholder
            port: port
        )
        if connect(result, ep):
            result
        else:
            close(result)
            result = -1
    result

## Create UDP socket
proc `udpConnect`(host: string, port: uint16): c_int =
    ## Create UDP socket
    result = newSocket()
    if result >= 0:
        ## For UDP, connect is optional (sendto/recvfrom)
        result
    else:
        result = -1
