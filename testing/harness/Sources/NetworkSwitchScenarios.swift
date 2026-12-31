import Darwin
import Foundation
import MAVLinkKit

/// The iPad changes network under an open link. Each scenario is its own stand-in vehicle (no fake_drone.py) on free ports.
enum NetworkSwitchScenarios {
    static let all: [String: (Ctx) -> Void] = [
        "probe:net_elrs_ports": elrsPorts,
        "probe:net_udp_return": udpReturn,
        "probe:net_params_resume": paramsResume,
        "probe:net_fixed_port": fixedPort,
    ]

    /// A non-blocking UDP socket on 127.0.0.1.
    final class Peer {
        private let fd = socket(AF_INET, SOCK_DGRAM, 0)
        private(set) var port: UInt16 = 0
        private let sender = MAVLinkSender(systemID: 1, componentID: 1)
        private let parser = MAVLinkParser()
        /// Everything the app sent, decoded, since the last time this was emptied.
        var packets: [MAVLinkPacket] = []

        init() {
            var a = Peer.address(0)
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, length) == 0 ? getsockname(fd, $0, &length) : -1
                }
            }
            port = UInt16(bigEndian: a.sin_port)
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        }

        deinit { Darwin.close(fd) }

        static func address(_ port: UInt16) -> sockaddr_in {
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr.s_addr = inet_addr("127.0.0.1")
            return a
        }

        /// Source ports of everything that arrived since the last call.
        func sources() -> [UInt16] {
            var out: [UInt16] = []
            var buffer = [UInt8](repeating: 0, count: 2048)
            while true {
                var from = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
                }
                if n <= 0 { return out }
                out.append(UInt16(bigEndian: from.sin_port))
                packets += parser.parse(Data(buffer[0..<n]))
            }
        }

        func heartbeat(to port: UInt16) {
            send(MAV.Heartbeat(customMode: 0, type: 2, autopilot: 3, baseMode: 0x01, systemStatus: 3, mavlinkVersion: 3), to: port)
        }

        func send(_ message: MAVLinkMessage, to port: UInt16) {
            let bytes = sender.pack(any: message)
            var to = Peer.address(port)
            _ = withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /// The backpack's web page; nothing listens until `start`.
    final class Page {
        let port: UInt16
        private var fd: Int32 = -1

        init(port: UInt16) { self.port = port }

        func start(json: String) {
            fd = socket(AF_INET, SOCK_STREAM, 0)
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var a = Peer.address(port)
            _ = withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            listen(fd, 8)
            let server = fd
            Thread.detachNewThread {
                while true {
                    let client = accept(server, nil, nil)
                    if client < 0 { return }
                    var buffer = [UInt8](repeating: 0, count: 2048)
                    _ = read(client, &buffer, buffer.count)
                    let reply = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
                    _ = reply.withCString { write(client, $0, strlen($0)) }
                    Darwin.close(client)
                }
            }
        }

        deinit { if fd >= 0 { Darwin.close(fd) } }
    }

    /// A port that was free a moment ago.
    private static func freePort() -> UInt16 { Peer().port }

    /// Connect before the backpack page answers; it then names another send port, and only that port gets telemetry.
    static func elrsPorts(_ c: Ctx) {
        let vehicle = Peer()
        let typed = freePort(), send = freePort(), web = freePort()
        let page = Page(port: web)
        ELRSBackpack.pagePort = web
        defer { ELRSBackpack.pagePort = 80 }
        var beat = Date.distantPast
        func fly() {
            _ = vehicle.sources()
            if Date().timeIntervalSince(beat) >= 0.5 {
                vehicle.heartbeat(to: send)
                beat = Date()
            }
        }

        c.link.connect(kind: .elrs, host: "127.0.0.1", port: vehicle.port, localPort: typed, bleDevice: nil)
        _ = c.waitUntil(8) { fly(); return false }
        c.check("no vehicle on the typed port", !c.vehicle.heartbeatAlive, "state=\(c.link.state.description)")

        page.start(json: "{\"enabled\":false,\"ports\":{\"listen\":\(vehicle.port),\"send\":\(send)}}")
        let off = c.waitUntil(8) { fly(); if case .failed = c.link.state { return true } else { return false } }
        c.check("MAVLink off on the backpack is shown", off != nil, "state=\(c.link.state.description)")

        let on = Page(port: freePort())
        on.start(json: "{\"enabled\":true,\"ports\":{\"listen\":\(vehicle.port),\"send\":\(send)}}")
        ELRSBackpack.pagePort = on.port
        let t = c.waitUntil(12) { fly(); return c.vehicle.heartbeatAlive }
        c.check("link comes up on the page's port by itself", t != nil, "state=\(c.link.state.description)")
        c.metric("elrs_ports_recovery_s", t.map { String(format: "%.1f", $0) } ?? "timeout")
        _ = c.waitUntil(1) { fly(); return false }
        c.check("state is open again", { if case .open = c.link.state { return true } else { return false } }(), c.link.state.description)
    }

    /// The peer stops hearing the app's socket (as after a network change) and answers only a new one.
    static func udpReturn(_ c: Ctx) {
        let vehicle = Peer()
        var current: UInt16 = 0
        var stale: Set<UInt16> = []
        var seen: Set<UInt16> = []
        var beat = Date.distantPast
        var flickered = false
        func fly() {
            for port in vehicle.sources() where !stale.contains(port) {
                current = port
                seen.insert(port)
            }
            if current != 0, Date().timeIntervalSince(beat) >= 0.5 {
                vehicle.heartbeat(to: current)
                beat = Date()
            }
            if case .open = c.link.state {} else { flickered = true }
        }

        // local port 0: every new socket of the app has a new source port
        c.link.connect(kind: .udpConnect, host: "127.0.0.1", port: vehicle.port, localPort: 0, bleDevice: nil)
        let up = c.waitUntil(8) { fly(); return c.vehicle.heartbeatAlive }
        c.check("vehicle heard", up != nil, "state=\(c.link.state.description)")
        flickered = false
        _ = c.waitUntil(12) { fly(); return false }
        c.check("a link that receives keeps its socket", seen.count == 1, "\(seen.count) sockets")

        stale = seen
        current = 0
        let lost = c.waitUntil(8) { fly(); return !c.vehicle.heartbeatAlive }
        c.check("silence is noticed", lost != nil, "")
        let back = c.waitUntil(16) { fly(); return c.vehicle.heartbeatAlive }
        c.check("a new socket brings the vehicle back", back != nil, "sockets=\(seen.count)")
        c.metric("udp_recovery_after_loss_s", back.map { String(format: "%.1f", $0) } ?? "timeout")
        c.check("the state text stayed open", !flickered, c.link.state.description)

        let t0 = Date()
        c.link.disconnect()
        c.check("Disconnect returns at once", Date().timeIntervalSince(t0) < 0.5 && c.link.state == .disconnected, c.link.state.description)
    }

    /// ExpressLRS and UDP connect use a fixed iPad port. The new socket after a silence has to get the same port again.
    static func fixedPort(_ c: Ctx) {
        let vehicle = Peer()
        let local = freePort()
        var beat = Date.distantPast
        var silent = false
        var others: Set<UInt16> = []
        var heardFromApp = Date.distantPast
        func fly() {
            for port in vehicle.sources() {
                heardFromApp = Date()
                if port != local { others.insert(port) }
            }
            if !silent, Date().timeIntervalSince(beat) >= 0.5 {
                vehicle.heartbeat(to: local)
                beat = Date()
            }
        }

        c.link.connect(kind: .udpConnect, host: "127.0.0.1", port: vehicle.port, localPort: local, bleDevice: nil)
        c.check("vehicle heard", c.waitUntil(8) { fly(); return c.vehicle.heartbeatAlive } != nil, "state=\(c.link.state.description)")
        silent = true
        _ = c.waitUntil(24) { fly(); return false } // two restarts: after 8 s, then at most every 10 s
        c.check("the app still sends", Date().timeIntervalSince(heardFromApp) < 3, "last \(Date().timeIntervalSince(heardFromApp)) s ago")
        silent = false
        let back = c.waitUntil(8) { fly(); return c.vehicle.heartbeatAlive }
        c.check("the vehicle is heard again on the same port", back != nil, "state=\(c.link.state.description)")
        c.check("no other port was used", others.isEmpty, "\(others)")
        c.check("state is open", { if case .open = c.link.state { return true } else { return false } }(), c.link.state.description)
    }

    /// The real copter on 2026-12-30: the first parameters arrive, then the link is silent for longer than the download
    /// waits, then it is back.
    static func paramsResume(_ c: Ctx) {
        let vehicle = Peer()
        let total = 200, first = 30
        var app: UInt16 = 0
        var beat = Date.distantPast
        var silent = false
        var lists = 0
        func value(_ i: Int) {
            vehicle.send(MAV.ParamValue(paramValue: Float(i), paramCount: UInt16(total), paramIndex: UInt16(i),
                                        paramId: MAVString.encode("TEST_\(i)", length: 16), paramType: 9), to: app)
        }
        func fly() {
            app = vehicle.sources().last ?? app
            let packets = vehicle.packets
            vehicle.packets = []
            guard !silent, app != 0 else { return }
            if Date().timeIntervalSince(beat) >= 0.5 {
                vehicle.heartbeat(to: app)
                beat = Date()
            }
            for p in packets {
                if p.messageID == MAV.ParamRequestList.mavInfo.id {
                    lists += 1
                    for i in 0..<first { value(i) }
                    silent = true
                    return
                } else if let r = p.decode(MAV.ParamRequestRead.self), r.paramIndex >= 0 {
                    value(Int(r.paramIndex))
                }
            }
        }

        c.link.connect(kind: .udpConnect, host: "127.0.0.1", port: vehicle.port, localPort: 0, bleDevice: nil)
        let failed = c.waitUntil(30) {
            fly()
            if case .failed = c.link.params.downloadState { return !c.vehicle.heartbeatAlive }
            return false
        }
        c.check("download gives up while the vehicle is silent", failed != nil, "\(c.link.params.downloadState)")
        silent = false
        let done = c.waitUntil(40) {
            fly()
            if case .complete = c.link.params.downloadState { return true }
            return false
        }
        c.check("download goes on by itself", done != nil, "\(c.link.params.downloadState)")
        c.check("all parameters are there", c.link.params.params.count == total, "\(c.link.params.params.count) of \(total)")
        c.check("the list was asked for once", lists == 1, "\(lists)")
        c.metric("params_resume_s", done.map { String(format: "%.1f", $0) } ?? "timeout")
    }
}
