# async-http-client-closed-channel-repro

Minimal reproducer for `AsyncHTTPClient` (`1.37.1`, commit `d60edb0b2dba4d9f39dce0405e109bd613c3f1e3`) failing a subsequent HTTP/1.1 request with `NIOCore.ChannelError.ioOnClosedChannel` when a server closes a pooled TCP connection without sending `Connection: close`.

## What It Does

1. Starts a local SwiftNIO HTTP/1.1 server on `127.0.0.1` (ephemeral port).
2. Sends `PUT /reject` using `HTTPClient.execute(_:timeout:)`.
3. The server replies `403 Forbidden` (`Content-Length: 0`, without `Connection: close`) and immediately closes the TCP connection (`channel.close(mode: .all)`).
4. Immediately sends `PUT /ok` on the same `HTTPClient`.
5. Repeats for `N` trials (default: `100`) and reports how many times the second `PUT`:
   - succeeded with `200 OK`,
   - threw `ChannelError.ioOnClosedChannel`, and
   - threw `ChannelError.ioOnClosedChannel` without `/ok` ever being observed by the server.

## How to Run

```bash
swift run
# or specify the number of trials:
swift run Repro 200
```

## Observed Output

On macOS (Apple Swift 6.4.2, `async-http-client` `1.37.1`):

```text
Trials: 100
Second PUT returned 200: 51
Second PUT threw ChannelError.ioOnClosedChannel: 49
Closed-channel errors without /ok observed by the server: 49
```

Occasionally `HTTPClientError.remoteConnectionClosed` is also observed when the race lands in `HTTP1ConnectionStateMachine.runNewRequest` instead of `HTTP1Connection.execute0`.

## Expected Behavior

Because no bytes of the second request (`PUT /ok`) have been sent when `HTTP1Connection.execute0` detects `channel.isActive == false`, the connection pool should reschedule the request onto another (or newly opened) connection rather than failing with `ChannelError.ioOnClosedChannel`.
