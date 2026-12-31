// Clean-room reimplementation from public specifications (the .tlog record format as documented for MAVProxy /
// pymavlink: 8-byte big-endian microsecond timestamp + raw MAVLink frame; docs/cleanroom/TLog.md); see
// docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

/// Telemetry log format: records of an 8-byte big-endian UNIX timestamp in microseconds followed by one raw
/// MAVLink frame. No file header.
public enum TLog {
    /// Microseconds since 1970, truncated toward zero; 0 for dates at or before 1970.
    public static func timestamp(_ date: Date) -> UInt64 {
        let usec = date.timeIntervalSince1970 * 1_000_000
        guard usec > 0 else { return 0 }
        guard usec < 18_446_744_073_709_551_615.0 else { return UInt64.max }
        return UInt64(usec)
    }

    public static func date(fromTimestamp usec: UInt64) -> Date {
        Date(timeIntervalSince1970: Double(usec) / 1_000_000)
    }

    /// Timestamp (most significant byte first) followed by the raw frame.
    public static func record(_ rawPacket: [UInt8], at date: Date = Date()) -> [UInt8] {
        let ts = timestamp(date)
        var out = [UInt8]()
        out.reserveCapacity(8 + rawPacket.count)
        for i in stride(from: 56, through: 0, by: -8) {
            out.append(UInt8(truncatingIfNeeded: ts >> UInt64(i)))
        }
        out += rawPacket
        return out
    }

    /// "yyyy-MM-dd HH-mm-ss.tlog" in the current time zone, POSIX locale, Gregorian calendar.
    public static func fileName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return f.string(from: date) + ".tlog"
    }
}

/// Appends tlog records to a file on a private serial queue.
public final class TLogWriter {
    public let url: URL

    /// Records written so far (incremented on the writer's queue).
    public private(set) var packetsWritten: Int = 0

    private let queue = DispatchQueue(label: "MAVLinkKit.TLogWriter")
    private let stateLock = NSLock()
    private var handle: FileHandle?   // touched on `queue` (and in deinit)
    private var closed = false        // guarded by stateLock

    public init(url: URL) throws {
        self.url = url
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
            }
        }
        let h = try FileHandle(forWritingTo: url)
        if #available(iOS 13.4, macOS 10.15.4, *) {
            _ = try h.seekToEnd()
        } else {
            h.seekToEndOfFile()
        }
        handle = h
    }

    public convenience init(directory: URL, date: Date = Date()) throws {
        try self.init(url: directory.appendingPathComponent(TLog.fileName(for: date)))
    }

    public func write(_ packet: MAVLinkPacket, at date: Date = Date()) {
        write(raw: packet.raw, at: date)
    }

    public func write(raw: [UInt8], at date: Date = Date()) {
        let record = Data(TLog.record(raw, at: date))
        stateLock.lock()
        let isClosed = closed
        stateLock.unlock()
        if isClosed { return }
        queue.async { [self] in
            guard let h = handle else { return }
            if #available(iOS 13.4, macOS 10.15.4, *) {
                do { try h.write(contentsOf: record) } catch { return }
            } else {
                h.write(record)
            }
            packetsWritten += 1
        }
    }

    /// Waits for every queued write, flushes and closes the file. Idempotent; later writes are dropped.
    public func close() {
        stateLock.lock()
        let already = closed
        closed = true
        stateLock.unlock()
        if already { return }
        queue.sync {
            closeHandle()
        }
    }

    private func closeHandle() {
        guard let h = handle else { return }
        handle = nil
        if #available(iOS 13.0, macOS 10.15, *) {
            try? h.synchronize()
            try? h.close()
        } else {
            h.synchronizeFile()
            h.closeFile()
        }
    }

    deinit {
        // No dispatch to our own queue here: the last reference may be released on it. Pending blocks hold a
        // strong reference, so by the time deinit runs none are left.
        closeHandle()
    }
}

/// Iterates the records of a tlog, resynchronising over garbage one byte at a time.
public struct TLogReader: Sequence {
    public struct Record {
        public let date: Date
        public let packet: MAVLinkPacket
    }

    public let bytes: [UInt8]

    public init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    public init(url: URL) throws {
        self.bytes = [UInt8](try Data(contentsOf: url))
    }

    public func makeIterator() -> Iterator {
        Iterator(bytes: bytes)
    }

    public struct Iterator: IteratorProtocol {
        let bytes: [UInt8]
        var offset = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        public mutating func next() -> Record? {
            while bytes.count - offset >= 9 {
                var usec: UInt64 = 0
                for i in 0..<8 { usec = usec << 8 | UInt64(bytes[offset + i]) }
                switch MAVLinkFraming.frame(in: bytes, at: offset + 8) {
                case .frame(let packet, let length):
                    offset += 8 + length
                    return Record(date: TLog.date(fromTimestamp: usec), packet: packet)
                case .needMoreData:
                    offset = bytes.count
                    return nil
                case .invalid:
                    offset += 1
                }
            }
            return nil
        }
    }
}
