# B-1: TLog (.tlog record format, writer, reader)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/TLog.swift`.

## 1. Public interface

```
public enum TLog {
    public static func timestamp(_ date: Date) -> UInt64                       // tests
    public static func date(fromTimestamp usec: UInt64) -> Date                // internal-only use today
    public static func record(_ rawPacket: [UInt8], at date: Date = Date()) -> [UInt8]   // tests
    public static func fileName(for date: Date = Date()) -> String             // internal-only use today
}

public final class TLogWriter {                                                 // App (LinkManager), tests
    public let url: URL
    public private(set) var packetsWritten: Int                                 // starts at 0
    public init(url: URL) throws
    public convenience init(directory: URL, date: Date = Date()) throws
    public func write(_ packet: MAVLinkPacket, at date: Date = Date())
    public func write(raw: [UInt8], at date: Date = Date())
    public func close()
}

public struct TLogReader: Sequence {                                            // App (ReplayTransport), tests
    public struct Record {
        public let date: Date
        public let packet: MAVLinkPacket
    }
    public let bytes: [UInt8]
    public init(bytes: [UInt8])
    public init(url: URL) throws
    public func makeIterator() -> Iterator
    public struct Iterator: IteratorProtocol {
        public mutating func next() -> Record?
    }
}
```

## 2. Behaviour

Format (the de-facto `.tlog` format written by MAVProxy, QGroundControl and Mission Planner; described in the
MAVProxy/pymavlink docs and readable with pymavlink's `mavutil.mavlink_connection(file)`, which treats a `.tlog` as
"8-byte big-endian microsecond timestamp + one MAVLink frame", repeated):

- **Record** = 8-byte **big-endian** unsigned microseconds since 1970-01-01 UTC, followed by the complete raw MAVLink
  frame (STX through CRC/signature) exactly as received or sent. No other framing, no file header.
- `timestamp(date)`: `date.timeIntervalSince1970 × 1,000,000`, converted to `UInt64` by truncation toward zero; any
  value ≤ 0 (dates at or before 1970) gives 0.
- `date(fromTimestamp:)`: `usec / 1,000,000` seconds since 1970 (Double division).
- `record(raw, at:)`: the 8 timestamp bytes (most significant first) followed by `raw`.
- `fileName(for:)`: `"yyyy-MM-dd HH-mm-ss.tlog"` with the POSIX locale (`en_US_POSIX`, Gregorian, ASCII digits) in the
  device's current time zone, 24-hour clock. Example: `2026-11-21 14-05-09.tlog`. Desktop GCS tools and the app's file
  list expect this name pattern.

### TLogWriter
- `init(url:)`: creates the parent directory (with intermediates) if missing, creates the file if missing, opens it
  for writing and positions at the **end** (an existing file is appended to, never truncated). Throws on failure.
- `init(directory:date:)`: `url` = `directory/fileName(for: date)`.
- `write(raw:at:)`: builds the record immediately (timestamp taken from `date` at call time) and appends it
  **asynchronously** on a private serial queue, in call order. Write errors are ignored (logging must never break the
  link). `packetsWritten` counts records written (incremented on the queue).
- `write(packet, at:)` = `write(raw: packet.raw, at:)`.
- `close()`: synchronous; waits until every previously queued write is on disk, flushes, closes the file. Idempotent.
  Writes queued after `close()` are dropped silently.
- On deinit without `close()`: flush and close directly. Must not deadlock if the last reference is released on the
  writer's own queue (do not synchronously dispatch to the own queue from deinit).
- Thread-safe for calls from any thread.

### TLogReader
- `init(url:)` reads the whole file into `bytes` (throws if unreadable); `init(bytes:)` uses the given bytes.
- Iteration (lazy, restartable: each `makeIterator()` starts at offset 0):
  - While at least 9 bytes remain from the current offset: read the 8-byte big-endian timestamp, then try to frame
    a MAVLink packet starting right after it (`MAVLinkFraming.frame(in:at:)`, B-1):
    - frame found → yield `Record(date: date(fromTimestamp:), packet:)` and continue after the frame;
    - needs more data (truncated tail) → end of sequence;
    - invalid (no STX, bad CRC, unknown message) → **advance one byte** and try again (resync over garbage).
  - Fewer than 9 bytes left → end.
- Consequence pinned by the tests: two valid records with 2 garbage bytes written between them as a "record" of their
  own (8-byte timestamp + 2 bytes) still yield exactly the 2 valid records, with their dates to 10 µs accuracy.
- Files written by other GCS tools with the same format must read the same way.

## 3. Tests that pin it

- Unit: `CoreTests.testTLogRoundTripIsBigEndianMicroseconds` (timestamp bytes, record layout, `.tlog` suffix,
  writer→reader round trip with garbage in between, second record's date = first + 1 s ± 1e-5).
- Harness: `replay` (records a session, plays it back through `ReplayTransport` built on `TLogReader`),
  `connect`/`long_session` (tlog written for every connection), `disconnect_mid_transfer`, `tcp_drop`.
- Catalyst UI: `test_F5_replayBar`, `test_A2_B6_diagnostics` (share latest .tlog).
