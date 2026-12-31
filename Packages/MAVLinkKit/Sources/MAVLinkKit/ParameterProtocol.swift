// Clean-room reimplementation from public specifications (mavlink.io "Parameter Protocol"
// https://mavlink.io/en/services/parameter.html, MAV_PARAM_TYPE / MAV_PROTOCOL_CAPABILITY_PARAM_FLOAT in common.xml,
// ArduPilot parameter docs, the plain-text `.param` and QGroundControl parameter file formats) and
// docs/cleanroom/ParameterProtocol.md; see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

/// One parameter as reported by the vehicle.
public struct ParamEntry: Equatable, Identifiable {
    public var name: String
    public var value: Float
    /// MAV_PARAM_TYPE as reported by the vehicle.
    public var type: UInt8
    public var index: Int

    /// MAV_PARAM_TYPE 1...8 (UINT8 ... INT64) are integer types.
    public var isInteger: Bool { (1...8).contains(type) }
    /// Identity is the name only.
    public var id: String { name }
}

/// MAV_PARAM_TYPE values used by ArduPilot.
public enum MAVParamType {
    public static let uint8: UInt8 = 1
    public static let int8: UInt8 = 2
    public static let uint16: UInt8 = 3
    public static let int16: UInt8 = 4
    public static let uint32: UInt8 = 5
    public static let int32: UInt8 = 6
    public static let real32: UInt8 = 9
}

/// Pure state machine for the parameter microservice: list download with gap filling by index, and set with
/// echo confirmation and retries. The caller supplies the time; nothing here reads a clock or does I/O.
public final class ParameterSession {
    public struct Config {
        public var idleTimeout: TimeInterval = 1.0
        public var batchSize: Int = 20
        public var batchInterval: TimeInterval = 0.3
        public var maxStalledRounds: Int = 8
        public var setTimeout: TimeInterval = 1.5
        public var setAttempts: Int = 3

        public init() {}

        /// Slow, lossy links (ExpressLRS, BLE, cellular).
        public static var narrowLink: Config {
            var c = Config()
            c.idleTimeout = 2.5
            c.batchSize = 10
            c.batchInterval = 1.0
            c.maxStalledRounds = 15
            c.setTimeout = 3
            c.setAttempts = 4
            return c
        }
    }

    public enum DownloadState: Equatable {
        case idle
        case downloading(received: Int, total: Int?)
        case complete(total: Int)
        case failed(received: Int, total: Int?)
    }

    public enum Event: Equatable {
        case progress(received: Int, total: Int)
        case downloadComplete(total: Int)
        case downloadFailed(missing: Int)
        case setResult(name: String, requested: Float, actual: Float, ok: Bool)
        case setTimedOut(name: String)
        case valueChanged(name: String, value: Float)
    }

    private struct PendingSet {
        var value: Float
        var type: UInt8
        var attempts: Int
        var lastSent: TimeInterval
    }

    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config
    public private(set) var params: [String: ParamEntry] = [:]
    public private(set) var downloadState: DownloadState = .idle
    public private(set) var total: Int?

    private var receivedIndices = Set<Int>()
    private var lastProgress: TimeInterval = 0
    private var stalledRounds = 0
    private var filling = false
    private var batchSentThisDownload = false
    /// The download goes on after a silence, in which the vehicle may have restarted with another parameter list.
    private var resumed = false
    private var listDue = false
    private var progressSinceBatch = false
    private var lastBatch: TimeInterval = -Double.infinity
    private var pendingSets: [String: PendingSet] = [:]

    private static let notInList = Int(UInt16.max)

    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config()) {
        self.targetSystem = targetSystem
        self.targetComponent = targetComponent
        self.config = config
    }

    public var missingIndices: [Int] {
        guard let total, total > 0 else { return [] }
        return (0..<total).filter { !receivedIndices.contains($0) }
    }

    public var isDownloading: Bool {
        if case .downloading = downloadState { return true }
        return false
    }

    public var pendingSetNames: [String] { pendingSets.keys.sorted() }

    // MARK: messages

    private func listRequest() -> MAVLinkMessage {
        MAV.ParamRequestList(targetSystem: targetSystem, targetComponent: targetComponent)
    }

    private func readRequest(index: Int) -> MAVLinkMessage {
        MAV.ParamRequestRead(paramIndex: Int16(truncatingIfNeeded: index), targetSystem: targetSystem,
                             targetComponent: targetComponent, paramId: [UInt8](repeating: 0, count: 16))
    }

    private func setMessage(_ name: String, _ p: PendingSet) -> MAVLinkMessage {
        MAV.ParamSet(paramValue: p.value, targetSystem: targetSystem, targetComponent: targetComponent,
                     paramId: MAVString.encode(name, length: 16), paramType: p.type)
    }

    // MARK: download

    public func startDownload(now: TimeInterval) -> [MAVLinkMessage] {
        params.removeAll()
        receivedIndices.removeAll()
        total = nil
        stalledRounds = 0
        filling = false
        resumed = false
        listDue = false
        batchSentThisDownload = false
        progressSinceBatch = false
        lastProgress = now
        downloadState = .downloading(received: 0, total: nil)
        return [listRequest()]
    }

    /// Goes on with a failed download and keeps what was received: only the missing indices are asked for. When the vehicle
    /// then reports another number of parameters, the old indices mean something else, and the download starts over.
    public func resumeDownload(now: TimeInterval) -> [MAVLinkMessage] {
        guard case .failed = downloadState else { return [] }
        stalledRounds = 0
        batchSentThisDownload = false
        progressSinceBatch = false
        lastProgress = now
        downloadState = .downloading(received: receivedIndices.count, total: total)
        guard total != nil else { return [listRequest()] }
        resumed = true
        filling = true
        return []
    }

    // MARK: set / refresh

    public func set(_ name: String, value: Float, now: TimeInterval) -> [MAVLinkMessage] {
        let type = params[name]?.type ?? MAVParamType.real32
        let p = PendingSet(value: value, type: type, attempts: 1, lastSent: now)
        pendingSets[name] = p
        return [setMessage(name, p)]
    }

    public func refresh(_ name: String) -> [MAVLinkMessage] {
        [MAV.ParamRequestRead(paramIndex: -1, targetSystem: targetSystem, targetComponent: targetComponent,
                              paramId: MAVString.encode(name, length: 16))]
    }

    // MARK: incoming

    public func handle(_ m: MAV.ParamValue, now: TimeInterval) -> [Event] {
        let name = MAVString.decode(m.paramId)
        guard !name.isEmpty else { return [] }
        var events: [Event] = []

        if isDownloading, resumed, let total, (1...65534).contains(Int(m.paramCount)), Int(m.paramCount) != total {
            _ = startDownload(now: now)
            listDue = true // sent by the next tick
        }

        let previous = params[name]
        let reportedIndex = Int(m.paramIndex)
        let index = reportedIndex == Self.notInList ? (previous?.index ?? Self.notInList) : reportedIndex
        let entry = ParamEntry(name: name, value: m.paramValue, type: m.paramType, index: index)
        params[name] = entry

        if let pending = pendingSets.removeValue(forKey: name) {
            events.append(.setResult(name: name, requested: pending.value, actual: m.paramValue,
                                     ok: Self.same(pending.value, m.paramValue, isInteger: entry.isInteger)))
        } else if let previous, previous.value != m.paramValue, !isDownloading {
            events.append(.valueChanged(name: name, value: m.paramValue))
        }

        if isDownloading {
            let count = Int(m.paramCount)
            if (1...65534).contains(count) { total = count }
            if reportedIndex != Self.notInList, !receivedIndices.contains(reportedIndex) {
                receivedIndices.insert(reportedIndex)
                lastProgress = now
                stalledRounds = 0
                progressSinceBatch = true
            }
            if let total {
                let received = receivedIndices.count
                downloadState = .downloading(received: received, total: total)
                events.append(.progress(received: received, total: total))
                if received >= total {
                    downloadState = .complete(total: total)
                    events.append(.downloadComplete(total: total))
                }
            }
        }
        return events
    }

    // MARK: timers

    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        var messages: [MAVLinkMessage] = []
        var events: [Event] = []

        if isDownloading {
            if listDue {
                listDue = false
                lastProgress = now
                messages.append(listRequest())
            } else if total == nil {
                if now - lastProgress >= config.idleTimeout {
                    lastProgress = now
                    stalledRounds += 1
                    if stalledRounds > config.maxStalledRounds {
                        events.append(fail())
                    } else {
                        messages.append(listRequest())
                    }
                }
            } else if filling || now - lastProgress >= config.idleTimeout {
                filling = true
                if now - lastBatch >= config.batchInterval {
                    if batchSentThisDownload && !progressSinceBatch { stalledRounds += 1 }
                    progressSinceBatch = false
                    lastBatch = now
                    if stalledRounds > config.maxStalledRounds {
                        events.append(fail())
                    } else {
                        let missing = missingIndices
                        let n = min(config.batchSize, 3 * missing.count)
                        for k in 0..<n { messages.append(readRequest(index: missing[k % missing.count])) }
                        batchSentThisDownload = true
                    }
                }
            }
        }

        for name in pendingSets.keys.sorted() {
            guard var p = pendingSets[name], now - p.lastSent >= config.setTimeout else { continue }
            if p.attempts >= config.setAttempts {
                pendingSets[name] = nil
                events.append(.setTimedOut(name: name))
            } else {
                p.attempts += 1
                p.lastSent = now
                pendingSets[name] = p
                messages.append(setMessage(name, p))
            }
        }
        return (messages, events)
    }

    private func fail() -> Event {
        downloadState = .failed(received: receivedIndices.count, total: total)
        return .downloadFailed(missing: missingIndices.count)
    }

    /// Integer types compare after rounding (halves away from zero); floats within a relative 1e-6 of `a`.
    public static func same(_ a: Float, _ b: Float, isInteger: Bool) -> Bool {
        if isInteger { return a.rounded() == b.rounded() }
        return abs(a - b) <= max(Float(1e-6), abs(a) * Float(1e-6))
    }
}

/// `.param` files: `NAME,VALUE` lines with `#` comments; also reads QGroundControl's tab-separated format.
public enum ParamFile {
    public static func format(_ params: [String: Float], note: String? = nil, meta: [String: String] = [:]) -> String {
        var out = ""
        if let note { out += "#NOTE: \(note)\n" }
        if !meta.isEmpty {
            out += "#META: " + meta.keys.sorted().map { "\($0)=\(meta[$0]!)" }.joined(separator: ";") + "\n"
        }
        for name in params.keys.sorted() {
            out += "\(name),\(formatValue(params[name]!))\n"
        }
        return out
    }

    private static func lines(_ text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
    }

    private static func trimmed(_ s: Substring) -> Substring {
        var s = s
        while let f = s.first, f == " " || f == "\t" { s.removeFirst() }
        while let l = s.last, l == " " || l == "\t" { s.removeLast() }
        return s
    }

    public static func parseMeta(_ text: String) -> [String: String] {
        let prefix = "#META:"
        for raw in lines(text) {
            let line = trimmed(raw)
            guard line.hasPrefix(prefix) else { continue }
            var result: [String: String] = [:]
            let body = line.dropFirst(prefix.count)
            for piece in body.split(separator: ";", omittingEmptySubsequences: true) {
                let kv = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: true)
                guard kv.count == 2 else { continue }
                result[String(trimmed(kv[0]))] = String(trimmed(kv[1]))
            }
            return result
        }
        return [:]
    }

    /// The parameter that holds the vehicle's MAVLink system id: MAV_SYSID from ArduPilot 4.7, SYSID_THISMAV before.
    public static let systemIDNames = ["MAV_SYSID", "SYSID_THISMAV"]

    /// The value of the system id parameter the vehicle reports.
    public static func systemID(_ value: (String) -> Float?) -> Float? {
        for n in systemIDNames { if let v = value(n) { return v } }
        return nil
    }

    /// Parameters a restore must never write (board identity, counters, device ids).
    public static func isRestorable(_ name: String) -> Bool {
        if systemIDNames.contains(name) || name == "FORMAT_VERSION" { return false }
        if name.hasPrefix("STAT_") { return false }
        if name.contains("_DEV_ID") || name.contains("_DEVID") { return false }
        if name.hasPrefix("INS") && name.hasSuffix("_ID") { return false }
        if name.hasPrefix("COMPASS_PRIO") && name.hasSuffix("_ID") { return false }
        return true
    }

    public static func formatValue(_ v: Float) -> String {
        if v.isFinite, v == v.rounded(), abs(v) < 1e9 {
            return String(Int(v))
        }
        return v.description
    }

    public static func parse(_ text: String) -> [String: Float] {
        var result: [String: Float] = [:]
        for raw in lines(text) {
            let line = trimmed(raw)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.split(whereSeparator: { $0 == "," || $0 == "\t" || $0 == " " })
            let name: Substring
            let valueText: Substring
            if cols.count >= 5, Int(cols[0]) != nil, Int(cols[1]) != nil {
                name = cols[2]
                valueText = cols[3]
            } else if cols.count >= 2 {
                name = cols[0]
                valueText = cols[1]
            } else {
                continue
            }
            guard let v = Float(String(valueText)), v.isFinite else { continue }
            let n = String(name)
            guard isValidName(n) else { continue }
            result[n] = v
        }
        return result
    }

    public static func isValidName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...16).contains(bytes.count) else { return false }
        return bytes.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F
        }
    }
}
