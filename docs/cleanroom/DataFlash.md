# B-4: DataFlash (.bin log parser)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/DataFlash.swift`.

Public sources: ArduPilot developer docs "Onboard Logging / DataFlash log format" and "Adding a new log message"
(record header 0xA3 0x95 + type byte; FMT message type 128 describes every other type; format characters and their
sizes/scales), ArduPilot wiki "Downloading and Analyzing Data Logs" (MODE, PARM, MSG messages). The format is
self-describing; no parser source is needed. pymavlink's `DFReader` may be used as a running oracle (do not copy it).

## 1. Public interface (*App* = LogReviewView; harness probe; tests)

```
public enum DataFlashError: Error, CustomStringConvertible {
    case noRecords
    public var description: String { get }
}

public struct DataFlashLog {
    public struct Format {
        public let type: UInt8
        public let length: Int          // total record length incl. the 3 header bytes
        public let name: String
        public let format: String
        public let columns: [String]    // all labels, incl. string/array ones
    }
    public struct MessageSeries {
        public let name: String
        public internal(set) var columns: [String]
        public internal(set) var values: [[Double]]
        public internal(set) var count: Int
        public internal(set) var timeColumn: Int?
    }
    public struct ModeChange {
        public let time: Double
        public let mode: Int
        public let name: String
    }
    public struct TextMessage {
        public let time: Double
        public let text: String
    }

    public let formats: [UInt8: Format]                  // tests
    public let messages: [String: MessageSeries]
    public let modeChanges: [ModeChange]                 // App, tests
    public let parameters: [String: Double]              // App, tests
    public let texts: [TextMessage]
    public let recordCount: Int                          // App, tests
    public let skippedBytes: Int                         // App, tests
    public let startTime: Double                         // App, tests
    public let endTime: Double                           // App, tests

    public var messageNames: [String] { get }            // App, tests
    public func count(of message: String) -> Int         // App, tests
    public func columns(of message: String) -> [String] // App, tests
    public func values(message: String, column: String) -> (t: [Double], v: [Double])   // App, tests
    public static func downsample(t: [Double], v: [Double], maxPoints: Int) -> (t: [Double], v: [Double])  // App, tests
    public static func parse(_ data: Data, maxRecords: Int = 5_000_000) throws -> DataFlashLog            // App, harness, tests
    public static func copterModeName(_ m: Int) -> String
}
```
None of the nested structs, nor `DataFlashLog`, has a public initializer (instances come from `parse` only).

## 2. Behaviour

### 2.1 Record format
- Every record: `0xA3 0x95 <type:UInt8> <payload>`; all multi-byte values little-endian; no padding.
- **FMT** (type 128) is 89 bytes: header (3), `Type` u8 (offset 3), `Length` u8 (offset 4, total record length incl.
  header), `Name` 4-char (offset 5), `Format` 16-char (offset 9), `Columns` 64-char comma-separated labels (offset 25).
  Text fields are NUL-padded; take bytes up to the first NUL (or the whole field), decode as UTF-8 (lossy).
- **Format characters** (size in bytes → decoded as Double, scale):
  `b` int8 (1); `B` uint8 (1); `M` uint8 flight mode (1); `h` int16 (2); `H` uint16 (2); `i` int32 (4); `I` uint32 (4);
  `f` float32 (4); `d` float64 (8); `q` int64 (8); `Q` uint64 (8); `c` int16 × 0.01 (2); `C` uint16 × 0.01 (2);
  `e` int32 × 0.01 (4); `E` uint32 × 0.01 (4); `L` int32 × 1e-7 (4, lat/lon degrees);
  `n` char[4], `N` char[16], `Z` char[64] (strings, not numeric); `a` int16[32] (64 bytes, skipped, not numeric).
  Any other character (e.g. `g`) makes the whole format **unsupported**.

### 2.2 `parse(data, maxRecords:)` — single forward pass
Position starts at 0. While at least 3 bytes remain and fewer than `maxRecords` records have been decoded:
1. If the two bytes at the position are not `A3 95`: skip one byte (`skippedBytes += 1`) and continue.
2. Type 128 (FMT): if fewer than 89 bytes remain → **stop parsing** (truncated tail). Otherwise read the FMT. It is
   considered only if its `Type` ≠ 128 and its `Length` ≥ 3:
   - if a decoder already exists for that type with the same name and the same format string → nothing changes;
   - otherwise build a decoder: walk the format characters, laying fields out consecutively from offset 3; the label of
     field *i* is the *i*-th comma-separated label (empty labels kept), or `col<i>` if there are fewer labels. The
     decoder is valid only if every character is supported **and** the computed end offset equals `Length`. A valid
     decoder replaces any previous one for that type and the FMT is stored in `formats[Type]`; an invalid one is
     ignored (a previous decoder for the type stays).
   The FMT counts as a decoded record in every case (also when ignored); advance 89 bytes. `formats` never contains
   type 128 itself.
3. Any other type: if no decoder exists for it → skip one byte (`skippedBytes += 1`) and continue (resync). If fewer
   than `Length` bytes remain → **stop parsing**. Otherwise decode: every numeric field (all but `n N Z a`) is read,
   converted to Double, multiplied by its scale if any, and appended to that column's value list. The record count of
   the decoder and the total record count go up by one; advance `Length` bytes.
   Special message names (exact, case-sensitive), handled after the record's values were appended:
   - **PARM**: if the format has a string field labelled `Name` or `Message` (the first such string field) and a numeric
     column labelled `Value` (if several, the last one): `parameters[<name string>] = <this record's Value>` (later
     records overwrite: last value wins).
   - **MSG**: if it has a string field labelled `Name` or `Message`: append `TextMessage(time:text:)` with time = this
     record's `TimeUS` × 1e-6 if the format has a `TimeUS` column, else 0.
   - **MODE**: mode column = the numeric column labelled `Mode`, else `ModeNum`; if both a `TimeUS` column and a mode
     column exist: append (time = TimeUS × 1e-6, mode = the value as an integer). Must not trap on a non-finite value
     (skip that record's mode entry; real logs store it as an integer type).
   `TimeUS` column = the first numeric column labelled exactly `TimeUS`.
4. After the pass: if no record at all was decoded (FMT included) → throw `DataFlashError.noRecords`, whose
   `description` is exactly `"No DataFlash records found (is this a .bin log?)"`.
5. Build `messages`: go through decoders in the order their FMTs were accepted (a replaced decoder stays in that
   list); skip decoders with 0 records; if `messages` already holds a series with the same name and **at least as many**
   records, keep the existing one, else store this one (`MessageSeries(name:, columns: numeric labels in order,
   values: one array per numeric column, count:, timeColumn: index of TimeUS among the numeric columns or nil)`).
   While storing, widen `startTime`/`endTime`: start = min over the stored series of their **first** TimeUS × 1e-6,
   end = max of their **last** TimeUS × 1e-6 (record order, not the maximum value). A series that is later replaced by
   a same-named one still contributed. If nothing contributed, both are 0.
6. `modeChanges` in record order, `name` = `copterModeName(mode)`; `texts` in record order; `recordCount` = decoded
   records incl. FMTs; `skippedBytes` as counted.
- `maxRecords` bounds decoded records (FMTs count). Reaching it stops the pass without error.
- Must never trap or read out of bounds for any input (the harness feeds mutated and random data).
- Performance: one pass, columnar storage; a 100 MB log must parse in seconds on an iPad (O(n), no per-record
  dictionaries).

### 2.3 Accessors
- `messageNames`: keys of `messages`, sorted.
- `count(of:)`: the series' record count, 0 if unknown.
- `columns(of:)`: numeric column labels in order, **without** the time column; `[]` if unknown.
- `values(message:column:)`: unknown message or column (first numeric column with that label; `TimeUS` itself is
  selectable) → `([], [])`. Otherwise `v` = the column's values; `t` = that series' TimeUS × 1e-6 (absolute log seconds)
  if it has a time column, else the record indices 0, 1, 2, … as Doubles.
- `copterModeName(m)`: 0 Stabilize, 1 Acro, 2 AltHold, 3 Auto, 4 Guided, 5 Loiter, 6 RTL, 7 Circle, 9 Land, 11 Drift,
  13 Sport, 14 Flip, 15 AutoTune, 16 PosHold, 17 Brake, 18 Throw, 19 Avoid_ADSB, 20 Guided_NoGPS, 21 Smart_RTL,
  22 FlowHold, 23 Follow, 24 ZigZag, 25 SystemID, 26 Heli_Autorotate, 27 Auto RTL; anything else `"Mode <m>"` (note: no
  28 here, unlike `ArduPilotModes.copter`).

### 2.4 `downsample(t:v:maxPoints:)` (min/max decimation for plotting)
- n = min(t.count, v.count); limit = max(2, maxPoints). If n ≤ limit → return the first n elements of both unchanged.
- Otherwise use `limit / 2` (integer division) buckets; bucket b covers indices from ⌊b·n / buckets⌋ up to but not
  including ⌊(b+1)·n / buckets⌋ (skip empty buckets). In each bucket find the index of the smallest value and of the
  largest value (first occurrence when equal, scanning in index order). If both are the same index, output that one
  sample; else output both, the lower index first. Output pairs (t[i], v[i]).
- Result length ≤ limit, time order preserved, extremes (spikes) always kept.

## 3. Tests that pin it

- Fixture: `Tests/MAVLinkKitTests/Fixtures/sample.bin`, produced by `tools/make_dataflash_fixture.py` (5 FMTs: FMT,
  ATT `QccccCCCC`, GPS `QBIHBcLLeffffB`, MODE `QMBB`, PARM `QNf`; 100 ATT, 20 GPS, 3 MODE, 6 PARM; a 10-byte garbage
  blob after ATT #49). The clean side may read and run that script (it writes records from the public format; review it
  first: it contains a small reference reader).
- Unit: `DataFlashTests.*` — `testMessageNamesAndCounts` (names, counts, `recordCount` 134, ATT columns, `formats[129]`),
  `testDecodedValuesAndScaling` (times, scales c/C/L/e, `startTime` 0.5, `endTime` 10.9, unknown column empty),
  `testResyncAfterGarbage` (`skippedBytes` 10), `testLeadingGarbageAndTruncation`, `testEmptyThrows`, `testMaxRecords`,
  `testModeExtraction`, `testParameterExtraction` (5 names, last value wins), `testDownsample`.
- Harness: `probe:dataflash_fuzz` (mutated fixture + random data: no trap). Manual check: open a `.bin` from
  `sitl_log_download` in Log review.
- Catalyst UI: `test_SC15_dataflashReview` (log list, then "Review a downloaded log…").
