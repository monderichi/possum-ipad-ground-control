# B-3: LogProtocol (onboard log list and download)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/LogProtocol.swift`.

Public sources: mavlink.io "Onboard Log Download" microservice (LOG_REQUEST_LIST(start, end) → LOG_ENTRY × num_logs;
LOG_REQUEST_DATA(id, ofs, count) → LOG_DATA chunks of up to 90 bytes, a chunk with `count` < 90 marks the end of the
log; LOG_REQUEST_END; LOG_ERASE), ArduPilot docs "Downloading logs via MAVLink" (ArduPilot streams the whole requested
range, `LOG_ENTRY.size` can be larger than the real file, logging resumes after LOG_REQUEST_END). SITL is the oracle.

## 1. Public interface

```
public struct LogEntryInfo: Equatable, Identifiable {                // App, tests
    public let id: UInt16
    public let size: UInt32
    public let timeUtc: UInt32
    public init(id: UInt16, size: UInt32, timeUtc: UInt32)
    public var date: Date? { get }
}

public final class LogListSession {                                   // App (LogStore), tests
    public enum Event: Equatable {
        case listed([LogEntryInfo])
        case failed(String)
    }
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var timeout: TimeInterval      // 3
    public var retries: Int               // 5
    public private(set) var active: Bool  // false
    public init(targetSystem: UInt8, targetComponent: UInt8 = 1)
    public func start(now: TimeInterval) -> [MAVLinkMessage]
    public func handle(_ e: MAV.LogEntry, now: TimeInterval) -> [Event]
    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
}

public final class LogDownloadSession {                               // App (LogStore), tests
    public enum Event: Equatable {
        case progress(received: Int, total: Int)
        case finished(Data)
        case finishedFile(URL, bytes: Int)
        case failed(String)
    }
    public static let chunk: Int                   // 90
    public let entry: LogEntryInfo
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var timeout: TimeInterval               // 2
    public var gapRequestBytes: Int                // 90 * 256 = 23040
    public var maxStalls: Int                      // 15
    public let fileURL: URL?
    public private(set) var active: Bool           // false
    public private(set) var startError: String?    // nil
    public init(entry: LogEntryInfo, targetSystem: UInt8, targetComponent: UInt8 = 1, fileURL: URL? = nil)
    public var received: Int { get }
    public func start(now: TimeInterval) -> [MAVLinkMessage]
    public func cancel() -> [MAVLinkMessage]
    public func handle(_ d: MAV.LogData, now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
}
```
`id` (Identifiable) of `LogEntryInfo` is its `id` property. Erase (LOG_ERASE) is built by the app directly.

## 2. Behaviour

### 2.1 LogEntryInfo
`date` = nil when `timeUtc` is 0 (vehicle had no GPS time), else that many seconds after 1970-01-01 UTC.

### 2.2 LogListSession (pure state machine)
- Message: LOG_REQUEST_LIST(start 0, end 0xFFFF, target).
- `start(now)`: clears collected entries, attempts 0, last activity = now, `active` = true; returns `[request]`.
- `handle(LOG_ENTRY, now)`: inactive → `[]`. Else last activity = now, attempts 0. `num_logs` == 0 → inactive,
  `[.listed([])]`. Else store the entry by id (a repeat replaces the earlier one); when the number of distinct ids ≥
  `num_logs` → inactive, `[.listed(entries sorted by id ascending)]`; otherwise `[]`.
- `tick(now)`: nothing unless active and `now − lastActivity ≥ timeout`. Then last activity = now, attempts += 1; if
  attempts > `retries` → inactive and: some entries collected → `.listed(partial list sorted by id)` (a partial list
  is still useful); none → `.failed("No answer from vehicle")`. Otherwise resend the request.

### 2.3 LogDownloadSession (pure state machine; optional file sink)
State: current `size` (starts at `entry.size`), one "have" flag per 90-byte chunk (⌈size / 90⌉ flags), received byte
count, last activity, stall counter, "progress since last tick" flag. In memory mode (no `fileURL`) a zero-filled
buffer of `size` bytes holds the data. In file mode (BUG-019, a project decision: logs can be hundreds of MB, keeping
them in RAM crashed the app) chunks are written in place into the file at their offset and nothing is kept in memory
except the flags.

Messages: data request = LOG_REQUEST_DATA(ofs, count, id = entry.id, target); end = LOG_REQUEST_END(target).

- `received` = bytes received so far.
- `start(now)`: `active` = true, last activity = now. File mode: create an empty file at `fileURL` (replacing any
  existing file) and open it for writing; on failure → `active` = false, `startError` = `"Can't create <file name>"`
  (last path component), return `[]` (nothing sent). Then, if `size` is 0 → `active` = false, close the file (it stays
  empty), return `[end]` (no finished event). Otherwise return `[data request(ofs 0, count size)]` (ask for the whole log
  at once; ArduPilot streams it).
- `cancel()`: `active` = false, close the file, return `[end]` (the caller deletes partial files).
- `handle(LOG_DATA, now)`: inactive or another log id → nothing. Else last activity = now, then:
  1. **Short chunk = end of file**: if `count` < 90 and `ofs + count` < current size → the real log is shorter than
     LOG_ENTRY said: size = ofs + count; drop the flags beyond ⌈size / 90⌉ and (memory mode) cut the buffer to size.
  2. Validity: `ofs` must be a multiple of 90 and either `ofs` < size or (`count` == 0 and `ofs` == size); otherwise
     ignore the message (no events).
  3. If `count` > 0 and the chunk index `ofs / 90` is within the flags and not yet received: take
     `min(count, size − ofs)` bytes of `data`, store them at `ofs` (file: seek + write; a write error → `active` =
     false, close, return `([end], [.failed("Write failed: <error.localizedDescription>")])`), set the flag, add the bytes
     to `received`, reset the stall counter, note progress. Duplicates are ignored but still count as activity.
  4. All flags set → `active` = false and: file mode → truncate the file to `size`, close it, return
     `([end], [.finishedFile(fileURL, bytes: size)])`; memory mode → `([end], [.finished(buffer as Data)])`.
     Otherwise return `([], [.progress(received:, total: size)])`.
  A log whose length is an exact multiple of 90 ends with a zero-length chunk at `ofs` == size (or, if LOG_ENTRY was
  too big, at the real size, which step 1 then adopts).
- `tick(now)`: nothing unless active and `now − lastActivity ≥ timeout`. Then last activity = now; if no progress
  since the previous such tick → stall counter += 1; clear the progress flag. If the stall counter > `maxStalls` →
  `active` = false, close the file, return `([end], [.failed("No data from vehicle (<received> of <size> bytes)")])`.
  Otherwise find the **first gap**: the first chunk not received, extended over following missing chunks while the
  whole span stays ≤ `gapRequestBytes` (so at most 256 chunks); request `ofs` = first × 90, `count` = min(size, end of
  the span) − ofs; return `([data request], [])`. No gap → nothing.
- Order of chunks does not matter (out-of-order and lost chunks are refilled by gap requests).
- Always send LOG_REQUEST_END when the download ends (finished, failed, cancelled, empty) so ArduPilot resumes normal
  logging.

## 3. Tests that pin it

- Unit: `LogTests.testListThenDownloadThroughLoss` (list 2 logs at 20 % loss; download 50 000 bytes with LOG_ENTRY 50
  bytes too big, byte-exact), `testExactMultipleOf90AndEmptyLog` (900 bytes → finished 900, inactive; size 0 → first
  message is LOG_REQUEST_END), `testFileBackedDownloadThroughLoss` (file holds exactly the log, `.finishedFile(url,
  50000)`), `testFileBackedDownloadReportsUncreatableFile` (empty result, `startError` set, inactive),
  `testFileBackedZeroSizeLogEndsAtOnce`.
- Harness: `log_download` (D9: `.bin` written with the right size, no `.partial` left).
- SITL: `sitl_log_download` (real ArduCopter 4.7.3 logs, size matches).
- Catalyst UI: `test_SC15_dataflashReview` (log list against the fake drone, then the review screen).
