# B-6: App/Link/NetworkTransports.swift (UDPListenTransport, NWClientTransport)

File: `App/Link/NetworkTransports.swift`. Implements `MAVTransport` ([App-Transport.md](App-Transport.md)) on Apple's Network framework.
Public sources: Apple Network framework docs (NWConnection, NWListener, NWParameters `requiredLocalEndpoint`, `allowLocalEndpointReuse`,
`requiredInterfaceType`, NWProtocolTCP.Options keepalive and `connectionTimeout`, `receiveMessage`), ExpressLRS Backpack docs
(TX Backpack Wi-Fi MAVLink, `http://10.0.0.1/mavlink`), mavlink-router / MAVESP8266 READMEs.

Platform constraints (reasons): the app is sideloaded with a free Apple ID, so there is **no UDP broadcast/multicast receive**
(restricted entitlement) and no USB serial; every link is unicast. iPadOS shows the Local Network permission prompt the first time a
socket talks to the LAN (`NSLocalNetworkUsageDescription` is in Info.plist).

## 1. Public interface

```
final class UDPListenTransport: MAVTransport {                    // App (LinkManager)
    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?
    init(port: UInt16)
    func open(); func close(); func send(_ data: Data)
}

final class NWClientTransport: MAVTransport {                     // App (LinkManager: construction, stall watchdog)
    enum Proto { case udp, tcp }
    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?
    init(host: String, port: UInt16, proto: Proto, localPort: UInt16? = nil, wifiOnly: Bool = false, keepalive: Bool = false)
    func open(); func close(); func send(_ data: Data)
    func restart()                                                // App (LinkManager stall watchdog only)
}
```
Both are internal, `final`. Private members (queues, generation counter) are implementation detail; the contracts below bind them.

## 2. UDPListenTransport

- Own serial `DispatchQueue` (label `link.udp.listen`); all callbacks come from it.
- `open()`: a port that cannot form an `NWEndpoint.Port` reports `.failed("Invalid port <n>")` and stops. Otherwise report
  `.connecting("UDP :<port>")`, create an `NWListener` with UDP parameters and `allowLocalEndpointReuse = true` on that port.
  Listener `.ready` gives `.open("Listening on UDP <port>")`; listener `.failed(e)` gives `.failed(e.localizedDescription)`;
  `.cancelled` gives `.disconnected`. A thrown listener-creation error gives `.failed(error.localizedDescription)`.
- Each incoming flow (one remote ip:port) is remembered by its remote endpoint; a new flow from an already known endpoint
  replaces and cancels the old one; a flow that fails or is cancelled is forgotten. Each flow is read with `receiveMessage`; non-empty
  datagrams go to `onReceive`; reading continues until a receive error.
- `send(data)`: runs on the queue and goes **to every known peer**. Before any datagram has arrived there is nobody to send to and the
  bytes are dropped (a UDP-listen link only transmits after the vehicle was heard).
- `close()`: on the queue, cancels all peers, clears them, cancels and drops the listener.

## 3. NWClientTransport

Own serial queue (label `link.nw.client`). Fixed remote `host:port`; UDP or TCP.

### 3.1 Parameters
- UDP: plain UDP options. If `localPort` is set (and valid): `requiredLocalEndpoint` = IPv4 any : `localPort` and
  `allowLocalEndpointReuse = true`, so the socket is bound to that fixed port and connected to the remote. Reason (ExpressLRS backpack,
  MAVESP8266, DroneBridge): these bridges answer to `<iPad IP>:<GCS port>` from their own listen port, not to the source port of our
  packets. With an ephemeral source port nothing is received (a loopback test with a simulated backpack received everything with bind
  14550 + connect 14555 and nothing with an ephemeral port). The reply comes from the bridge's listen port, which equals the peer of our
  connected socket, so the socket accepts it.
- TCP: `noDelay = true`, `connectionTimeout = 10` s. With `keepalive`: keepalive enabled, idle 5 s, interval 2 s, count 3
  (P-04: a dead LTE path is detected in about 11 s instead of minutes).
- `wifiOnly` sets `requiredInterfaceType = .wifi` (bridge hotspots have no internet; never let iPadOS route over cellular or a VPN).
- A fresh `NWParameters` is built for every (re)start; parameters are never reused.

### 3.2 State machine (a generation counter is bumped on every start; every callback checks "my generation is current and not closed")
- `open()`: empty host or invalid port reports `.failed("Invalid host or port")` immediately, no connection. Otherwise, on the queue:
  clear the closed flag and start.
- start: bump generation, report `.connecting(label)`, create the `NWConnection` to host:port, start it on the queue, start receiving.
  `label` = `"UDP host:port"` or `"TCP host:port"`, followed by `" (iPad :<localPort>)"` when `localPort` is set.
- `.ready` reports `.open(label)`.
- `.waiting(error)` (no Wi-Fi yet, Local Network prompt pending or denied, no route) reports `.connecting("<label>: <explanation>")` and
  **2 s later** restarts the same NWConnection (the framework does not always recover on its own), provided the generation is still current.
- `.failed(error)` reports `.failed(<explanation>)` and **retries in 2 s** by cancelling and starting a fresh connection, for UDP **and
  TCP**, repeating until the owner closes (BUG-001: TCP used to stay failed for good after a reset or refused connection, for example a SITL
  or bridge restart, so the UI showed a stale state).
- `.cancelled` and other states: no report.
- Late callbacks (state or data) from a replaced or closed connection are ignored (generation check).

### 3.3 Receive
- UDP: `receiveMessage` loop; non-empty datagram goes to `onReceive`. On a receive **error** (for example ICMP port unreachable while the
  bridge boots) the loop is not abandoned: it retries after 0.5 s while the generation is current.
- TCP: `receive(minimumIncompleteLength 1, maximumLength 65536)` loop; data goes to `onReceive`. If the stream completes (remote closed)
  report `.failed("Connection closed by remote · reconnecting")` (middle dot U+00B7) and retry in 2 s (BUG-001). On an error without
  completion the loop ends and the connection's own `.failed` handler takes over.

### 3.4 send / close / restart
- `send`: on the queue, uses the current connection if any, otherwise drops silently.
- `close()`: on the queue sets closed, cancels and drops the connection. Nothing is reported afterwards.
- `restart()`: on the queue, if not closed, cancel the connection and start a fresh one (new generation; `.connecting` is reported).
  Not rate limited here (LinkManager limits it).

### 3.5 Error wording (`explain`), exact
- DNS error code -65570 (policy denied, Local Network permission refused): `Local Network access denied (Settings › Possum Pilot › Local Network)` (U+203A).
- POSIX `EADDRINUSE`: `iPad port already in use. Close other GCS apps or change the iPad port.`
- POSIX `ENETUNREACH` or `EHOSTUNREACH`: `Not reachable. Is the iPad joined to the vehicle's Wi-Fi?`
- POSIX `ECONNREFUSED`: `Connection refused (nothing listening on that port)`
- Anything else: the error's `localizedDescription`.

### 3.6 ExpressLRS backpack facts the design relies on (ExpressLRS Backpack docs)
AP SSID `ExpressLRS TX Backpack XXXXXX`, password `expresslrs`, IP 10.0.0.1. One UDP socket bound to its *listen* port (default 14555) both
receives and sends. Until it has received a packet it sends to broadcast; after the first packet it stores the sender's IP (not the port)
and unicasts to `<IP>:<send port>` (default 14550; some backpacks use 14551). LinkManager's 1 Hz GCS heartbeat is what teaches it the iPad's
IP. See [App-LinkManager.md](App-LinkManager.md) §2.3.

## 4. Tests that pin it
- Harness scenarios (`testing/scenarios/run.py`): `connect_udp_connect` (UDP connect bound to 14550, drone on 14555), `tcp_drop` (BUG-001:
  drone restarted, link recovers), `link_loss_udp`, `lossy_link`, `lossy_link_corrupt`, `blackout` (UDP listen path), `nc_4g_stall`,
  `nc_4g_stall_silent`, `nc_4g_udp_stall` (restart expected), `nc_tcp_stall` (plain TCP too, since the 2026-12-27 audit), `nc_tcp_quiet_port` (an open port that never
  talked is not restarted), `nc_tcp_late_command*` (nothing arrives after "no answer"), `connect_spam`.
- UI test `test_BUG001_tcpDropHidesBanner`.
- No test asserts the error strings; they are user-visible requirements.
