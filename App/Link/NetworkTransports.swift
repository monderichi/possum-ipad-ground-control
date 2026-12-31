// Clean-room reimplementation from docs/cleanroom/App-NetworkTransports.md and public sources (Apple Network framework docs: NWConnection, NWListener, NWParameters, NWProtocolTCP.Options; ExpressLRS Backpack docs; mavlink-router / MAVESP8266 READMEs); see docs/CLEANROOM_LOG.md

import Foundation
import Network

// MARK: - UDP listen

/// Waits for datagrams on a local UDP port and answers every peer it has heard from.
final class UDPListenTransport: MAVTransport {
    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?

    private let port: UInt16
    private let queue = DispatchQueue(label: "link.udp.listen")
    private var listener: NWListener?
    private var peers: [NWEndpoint: NWConnection] = [:]
    private var closed = false

    init(port: UInt16) {
        self.port = port
    }

    func open() {
        queue.async { [weak self] in
            self?.closed = false
            self?.startListener()
        }
    }

    func close() {
        // Review CR-APP-1 R1: capture self strongly, so the socket is cancelled even when the caller drops its last
        // reference right after close() (LinkManager.disconnect does exactly that).
        queue.async {
            self.closed = true
            for (_, peer) in self.peers {
                peer.cancel()
            }
            self.peers.removeAll()
            let l = self.listener
            self.listener = nil
            l?.cancel()
        }
    }

    func send(_ data: Data) {
        queue.async { [weak self] in
            guard let self = self else { return }
            for (_, peer) in self.peers {
                peer.send(content: data, completion: .contentProcessed({ _ in }))
            }
        }
    }

    // MARK: private (all on `queue`)

    private func startListener() {
        guard port != 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            onStateChange?(.failed("Invalid port \(port)"))
            return
        }
        onStateChange?(.connecting("UDP :\(port)"))
        let params = NWParameters.udp
        params.allowLocalEndpointReuse = true
        let newListener: NWListener
        do {
            newListener = try NWListener(using: params, on: nwPort)
        } catch {
            // Also while the network is still changing: once is not enough.
            onStateChange?(.failed(error.localizedDescription))
            startAgainLater()
            return
        }
        listener = newListener
        let listenPort = port
        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self = self, let current = newListener, self.listener === current else { return }
            switch state {
            case .ready:
                self.onStateChange?(.open("Listening on UDP \(listenPort)"))
            case .failed(let error):
                self.onStateChange?(.failed(error.localizedDescription))
                // A network change can end the listener for good.
                self.listener = nil
                current.cancel()
                self.startAgainLater()
            case .cancelled:
                self.onStateChange?(.disconnected)
            default:
                break
            }
        }
        newListener.newConnectionHandler = { [weak self] connection in
            guard let self = self else {
                connection.cancel()
                return
            }
            self.accept(connection)
        }
        newListener.start(queue: queue)
    }

    private func startAgainLater() {
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, !self.closed, self.listener == nil else { return }
            self.startListener()
        }
    }

    private func accept(_ connection: NWConnection) {
        let key = connection.endpoint
        if let old = peers[key] {
            old.cancel()
        }
        peers[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.queue.async {
                    guard let self = self else { return }
                    if self.peers[key] === connection {
                        self.peers.removeValue(forKey: key)
                    }
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveLoop(connection)
    }

    private func receiveLoop(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                self.onReceive?(data)
            }
            if error != nil {
                return
            }
            self.receiveLoop(connection)
        }
    }
}

// MARK: - UDP / TCP client

/// A UDP or TCP connection to a fixed host:port, with automatic reconnects.
final class NWClientTransport: MAVTransport {
    enum Proto { case udp, tcp }

    var onReceive: ((Data) -> Void)?
    var onStateChange: ((LinkState) -> Void)?

    private let host: String
    private let port: UInt16
    private let proto: Proto
    private let localPort: UInt16?
    private let wifiOnly: Bool
    private let keepalive: Bool

    private let queue = DispatchQueue(label: "link.nw.client")
    private var connection: NWConnection?
    private var generation = 0
    private var closed = false
    private var lastReceive = Date.distantPast
    /// Only a ready connection takes data: anything else would keep it and deliver it once the path works.
    private var ready = false
    private var waitRetryPending = false
    private var pathCheckPending = false

    init(host: String, port: UInt16, proto: Proto, localPort: UInt16? = nil, wifiOnly: Bool = false, keepalive: Bool = false) {
        self.host = host
        self.port = port
        self.proto = proto
        self.localPort = localPort
        self.wifiOnly = wifiOnly
        self.keepalive = keepalive
    }

    func open() {
        guard !host.isEmpty, port != 0, NWEndpoint.Port(rawValue: port) != nil else {
            queue.async { [weak self] in
                self?.onStateChange?(.failed("Invalid host or port"))
            }
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.closed = false
            self.start()
        }
    }

    func close() {
        // Review CR-APP-1 R1: capture self strongly, so the socket is cancelled even when the caller drops its last
        // reference right after close() (LinkManager.disconnect does exactly that).
        queue.async {
            self.closed = true
            self.ready = false
            self.generation += 1
            let c = self.connection
            self.connection = nil
            // A command that waits in a dead connection must not reach the vehicle later. Telemetry comes many times a
            // second, so silence means dead; a live connection is closed properly, with everything sent.
            if self.proto == .tcp, Date().timeIntervalSince(self.lastReceive) > 2 {
                c?.forceCancel()
            } else {
                c?.cancel()
            }
        }
    }

    func send(_ data: Data) {
        queue.async { [weak self] in
            guard let self = self, self.ready, let c = self.connection else { return }
            c.send(content: data, completion: .contentProcessed({ _ in }))
        }
    }

    /// Cancels the connection and starts a fresh one (used by the owner's stall watchdog). `quiet` leaves out the
    /// "connecting" state, so a vehicle that is only switched off does not make the status text jump every few seconds.
    func restart(quiet: Bool = false) {
        queue.async { [weak self] in
            guard let self = self, !self.closed else { return }
            self.start(announce: !quiet)
        }
    }

    /// The app gave up on an answer. On a silent TCP connection the message may still wait and arrive much later: drop
    /// the connection with everything in it. `dropped` runs when that happened.
    func dropIfSilent(dropped: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self = self, !self.closed, self.proto == .tcp, self.ready,
                  Date().timeIntervalSince(self.lastReceive) > 2 else { return }
            self.start()
            dropped()
        }
    }

    // MARK: private (all on `queue`)

    private var effectiveLocalPort: UInt16? {
        if let lp = localPort, lp != 0 {
            return lp
        }
        return nil
    }

    private var label: String {
        var s = (proto == .udp ? "UDP " : "TCP ") + "\(host):\(port)"
        if let lp = effectiveLocalPort {
            s += " (iPad :\(lp))"
        }
        return s
    }

    private func makeParameters() -> NWParameters {
        let params: NWParameters
        switch proto {
        case .udp:
            params = NWParameters.udp
            if let lp = effectiveLocalPort, let nwLocal = NWEndpoint.Port(rawValue: lp) {
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host.ipv4(IPv4Address.any), port: nwLocal)
                params.allowLocalEndpointReuse = true
            }
        case .tcp:
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            tcp.connectionTimeout = 10
            if keepalive {
                tcp.enableKeepalive = true
                tcp.keepaliveIdle = 5
                tcp.keepaliveInterval = 2
                tcp.keepaliveCount = 3
            }
            params = NWParameters(tls: nil, tcp: tcp)
        }
        if wifiOnly {
            params.requiredInterfaceType = .wifi
        }
        return params
    }

    private func start(announce: Bool = true) {
        waitRetryPending = false
        pathCheckPending = false
        generation += 1
        let gen = generation
        let old = connection
        connection = nil
        ready = false
        // Not cancel(): that would still deliver what waits in a stalled TCP connection, so an old command could reach
        // the vehicle long after a newer one.
        old?.forceCancel()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            onStateChange?(.failed("Invalid host or port"))
            return
        }
        if announce { onStateChange?(.connecting(label)) }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: makeParameters())
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            self?.handleState(state, connection: conn, generation: gen)
        }
        // After a change of network a socket can stay "ready" and hear nothing ever again. These are only hints:
        // a connection that still receives is left alone.
        conn.viabilityUpdateHandler = { [weak self] viable in
            if !viable { self?.checkPath(generation: gen) }
        }
        conn.betterPathUpdateHandler = { [weak self] better in
            if better { self?.checkPath(generation: gen) }
        }
        conn.start(queue: queue)
        switch proto {
        case .udp:
            receiveUDP(conn, generation: gen)
        case .tcp:
            receiveTCP(conn, generation: gen)
        }
    }

    private func isCurrent(_ gen: Int) -> Bool {
        return !closed && gen == generation
    }

    private func checkPath(generation gen: Int) {
        guard isCurrent(gen), ready, !pathCheckPending else { return }
        pathCheckPending = true
        let since = Date()
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self, self.isCurrent(gen) else { return }
            self.pathCheckPending = false
            if self.lastReceive < since { self.start() }
        }
    }

    private func handleState(_ state: NWConnection.State, connection conn: NWConnection, generation gen: Int) {
        guard isCurrent(gen) else { return }
        switch state {
        case .ready:
            ready = true
            onStateChange?(.open(label))
        case .waiting(let error):
            ready = false
            onStateChange?(.connecting("\(label): \(NWClientTransport.explain(error))"))
            // One retry at a time: every retry can report .waiting again.
            guard !waitRetryPending else { return }
            waitRetryPending = true
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self, self.isCurrent(gen), self.connection === conn else { return }
                self.waitRetryPending = false
                if !self.ready { conn.restart() }
            }
        case .failed(let error):
            ready = false
            onStateChange?(.failed(NWClientTransport.explain(error)))
            scheduleRestart(generation: gen)
        default:
            break
        }
    }

    private func scheduleRestart(generation gen: Int) {
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, self.isCurrent(gen) else { return }
            self.start()
        }
    }

    private func receiveUDP(_ conn: NWConnection, generation gen: Int) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self = self, self.isCurrent(gen) else { return }
            if let data = data, !data.isEmpty {
                self.lastReceive = Date()
                self.onReceive?(data)
            }
            if error != nil {
                // For example ICMP port unreachable while the bridge boots: keep trying.
                self.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.isCurrent(gen) else { return }
                    self.receiveUDP(conn, generation: gen)
                }
            } else {
                self.receiveUDP(conn, generation: gen)
            }
        }
    }

    private func receiveTCP(_ conn: NWConnection, generation gen: Int) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self, self.isCurrent(gen) else { return }
            if let data = data, !data.isEmpty {
                self.lastReceive = Date()
                self.onReceive?(data)
            }
            if isComplete {
                self.ready = false
                self.onStateChange?(.failed("Connection closed by remote \u{00B7} reconnecting"))
                self.scheduleRestart(generation: gen)
                return
            }
            if error != nil {
                // The connection's own .failed handler takes over.
                return
            }
            self.receiveTCP(conn, generation: gen)
        }
    }

    // MARK: error wording

    static func explain(_ error: Error) -> String {
        if let nw = error as? NWError {
            switch nw {
            case .dns(let code):
                if code == -65570 {
                    return "Local Network access denied (Settings \u{203A} Possum Pilot \u{203A} Local Network)"
                }
            case .posix(let code):
                switch code {
                case .EADDRINUSE:
                    return "iPad port already in use. Close other GCS apps or change the iPad port."
                case .ENETUNREACH, .EHOSTUNREACH:
                    return "Not reachable. Is the iPad joined to the vehicle's Wi-Fi?"
                case .ECONNREFUSED:
                    return "Connection refused (nothing listening on that port)"
                default:
                    break
                }
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
