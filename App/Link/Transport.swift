// Clean-room reimplementation from docs/cleanroom/App-Transport.md and public sources (Apple Network framework docs, mavlink.io transport overview); see docs/CLEANROOM_LOG.md

import Foundation

/// State of the byte pipe to the vehicle. `.open` says nothing about a vehicle talking.
enum LinkState: Equatable {
    case disconnected
    case connecting(String)
    case open(String)
    case failed(String)

    var description: String {
        switch self {
        case .disconnected:
            return "Disconnected"
        case .connecting(let s):
            return "Connecting \(s)\u{2026}"
        case .open(let s):
            return s
        case .failed(let s):
            return "Failed: \(s)"
        }
    }

    var isActive: Bool {
        switch self {
        case .connecting, .open:
            return true
        case .disconnected, .failed:
            return false
        }
    }
}

/// A byte pipe to the vehicle. Callbacks may be invoked on any queue; the owner assigns each once, before `open()`.
protocol MAVTransport: AnyObject {
    var onReceive: ((Data) -> Void)? { get set }
    var onStateChange: ((LinkState) -> Void)? { get set }
    func open()
    func close()
    func send(_ data: Data)
}

/// Link types in display order. Raw values are persisted by `@AppStorage("link.kind")`.
enum LinkKind: String, CaseIterable, Identifiable, Codable {
    case udpListen = "UDP listen"
    case udpConnect = "UDP connect"
    case tcp = "TCP"
    case elrs = "ExpressLRS WiFi"
    case cellular4G = "4G / Internet"
    case ble = "Bluetooth LE"

    var id: String { rawValue }

    var help: String {
        switch self {
        case .udpListen:
            return "Waits for the vehicle on this iPad's port (default 14550). Use for ESP8266/ESP32 telemetry, MAVLink-Router or SITL sending to the iPad's IP."
        case .udpConnect:
            return "Sends to a fixed host:port from the iPad port (default 14550) and listens for the answers there. Use for Wi-Fi bridges that wait for a GCS: MAVESP8266 (192.168.4.1:14555), DroneBridge, mavlink-router."
        case .tcp:
            return "Connects to a TCP server, e.g. SITL on 5760 or a companion computer / ESP bridge on 5760/2000."
        case .elrs:
            return "ExpressLRS TX Backpack in MAVLink mode. Join the \"ExpressLRS TX Backpack \u{2026}\u{2026}\" Wi-Fi (password expresslrs). The iPad sends to the backpack (10.0.0.1:14555) and receives on local port 14550."
        case .cellular4G:
            return "Connect over Wi-Fi + Internet to a drone on 4G/LTE (ArduPilot vehicle with a companion computer running mavlink-router over a VPN: Tailscale, ZeroTier or WireGuard; never expose MAVLink to the open internet). Uses low-bandwidth cellular stream rates and reconnects when the link stalls."
        case .ble:
            return "Bluetooth LE serial bridges using the Nordic UART service or HM-10 style FFE0/FFE1."
        }
    }

    var defaultPort: UInt16 {
        switch self {
        case .udpListen, .udpConnect:
            return 14550
        case .tcp, .cellular4G:
            return 5760
        case .elrs:
            return 14555
        case .ble:
            return 0
        }
    }
}
