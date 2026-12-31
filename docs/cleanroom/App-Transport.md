# B-6: App/Link/Transport.swift (LinkState, MAVTransport, LinkKind)

File: `App/Link/Transport.swift`. Module: the iPad app target (internal access; the harness compiles the same sources).
Public sources: Apple "Network" framework docs (NWConnection, NWListener), mavlink.io transport overview.
No MAVLinkKit dependency (`import Foundation` only).

## 1. Public interface

```
enum LinkState: Equatable {                       // App, harness (NewCodeScenarios: `(s: LinkState)` sink), UI
    case disconnected
    case connecting(String)
    case open(String)          // transport is open; says nothing about a vehicle talking (heartbeats are tracked elsewhere)
    case failed(String)
    var description: String { get }
    var isActive: Bool { get }
}

protocol MAVTransport: AnyObject {                // App (LinkManager, NWClientTransport, UDPListenTransport, BLETransport, ReplayTransport)
    var onReceive: ((Data) -> Void)? { get set }
    var onStateChange: ((LinkState) -> Void)? { get set }
    func open()
    func close()
    func send(_ data: Data)
}

enum LinkKind: String, CaseIterable, Identifiable, Codable {    // App (ConnectView, RootView), harness (main.swift, NewCodeScenarios)
    case udpListen    // raw "UDP listen"
    case udpConnect   // raw "UDP connect"
    case tcp          // raw "TCP"
    case elrs         // raw "ExpressLRS WiFi"
    case cellular4G   // raw "4G / Internet"
    case ble          // raw "Bluetooth LE"
    var id: String { get }              // = rawValue
    var help: String { get }
    var defaultPort: UInt16 { get }
}
```
Case declaration order is the display order (`allCases`). Raw values are persisted by `@AppStorage("link.kind")` and must not change.

## 2. Behaviour

### 2.1 LinkState
- `isActive` is true for `.connecting` and `.open`, false for `.disconnected` and `.failed`.
- `description` (shown verbatim in the status pill, Diagnostics and Connect screen): `.disconnected` gives `Disconnected`;
  `.connecting(s)` gives `Connecting <s>…` (one U+2026 ellipsis after `<s>`); `.open(s)` gives `s` unchanged;
  `.failed(s)` gives `Failed: <s>`.

### 2.2 MAVTransport contract
- A transport is a byte pipe to the vehicle. It reports state and received bytes through the two optional callbacks, which may be
  invoked **on any queue** (the owner hops queues). The owner assigns each callback **once, before `open()`**, and never reassigns
  them (BUG-032: mutating them from the main queue while the transport's own queue called them was a data race found by Thread
  Sanitizer). Implementations may therefore read the callback properties without synchronisation after `open()`.
- `open()` is called once per instance. `close()` is idempotent; after it, a transport must not report further state. `send` on a
  transport that is not open drops the bytes silently.
- `onReceive` delivers whatever bytes arrived (a UDP datagram, a TCP read, a BLE notification); the receiver parses the stream.

### 2.3 LinkKind
`help` strings (exact, user-visible, shown under the picker):
- udpListen: `Waits for the vehicle on this iPad's port (default 14550). Use for ESP8266/ESP32 telemetry, MAVLink-Router or SITL sending to the iPad's IP.`
- udpConnect: `Sends to a fixed host:port from the iPad port (default 14550) and listens for the answers there. Use for Wi-Fi bridges that wait for a GCS: MAVESP8266 (192.168.4.1:14555), DroneBridge, mavlink-router.`
- tcp: `Connects to a TCP server, e.g. SITL on 5760 or a companion computer / ESP bridge on 5760/2000.`
- elrs: `ExpressLRS TX Backpack in MAVLink mode. Join the "ExpressLRS TX Backpack ……" Wi-Fi (password expresslrs). The iPad sends to the backpack (10.0.0.1:14555) and receives on local port 14550.` (straight double quotes; the placeholder is two U+2026 characters)
- cellular4G: `Connect over Wi-Fi + Internet to a drone on 4G/LTE (ArduPilot vehicle with a companion computer running mavlink-router over a VPN: Tailscale, ZeroTier or WireGuard; never expose MAVLink to the open internet). Uses low-bandwidth cellular stream rates and reconnects when the link stalls.`
- ble: `Bluetooth LE serial bridges using the Nordic UART service or HM-10 style FFE0/FFE1.`

`defaultPort`: udpListen and udpConnect 14550; tcp and cellular4G 5760; elrs 14555; ble 0.

## 3. Tests that pin it
- Harness: `testing/harness/Sources/main.swift` parses `--kind tcp|udpListen|udpConnect|elrs`; every scenario that connects through
  `LinkManager` uses these types (`connect`, `connect_udp_connect`, `link_loss`, `link_loss_udp`, `tcp_drop`, `nc_4g_*`).
  `nc_4g_*` scenarios record `link.$state` and compare `description` strings.
- UI tests (`testing/sim/UITests/BreakTestUITests.swift`): launch with `-link.kind TCP` (raw value `"TCP"`); `test_BUG001_tcpDropHidesBanner`,
  `test_B5_noHeartbeatBannerOnSilence`.
