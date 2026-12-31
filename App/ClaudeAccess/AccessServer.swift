// The listening socket, built on Apple's Network framework (NWListener, NWConnection, NWEndpoint). It accepts only
// local peers, limits the number of connections and the time a request may take, and hands whole requests to MCPService
// on a background queue.

import Foundation
import Network

final class MCPAccessServer {
    struct Limits {
        var connections = 8
        /// To receive a whole request (also an idle kept-alive connection) and to send an answer.
        var seconds: TimeInterval = 15
    }

    private let service: MCPService
    private let limits: Limits
    private let queue = DispatchQueue(label: "claude.access.net")
    private let work = DispatchQueue(label: "claude.access.work")
    // `queue` only.
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]

    init(service: MCPService, limits: Limits = Limits()) {
        self.service = service
        self.limits = limits
    }

    /// `result` is called once, on the main queue: nil when listening, else why not.
    /// `failed` reports a listener that stops later.
    func start(port: UInt16, result: @escaping (String?) -> Void, failed: @escaping (String) -> Void) {
        queue.async { [self] in
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let parameters = NWParameters(tls: nil, tcp: tcp)
            parameters.allowLocalEndpointReuse = true
            // A mobile network can hand out 100.64/10 addresses too: never listen on it directly (a VPN over it still works).
            parameters.prohibitedInterfaceTypes = [.cellular]
            var answered = false
            let answer: (String?) -> Void = { error in
                if answered {
                    if let error { DispatchQueue.main.async { failed(error) } }
                    return
                }
                answered = true
                DispatchQueue.main.async { result(error) }
            }
            guard let nwPort = NWEndpoint.Port(rawValue: port), let l = try? NWListener(using: parameters, on: nwPort) else {
                answer("Port \(port) cannot be opened.")
                return
            }
            l.stateUpdateHandler = { [weak self, weak l] state in
                switch state {
                case .ready:
                    answer(nil)
                case .failed(let e), .waiting(let e):
                    l?.cancel()
                    if self?.listener === l { self?.listener = nil }
                    answer("Port \(port) cannot be opened (\(e.localizedDescription)).")
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            listener = l
            l.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            for client in Array(clients.values) { close(client) }
        }
    }

    static func allows(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let a): return MCPPeerFilter.allows(ipv4: [UInt8](a.rawValue))
        case .ipv6(let a): return MCPPeerFilter.allows(ipv6: [UInt8](a.rawValue))
        default: return false
        }
    }

    // MARK: connections (all on `queue`)

    private final class Client {
        let connection: NWConnection
        let peer: String
        var parser = MCPHTTPParser()
        var deadline: DispatchWorkItem?
        var ended = false
        var closed = false

        init(_ connection: NWConnection) {
            self.connection = connection
            if case .hostPort(let host, _) = connection.endpoint { peer = "\(host)" } else { peer = "?" }
        }
    }

    private func accept(_ connection: NWConnection) {
        guard Self.allows(connection.endpoint), clients.count < limits.connections, listener != nil else {
            connection.cancel()
            return
        }
        let client = Client(connection)
        clients[ObjectIdentifier(client)] = client
        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .failed, .waiting: self.close(client)
            default: break
            }
        }
        connection.start(queue: queue)
        advance(client)
    }

    private func close(_ client: Client) {
        guard !client.closed else { return }
        client.closed = true
        client.deadline?.cancel()
        client.deadline = nil
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
        clients[ObjectIdentifier(client)] = nil
    }

    private func arm(_ client: Client) {
        guard client.deadline == nil else { return } // not restarted by trickling bytes
        let item = DispatchWorkItem { [weak self, weak client] in
            if let client { self?.close(client) }
        }
        client.deadline = item
        queue.asyncAfter(deadline: .now() + limits.seconds, execute: item)
    }

    private func disarm(_ client: Client) {
        client.deadline?.cancel()
        client.deadline = nil
    }

    private func advance(_ client: Client) {
        guard !client.closed else { return }
        switch client.parser.next() {
        case .needMore:
            if client.ended { close(client); return }
            arm(client)
            receive(client)
        case .sendContinue:
            client.connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { [weak self, weak client] error in
                guard let self, let client else { return }
                if error != nil { self.close(client) } else { self.advance(client) }
            })
        case .failure(let f):
            disarm(client)
            send(.text(f.status, f.detail, close: true), to: client)
        case .request(let request):
            disarm(client)
            let service = self.service
            let peer = client.peer
            work.async { [weak self, weak client] in
                var response = service.handle(request, peer: peer)
                if !request.keepAlive { response.close = true }
                self?.queue.async { if let client { self?.send(response, to: client) } }
            }
        }
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self, weak client] data, _, complete, error in
            guard let self, let client, !client.closed else { return }
            if let data { client.parser.feed(data) }
            if complete { client.ended = true }
            if error != nil { self.close(client); return }
            self.advance(client)
        }
    }

    private func send(_ response: MCPHTTPResponse, to client: Client) {
        guard !client.closed else { return }
        arm(client)
        client.connection.send(content: response.serialized(), completion: .contentProcessed { [weak self, weak client] error in
            guard let self, let client, !client.closed else { return }
            self.disarm(client)
            if error != nil || response.close {
                // Say goodbye first: cancelling at once could lose the answer while the client still sends.
                client.connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                self.queue.asyncAfter(deadline: .now() + 0.3) { self.close(client) }
            } else {
                self.advance(client)
            }
        })
    }
}
