// Clean-room reimplementation from public specifications (mavlink.io "Onboard Log Download"
// https://mavlink.io/en/services/log.html, common.xml LOG_REQUEST_LIST / LOG_ENTRY / LOG_REQUEST_DATA / LOG_DATA /
// LOG_REQUEST_END, ArduPilot docs "Downloading logs via MAVLink") and docs/cleanroom/LogProtocol.md;
// see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

public struct LogEntryInfo: Equatable, Identifiable {
    public let id: UInt16
    public let size: UInt32
    public let timeUtc: UInt32

    public init(id: UInt16, size: UInt32, timeUtc: UInt32) {
        self.id = id
        self.size = size
        self.timeUtc = timeUtc
    }

    /// nil when the vehicle had no time (timeUtc 0).
    public var date: Date? {
        timeUtc == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(timeUtc))
    }
}

/// Pure state machine for LOG_REQUEST_LIST → LOG_ENTRY × num_logs.
public final class LogListSession {
    public enum Event: Equatable {
        case listed([LogEntryInfo])
        case failed(String)
    }

    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var timeout: TimeInterval = 3
    public var retries: Int = 5
    public private(set) var active: Bool = false

    private var entries: [UInt16: LogEntryInfo] = [:]
    private var attempts = 0
    private var lastActivity: TimeInterval = 0

    public init(targetSystem: UInt8, targetComponent: UInt8 = 1) {
        self.targetSystem = targetSystem
        self.targetComponent = targetComponent
    }

    private func request() -> MAVLinkMessage {
        MAV.LogRequestList(start: 0, end: 0xFFFF, targetSystem: targetSystem, targetComponent: targetComponent)
    }

    private var sortedEntries: [LogEntryInfo] { entries.values.sorted { $0.id < $1.id } }

    public func start(now: TimeInterval) -> [MAVLinkMessage] {
        entries.removeAll()
        attempts = 0
        lastActivity = now
        active = true
        return [request()]
    }

    public func handle(_ e: MAV.LogEntry, now: TimeInterval) -> [Event] {
        guard active else { return [] }
        lastActivity = now
        attempts = 0
        if e.numLogs == 0 {
            active = false
            return [.listed([])]
        }
        entries[e.id] = LogEntryInfo(id: e.id, size: e.size, timeUtc: e.timeUtc)
        if entries.count >= Int(e.numLogs) {
            active = false
            return [.listed(sortedEntries)]
        }
        return []
    }

    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        guard active, now - lastActivity >= timeout else { return ([], []) }
        lastActivity = now
        attempts += 1
        if attempts > retries {
            active = false
            if entries.isEmpty { return ([], [.failed("No answer from vehicle")]) }
            return ([], [.listed(sortedEntries)])
        }
        return ([request()], [])
    }
}

/// Pure state machine for downloading one log with LOG_REQUEST_DATA, refilling gaps; optionally writes to a file.
public final class LogDownloadSession {
    public enum Event: Equatable {
        case progress(received: Int, total: Int)
        case finished(Data)
        case finishedFile(URL, bytes: Int)
        case failed(String)
    }

    public static let chunk: Int = 90

    public let entry: LogEntryInfo
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var timeout: TimeInterval = 2
    public var gapRequestBytes: Int = 90 * 256
    public var maxStalls: Int = 15
    public let fileURL: URL?
    public private(set) var active: Bool = false
    public private(set) var startError: String?

    private var size: Int
    private var have: [Bool]
    private var receivedBytes = 0
    private var buffer: [UInt8] = []
    private var file: FileHandle?
    private var lastActivity: TimeInterval = 0
    private var stalls = 0
    private var progressSinceTick = false

    public init(entry: LogEntryInfo, targetSystem: UInt8, targetComponent: UInt8 = 1, fileURL: URL? = nil) {
        self.entry = entry
        self.targetSystem = targetSystem
        self.targetComponent = targetComponent
        self.fileURL = fileURL
        size = Int(entry.size)
        have = [Bool](repeating: false, count: (size + Self.chunk - 1) / Self.chunk)
        if fileURL == nil { buffer = [UInt8](repeating: 0, count: size) }
    }

    public var received: Int { receivedBytes }

    private func dataRequest(ofs: Int, count: Int) -> MAVLinkMessage {
        MAV.LogRequestData(ofs: UInt32(clamping: ofs), count: UInt32(clamping: count), id: entry.id,
                           targetSystem: targetSystem, targetComponent: targetComponent)
    }

    private func endRequest() -> MAVLinkMessage {
        MAV.LogRequestEnd(targetSystem: targetSystem, targetComponent: targetComponent)
    }

    private func closeFile() {
        try? file?.close()
        file = nil
    }

    public func start(now: TimeInterval) -> [MAVLinkMessage] {
        active = true
        lastActivity = now
        if let url = fileURL {
            guard FileManager.default.createFile(atPath: url.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: url) else {
                active = false
                startError = "Can't create \(url.lastPathComponent)"
                return []
            }
            file = handle
        }
        if size == 0 {
            active = false
            closeFile()
            return [endRequest()]
        }
        return [dataRequest(ofs: 0, count: size)]
    }

    public func cancel() -> [MAVLinkMessage] {
        active = false
        closeFile()
        return [endRequest()]
    }

    public func handle(_ d: MAV.LogData, now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        guard active, d.id == entry.id else { return ([], []) }
        lastActivity = now
        let ofs = Int(d.ofs), count = Int(d.count)
        let chunk = Self.chunk

        // 1. A short chunk marks the real end of the log.
        if count < chunk && ofs + count < size {
            size = ofs + count
            let flags = (size + chunk - 1) / chunk
            if have.count > flags { have.removeLast(have.count - flags) }
            if fileURL == nil, buffer.count > size { buffer.removeLast(buffer.count - size) }
        }

        // 2. Validity.
        guard ofs % chunk == 0, ofs < size || (count == 0 && ofs == size) else { return ([], []) }

        // 3. Store a new chunk.
        let index = ofs / chunk
        if count > 0, index < have.count, !have[index] {
            let n = min(count, size - ofs, d.data.count)
            let bytes = Array(d.data.prefix(n))
            if let file {
                do {
                    try file.seek(toOffset: UInt64(ofs))
                    try file.write(contentsOf: bytes)
                } catch {
                    active = false
                    closeFile()
                    return ([endRequest()], [.failed("Write failed: \(error.localizedDescription)")])
                }
            } else {
                buffer.replaceSubrange(ofs..<(ofs + n), with: bytes)
            }
            have[index] = true
            receivedBytes += n
            stalls = 0
            progressSinceTick = true
        }

        // 4. Done?
        if have.allSatisfy({ $0 }) {
            active = false
            if let file, let url = fileURL {
                try? file.truncate(atOffset: UInt64(size))
                closeFile()
                return ([endRequest()], [.finishedFile(url, bytes: size)])
            }
            return ([endRequest()], [.finished(Data(buffer))])
        }
        return ([], [.progress(received: receivedBytes, total: size)])
    }

    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event]) {
        guard active, now - lastActivity >= timeout else { return ([], []) }
        lastActivity = now
        if !progressSinceTick { stalls += 1 }
        progressSinceTick = false
        if stalls > maxStalls {
            active = false
            closeFile()
            return ([endRequest()], [.failed("No data from vehicle (\(receivedBytes) of \(size) bytes)")])
        }
        guard let first = have.firstIndex(of: false) else { return ([], []) }
        let chunk = Self.chunk
        var end = first + 1
        while end < have.count, !have[end], (end + 1 - first) * chunk <= gapRequestBytes { end += 1 }
        let ofs = first * chunk
        let count = min(size, end * chunk) - ofs
        return ([dataRequest(ofs: ofs, count: count)], [])
    }
}
