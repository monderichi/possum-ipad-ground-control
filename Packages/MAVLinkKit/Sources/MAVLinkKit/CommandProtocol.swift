// Clean-room reimplementation from public specifications (mavlink.io "Command Protocol"
// https://mavlink.io/en/services/command.html, common.xml MAV_CMD_COMPONENT_ARM_DISARM / MAV_CMD_DO_SET_MODE /
// MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN and MAV_RESULT, ArduPilot docs "MAVLink commands") and
// docs/cleanroom/CommandProtocol.md; see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.
// (`MAVLinkSender.pack(any:)` lives in MAVLinkFraming.swift.)

import Foundation

/// Pure state machine for COMMAND_LONG with retries and COMMAND_ACK matching. At most one command per id is in
/// flight (COMMAND_ACK carries no request id); arm/disarm and set-mode supersede, everything else queues FIFO.
public final class CommandSession {
    public struct Config {
        public var timeout: TimeInterval = 1.5
        public var attempts: Int = 3

        public init() {}

        public static var narrowLink: Config {
            var c = Config()
            c.timeout = 3
            c.attempts = 4
            return c
        }
    }

    public enum Event: Equatable {
        case accepted(command: UInt16)
        case inProgress(command: UInt16, progress: UInt8)
        case rejected(command: UInt16, result: UInt8)
        case timedOut(command: UInt16)
    }

    private struct InFlight {
        var message: MAV.CommandLong
        var attempts: Int
        var lastSent: TimeInterval
        var ambiguityDeadline: TimeInterval
    }

    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config

    /// Commands where a newer one replaces the in-flight one at once (arm/disarm, set mode).
    public static let supersedable: Set<UInt16> = [400, 176]

    private var inFlightByID: [UInt16: InFlight] = [:]
    private var queues: [UInt16: [MAV.CommandLong]] = [:]

    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config()) {
        self.targetSystem = targetSystem
        self.targetComponent = targetComponent
        self.config = config
    }

    public var pendingCommands: [UInt16] {
        var ids = Set(inFlightByID.keys)
        for (id, q) in queues where !q.isEmpty { ids.insert(id) }
        return ids.sorted()
    }

    public func inFlight(_ command: UInt16) -> MAV.CommandLong? { inFlightByID[command]?.message }

    public func ambiguityRemaining(_ command: UInt16, now: TimeInterval) -> TimeInterval {
        guard let f = inFlightByID[command] else { return 0 }
        return max(0, f.ambiguityDeadline - now)
    }

    public func queuedCount(_ command: UInt16) -> Int { queues[command]?.count ?? 0 }

    public func send(_ command: UInt16, params p: [Float] = [], now: TimeInterval) -> [MAVLinkMessage] {
        func param(_ i: Int) -> Float { i < p.count ? p[i] : 0 }
        let msg = MAV.CommandLong(param1: param(0), param2: param(1), param3: param(2), param4: param(3),
                                  param5: param(4), param6: param(5), param7: param(6), command: command,
                                  targetSystem: targetSystem, targetComponent: targetComponent, confirmation: 0)
        if inFlightByID[command] == nil {
            inFlightByID[command] = InFlight(message: msg, attempts: 1, lastSent: now, ambiguityDeadline: -Double.infinity)
            return [msg]
        }
        if Self.supersedable.contains(command) {
            inFlightByID[command] = InFlight(message: msg, attempts: 1, lastSent: now,
                                             ambiguityDeadline: now + config.timeout)
            return [msg]
        }
        queues[command, default: []].append(msg)
        return []
    }

    /// True while a command was sent at least `tries` times and the last try has run out without an answer.
    public func isUnanswered(tries: Int, now: TimeInterval) -> Bool {
        inFlightByID.values.contains { $0.attempts >= tries && now - $0.lastSent >= config.timeout }
    }

    public func confirmByState(_ command: UInt16, now: TimeInterval) -> [Event] {
        guard let f = inFlightByID[command], f.attempts >= 1, now >= f.ambiguityDeadline else { return [] }
        resolve(command)
        return [.accepted(command: command)]
    }

    public func arm(_ arm: Bool, force: Bool = false, now: TimeInterval) -> [MAVLinkMessage] {
        send(400, params: [arm ? 1 : 0, force ? 21196 : 0], now: now)
    }

    public func setMode(_ customMode: UInt32, now: TimeInterval) -> [MAVLinkMessage] {
        send(176, params: [1, Float(customMode)], now: now)
    }

    public func reboot(now: TimeInterval) -> [MAVLinkMessage] {
        send(246, params: [1], now: now)
    }

    public func handle(_ ack: MAV.CommandAck, now: TimeInterval) -> [Event] {
        let id = ack.command
        guard var f = inFlightByID[id] else { return [] }
        if f.attempts == 0 { return [] }
        if now < f.ambiguityDeadline { return [] }
        switch ack.result {
        case 0:
            resolve(id)
            return [.accepted(command: id)]
        case 5:
            f.lastSent = now
            inFlightByID[id] = f
            return [.inProgress(command: id, progress: ack.progress)]
        default:
            resolve(id)
            return [.rejected(command: id, result: ack.result)]
        }
    }

    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        var messages: [MAVLinkMessage] = []
        var events: [Event] = []
        let snapshot = inFlightByID
        for id in snapshot.keys.sorted() {
            guard var f = inFlightByID[id], now - f.lastSent >= config.timeout else { continue }
            if f.attempts >= config.attempts {
                resolve(id)
                events.append(.timedOut(command: id))
            } else {
                f.attempts += 1
                f.lastSent = now
                f.message.confirmation = UInt8(min(255, f.attempts - 1))
                inFlightByID[id] = f
                messages.append(f.message)
            }
        }
        return (messages, events)
    }

    /// Removes the in-flight command and releases the next queued one (unsent; it goes out on the next tick).
    private func resolve(_ id: UInt16) {
        inFlightByID[id] = nil
        if var q = queues[id], !q.isEmpty {
            let next = q.removeFirst()
            queues[id] = q.isEmpty ? nil : q
            inFlightByID[id] = InFlight(message: next, attempts: 0, lastSent: -Double.infinity,
                                        ambiguityDeadline: -Double.infinity)
        }
    }

    public static func resultText(_ result: UInt8) -> String {
        switch result {
        case 0: return "Accepted"
        case 1: return "Temporarily rejected"
        case 2: return "Denied"
        case 3: return "Unsupported"
        case 4: return "Failed"
        case 5: return "In progress"
        case 6: return "Cancelled"
        default: return "Result \(result)"
        }
    }
}
