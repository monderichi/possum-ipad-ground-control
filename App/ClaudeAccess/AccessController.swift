// The on/off switch of Claude access and what the settings page shows. Off at every launch. The server stops when the app
// goes to the background and starts again on return if it was on (iPadOS suspends the app there anyway).

import Combine
import Foundation
import UIKit

struct ClaudeAccessAddress: Equatable, Identifiable {
    var interface: String
    var address: String
    var id: String { interface + address }

    /// 100.64/10 is what Tailscale uses.
    var label: String {
        if interface.hasPrefix("en") { return "Wi-Fi or cable" }
        if interface.hasPrefix("utun") || interface.hasPrefix("ipsec") { return "VPN" }
        return interface.hasPrefix("bridge") ? "Hotspot" : interface
    }

    /// This device's IPv4 addresses that a computer on the same network or VPN could use.
    static func current() -> [ClaudeAccessAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [ClaudeAccessAddress] = []
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            let flags = Int32(entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let sa = entry.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET)
            else { continue }
            let name = String(cString: entry.ifa_name)
            if name.hasPrefix("pdp_ip") { continue } // the mobile network: not listened on
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            if MCPPeerFilter.allows(address: text) == true && !text.hasPrefix("169.254.") {
                out.append(ClaudeAccessAddress(interface: name, address: text))
            }
        }
        return out.sorted { $0.interface < $1.interface }
    }
}

/// Main thread only.
final class ClaudeAccessController: ObservableObject {
    static let defaultPort: UInt16 = 8765

    /// The user's switch.
    @Published private(set) var isOn = false
    @Published private(set) var isListening = false
    @Published private(set) var code = ""
    @Published private(set) var addresses: [ClaudeAccessAddress] = []
    @Published private(set) var requestCount = 0
    @Published private(set) var lastRequest: Date?
    @Published private(set) var problem: String?

    let port: UInt16
    private weak var source: (any ClaudeReadSource)?
    private var server: MCPAccessServer?
    private var service: MCPService?
    private var inBackground = false
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    init(port: UInt16 = ClaudeAccessController.defaultPort) {
        self.port = port
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.inBackground = true
            self.stopServer()
        })
        for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.inBackground else { return }
                self.inBackground = false
                if self.isOn { self.startServer(retries: 3) }
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        server?.stop()
    }

    func attach(_ source: any ClaudeReadSource) { self.source = source }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        problem = nil
        if !on {
            isOn = false
            stopServer()
            return
        }
        let stored = SecretStore.load(service: "claudeAccess", account: "code")
        if stored.utf8.count >= 26 {
            code = stored
        } else if code.isEmpty {
            guard let fresh = MCPAccessCode.make() else { problem = "No random numbers, so no access code."; return }
            code = fresh
            // Without a usable Keychain (an unsigned test build) the code lives until the app is closed.
            SecretStore.save(fresh, service: "claudeAccess", account: "code")
        }
        isOn = true
        requestCount = 0
        lastRequest = nil
        refreshAddresses()
        startServer(retries: 1)
    }

    func newCode() {
        guard let fresh = MCPAccessCode.make() else { return }
        SecretStore.save(fresh, service: "claudeAccess", account: "code")
        code = fresh
        service?.setCode(fresh)
    }

    /// Switches off and removes the code from the Keychain, which can outlive the app. Switching on again makes a new one.
    func deleteCode() {
        setOn(false)
        SecretStore.save("", service: "claudeAccess", account: "code")
        code = ""
    }

    func refreshAddresses() {
        let found = ClaudeAccessAddress.current()
        if found != addresses { addresses = found }
    }

    private func startServer(retries: Int) {
        stopServer()
        guard let source else { problem = "The app is not ready."; isOn = false; return }
        let service = MCPService(source: source, logs: FlightLogFolder(directory: DocumentsStore.shared.tlogs), code: code)
        service.onRequest = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requestCount += 1
                self.lastRequest = Date()
            }
        }
        let server = MCPAccessServer(service: service)
        self.server = server
        self.service = service
        let mine = generation
        server.start(port: port, result: { [weak self] error in
            guard let self, self.generation == mine else { return }
            if let error {
                if retries > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self, self.generation == mine, self.isOn, !self.inBackground else { return }
                        self.startServer(retries: retries - 1)
                    }
                } else {
                    self.problem = error
                    self.isOn = false
                    self.stopServer()
                }
            } else {
                self.isListening = true
            }
        }, failed: { [weak self] error in
            guard let self, self.generation == mine else { return }
            self.problem = error
            self.isOn = false
            self.stopServer()
        })
    }

    private func stopServer() {
        generation += 1
        server?.stop()
        server = nil
        service = nil
        isListening = false
    }
}
