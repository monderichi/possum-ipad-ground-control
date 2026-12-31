import Foundation

/// Review CR-APP-1, macOS check 5: every Disconnect must really close the UDP socket (iPad port 14550, the ELRS link),
/// and the next Connect must receive again. Run it in a release build too (HARNESS_CONFIG=release): the bug it guards
/// against (`close()` capturing `self` weakly) depends on optimised object lifetimes.
enum ReconnectScenario {
    static let all: [String: (Ctx) -> Void] = ["reconnect_udp": run]

    /// UDP sockets of this process bound to `port`.
    static func openSockets(port: UInt16) -> Int {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-a", "-p", "\(ProcessInfo.processInfo.processIdentifier)", "-iUDP:\(port)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        return lines.filter { $0.contains(":\(port)") }.count
    }

    static func run(_ c: Ctx) {
        for cycle in 1...5 {
            c.connect()
            let t = c.waitUntil(8) { c.vehicle.heartbeatAlive && c.vehicle.systemID != nil && c.vehicle.position != nil }
            c.check("cycle \(cycle): telemetry arrives", t != nil, "state=\(c.link.state.description)")
            let open = openSockets(port: c.args.localPort)
            c.check("cycle \(cycle): one socket on \(c.args.localPort)", open == 1, "\(open)")
            c.link.disconnect()
            c.pump(1.0)
            let left = openSockets(port: c.args.localPort)
            c.check("cycle \(cycle): socket closed after Disconnect", left == 0, "\(left)")
        }
    }
}
