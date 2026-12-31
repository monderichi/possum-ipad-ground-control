# B-3: ParameterProtocol (ParameterSession, ParamEntry, ParamFile)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/ParameterProtocol.swift`.

Public sources: mavlink.io "Parameter Protocol" (PARAM_REQUEST_LIST, PARAM_VALUE stream with `param_index` /
`param_count`, PARAM_REQUEST_READ by index or by name with index −1, PARAM_SET echoed by PARAM_VALUE, MAV_PARAM_TYPE),
mavlink.io "MAV_PROTOCOL_CAPABILITY_PARAM_FLOAT" (ArduPilot sends values as plain floats, not byte-wise unions),
ArduPilot docs on parameters (ArduPilot echoes a set with `param_index` 65535), the `.param` text format used by
ArduPilot tools (`NAME,VALUE` per line, `#` comments) and QGroundControl's parameter file (`sysid compid NAME VALUE type`,
tab separated). SITL (ArduCopter 4.7.3) is the behavioural oracle.

## 1. Public interface

```
public struct ParamEntry: Equatable, Identifiable {          // App, tests
    public var name: String
    public var value: Float
    public var type: UInt8                                   // MAV_PARAM_TYPE as reported
    public var index: Int
    public var isInteger: Bool { get }
    public var id: String { get }
}
// memberwise init ParamEntry(name:value:type:index:) is used by tests (internal access is enough)

public enum MAVParamType {                                   // tests
    public static let uint8: UInt8, int8: UInt8, uint16: UInt8, int16: UInt8   // 1, 2, 3, 4
    public static let uint32: UInt8, int32: UInt8, real32: UInt8               // 5, 6, 9
}

public final class ParameterSession {                        // App (ParameterStore), tests
    public struct Config {
        public var idleTimeout: TimeInterval     // 1.0
        public var batchSize: Int                // 20
        public var batchInterval: TimeInterval   // 0.3
        public var maxStalledRounds: Int         // 8
        public var setTimeout: TimeInterval      // 1.5
        public var setAttempts: Int              // 3
        public init()
        public static var narrowLink: Config { get }   // 2.5, 10, 1.0, 15, 3, 4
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
    public let targetSystem: UInt8
    public let targetComponent: UInt8
    public var config: Config
    public private(set) var params: [String: ParamEntry]       // starts empty
    public private(set) var downloadState: DownloadState        // starts .idle
    public private(set) var total: Int?                         // starts nil
    public init(targetSystem: UInt8, targetComponent: UInt8 = 1, config: Config = Config())
    public var missingIndices: [Int] { get }
    public var isDownloading: Bool { get }
    public var pendingSetNames: [String] { get }
    public func startDownload(now: TimeInterval) -> [MAVLinkMessage]
    public func set(_ name: String, value: Float, now: TimeInterval) -> [MAVLinkMessage]
    public func refresh(_ name: String) -> [MAVLinkMessage]
    public func handle(_ m: MAV.ParamValue, now: TimeInterval) -> [Event]
    public func tick(now: TimeInterval) -> (messages: [MAVLinkMessage], events: [Event])
    public static func same(_ a: Float, _ b: Float, isInteger: Bool) -> Bool
}

public enum ParamFile {                                      // App, harness, tests
    public static func format(_ params: [String: Float], note: String? = nil, meta: [String: String] = [:]) -> String
    public static func parseMeta(_ text: String) -> [String: String]
    public static func isRestorable(_ name: String) -> Bool
    public static func formatValue(_ v: Float) -> String
    public static func parse(_ text: String) -> [String: Float]
    public static func isValidName(_ name: String) -> Bool   // internal-only use today
}
```
Config field defaults are the values in the comments (pinned: the app picks `.narrowLink` for ExpressLRS/BLE/4G links,
the loss tests rely on the numbers).

## 2. Behaviour: ParamEntry, MAVParamType

- `isInteger` ⇔ `type` is 1…8 (UINT8 … INT64). `id` = `name` (identity is the name only).
- Equality is memberwise (synthesized).

## 3. Behaviour: ParameterSession (pure state machine)

The caller passes `now`, sends every returned message to (targetSystem, targetComponent), feeds every PARAM_VALUE from
that vehicle into `handle`, and calls `tick` periodically (every 0.25–0.5 s). No timers, no I/O, single-threaded.

### 3.1 Messages built
- List request: PARAM_REQUEST_LIST(target).
- Read by index: PARAM_REQUEST_READ(param_index = index, param_id = 16 zero bytes, target).
- Read by name (`refresh(name)`): PARAM_REQUEST_READ(param_index = −1, param_id = name as a 16-byte NUL-padded field).
  Does not change any state.
- Set: PARAM_SET(param_value = value, param_id = name (16 bytes), param_type, target).

### 3.2 Download
- `startDownload(now)`: clears `params`, the set of received indices and `total`; resets the stall counter and the
  gap-filling flag; records `now` as the last progress time; state → `.downloading(received: 0, total: nil)`; returns
  `[list request]`. Pending sets are kept.
- `missingIndices`: if `total` is known, every index in `0..<total` not yet received, ascending; else `[]`.
- `isDownloading` ⇔ state is `.downloading`.

**`handle(PARAM_VALUE, now)`** (returns events in this order):
1. name = `MAVString.decode(param_id)`. Empty name → `[]`, nothing changes.
2. Store/overwrite `params[name]` with the reported value and type. Index: the message's `param_index`, except when it
   is 65535 ("not part of the list", the set echo), then keep the previously stored index, or 65535 if the name is new.
3. If a set is pending for this name: remove it and emit `.setResult(name, requested, actual: reported, ok:
   same(requested, reported, isInteger: <isInteger of the reported type>))`.
   Else, if the name was known before with a different value (IEEE `!=`) and **no download is in progress** → emit
   `.valueChanged(name, value)` (another GCS or the vehicle changed it).
4. If a download is in progress:
   - if `param_count` is in 1…65534, `total` = `param_count` (re-read on every message; the latest wins);
   - if `param_index` ≠ 65535 and that index was not received yet: mark it received, record `now` as last progress,
     reset the stall counter, note "progress since the last gap batch";
   - if `total` is known: state → `.downloading(received: <number of distinct indices received>, total:)`, emit
     `.progress(received:, total:)`; if received ≥ total: state → `.complete(total:)`, emit `.downloadComplete(total:)`.
     (Received counts distinct indices, even ones ≥ total.)

**`tick(now)` — download part** (only while downloading):
- **Total still unknown** (nothing usable arrived): when `now − lastProgress ≥ idleTimeout`: set lastProgress = now,
  stall counter += 1; if it now exceeds `maxStalledRounds` → fail; else send the list request again.
- **Total known**: gap filling starts once the stream has been idle for `idleTimeout` (`now − lastProgress ≥
  idleTimeout`) and then continues on every tick ("filling" mode). In filling mode at most one batch per
  `batchInterval` (`now − lastBatch ≥ batchInterval`; the last-batch time is not reset by `startDownload`): if a
  previous batch was sent and nothing new arrived since it, stall counter += 1; mark filling, clear the
  progress-since-batch note, lastBatch = now; if the stall counter exceeds `maxStalledRounds` → fail; else take the
  missing indices (ascending) and send `min(batchSize, 3 × missingCount)` read-by-index requests, cycling through the
  missing list from its start (so a short tail is asked several times per batch: 2 missing with batch 20 → 6 requests
  alternating).
- **Fail**: state → `.failed(received:, total:)`, emit `.downloadFailed(missing: missingIndices.count)`. The download is
  over (no further retries).

Design reasons (project decisions, from the bench and the loss tests): the initial PARAM_VALUE stream is never
interrupted by requests; gaps are re-requested by index because ArduPilot answers PARAM_REQUEST_READ by index for any
index; batches are throttled because narrow links (ExpressLRS ≈ a few kB/s) drop bursts; the stall counter resets on
every new index, so only a link that delivers nothing for `maxStalledRounds` rounds fails. Measured: 900 params at 30 %
loss each way complete with `.narrowLink` (about 1 min); a silent vehicle fails within (maxStalledRounds + 1) ×
idleTimeout.

### 3.3 Set
- `set(name, value, now)`: type = the type stored for that name, else REAL32 (9). Registers a pending set (value,
  type, attempts 1, last sent now), replacing any earlier pending set for the same name; returns `[PARAM_SET]`.
- `tick` — set part (every tick, after the download part): for each pending set with `now − lastSent ≥ setTimeout`: if
  attempts ≥ `setAttempts` → remove it and emit `.setTimedOut(name)`; else attempts += 1, lastSent = now, resend the
  identical PARAM_SET. Messages: download requests first, then set retries; events likewise. Order among several
  pending sets is unspecified.
- Confirmation is the echoed PARAM_VALUE with that name (any index, 65535 included); `ok` false means the vehicle
  stored a different value (clamped or refused). Default config: 3 sends 1.5 s apart, timeout reported 4.5 s after the
  first send.
- `pendingSetNames`: pending names, sorted.
- `same(a, b, isInteger)`: integer types → equal after rounding each to the nearest integer (halves away from zero);
  float types → |a − b| ≤ max(1e-6, |a| × 1e-6) (relative to the requested value `a`).

## 4. Behaviour: ParamFile

Files saved by the app are loadable by desktop GCS tools (Mission Planner, QGroundControl, MAVProxy) and vice versa.

### 4.1 `formatValue(v)`
If v is integral (v equals v rounded) and |v| < 1e9 → the integer in decimal (no `.0`, `-0.0` → `0`). Otherwise Swift's
standard `description` of the `Float` (the shortest text that round-trips exactly, e.g. `0.135`, `0.15`, `1e-05`,
`1e+09`, `3.4028235e+38`, `nan`, `inf`). Requirement: `parse(format(x))` returns exactly the same Float for every finite
Float (tested on 3000 random bit patterns plus extremes).

### 4.2 `format(params, note:, meta:)`
Lines joined with `\n`, each terminated by `\n`, in this order:
1. if `note` is non-nil: `#NOTE: <note>`;
2. if `meta` is non-empty: `#META: ` + the pairs `key=value` sorted by key, joined with `;` (no escaping; values may
   contain `=`);
3. one line `NAME,VALUE` per parameter, names sorted ascending, value via `formatValue`.
Example: `["SERIAL6_BAUD": 460, "ATC_RAT_RLL_P": 0.135, "ACRO_BAL_ROLL": 1]`, note "test" →
`#NOTE: test\nACRO_BAL_ROLL,1\nATC_RAT_RLL_P,0.135\nSERIAL6_BAUD,460\n`.
`#META` (project decision P-07) records which vehicle a snapshot came from (keys used by the app: `fw`, `sysid`,
`frame_class`); it is a comment line, so other tools still load the file.

### 4.3 `parse(text)`
- Split into lines at any newline character; `\r\n` counts as one break (Windows files from desktop tools), `\r`
  alone too.
- Trim leading/trailing spaces and tabs. Skip empty lines and lines starting with `#`.
- Split the line into columns at `,`, tab or space; runs of separators produce no empty columns.
- If there are ≥ 5 columns and the first two parse as integers → QGroundControl row: name = column 3, value =
  column 4 (1-based). Else, if ≥ 2 columns → name = column 1, value = column 2. Else skip the line.
- Value: Swift `Float(String)` parsing (accepts `1e5`, `-3`, `0.135`; `nan`/`inf` parse but are then rejected). Keep the
  pair only if the value parsed, **is finite** (BUG-020: ArduPilot ignores non-finite PARAM_SETs, so they would only time
  out) and `isValidName(name)`. A later line with the same name wins.
- `isValidName`: 1…16 UTF-8 bytes, only ASCII letters, digits and `_`.
- Examples: `"RC1_MIN 1000\nRC1_MAX\t2000"` → both; `"BAD LINE"` skipped; a 25-character name skipped;
  `"1\t1\tSR6_EXTRA1\t4\t9"` → `SR6_EXTRA1 = 4`; `"ÄÖ,1"` skipped; `"FOO_C,1e40"` skipped (out of Float range: never stored as a non-finite value).

### 4.4 `parseMeta(text)`
- Look at lines (same splitting as `parse`), each trimmed of spaces/tabs; the **first** line that starts with exactly
  `#META:` (case-sensitive, no space before the colon) is the one used; later `#META:` lines are ignored. A `#NOTE:`
  line that contains `#META:` later on does not count. No such line → `[:]`.
- After the 6-character prefix, split at `;` dropping empty pieces; split each piece at the **first** `=`, dropping
  empty pieces; if exactly two pieces result, trim spaces/tabs around both and store key → value (a later duplicate
  key wins). Pieces without `=` or with an empty key/value side (before trimming) are ignored.
- Examples: `"#META:sysid=3"` → `["sysid": "3"]`; `"   #META: sysid = 4 ; fw = ArduSub  "` → `["sysid": "4", "fw":
  "ArduSub"]`; `"#META: sysid=1;sysid=2"` → `["sysid": "2"]`; `"#META: k=a=b=c"` → `["k": "a=b=c"]`; `"#META:"`,
  `"#META: ;;;"`, `"#META: novalue;=x"`, `"# META: …"`, `"#meta: …"` → `[:]`. A 20 000-line file with the META line last
  must still be found quickly (linear).

### 4.5 `isRestorable(name)` (project decision P-07: parameters a restore must never write)
False for: `SYSID_THISMAV`, `FORMAT_VERSION`; any name starting with `STAT_`; any name containing `_DEV_ID` or
`_DEVID`; any name starting with `INS` (with or without an instance digit) and ending with `_ID` (e.g. `INS_ACC_ID`,
`INS_GYR2_ID`, `INS_PRODUCT_ID`, `INS4_ACC_ID`, `INS5_GYR_ID`); any name starting with `COMPASS_PRIO` and ending with
`_ID` (`COMPASS_PRIO1_ID`…`COMPASS_PRIO3_ID`).
True for everything else (e.g. `SYSID_MYGCS`, `ID`, `DEV_ID`, `STATS`, `INS_GYRO_FILTER`, `INS_ACC1_CALTEMP`,
`INS_POS1_X`, `MAV1_EXTRA1`).
NT-02 / NT-06 were fixed on the dirty side on 2026-12-02 (rule above updated); `testBUG_NT02_*` and `testBUG_NT06_*` must pass.

## 5. Tests that pin it

- Unit: `ParameterTests.*` (`testDownloadCleanLink`, `testDownloadRecoversFromHeavyLossByRequestingMissingIndices`
  (900 params, 30 % loss each way, `.narrowLink`, every value and index right), `testDownloadFailsWhenVehicleIsSilent`,
  `testSetConfirmsWithEchoAndRetriesThroughLoss`, `testSetReportsClampedValue`, `testSetUsesVehicleReportedType`,
  `testIntegerComparison`); `ParamFileTests.*` (`testFormatLikeMissionPlanner`, `testParseMissionPlannerAndQGCFormats`,
  `testRoundTrip`); `BreakTestRegressionTests.test_BUG020_paramFileRejectsNonFinite`,
  `test_cov_paramSessionSetTimesOutWhenNoEcho`; `ProdFixesTests.testRestorableFilter`,
  `testMetaRoundTripAndStillParses`, `testParamEntryIdentifiable`; `NewCodeEdgeTests.testFormatParseRoundTripIsExactForManyValues`,
  `testMetaRoundTripForEveryRealVehicleIdentity`, `testParseMetaMalformedAndForeignFiles`, `testRestorableFilterTable`,
  `testParamEntryIdentityIsTheName`; known-failing `testBUG_NT02_*`, `testBUG_NT06_*`.
- Harness: `params`, `params_1500`, `param_set`, `param_file_roundtrip`, `param_nan`, `param_16char`,
  `param_count_change` (banner must contain "missing"), `disconnect_mid_transfer`, `servo_before_params`, `reboot`,
  `lossy_link`, `lossy_link_corrupt`, `nc_restore_filter`, `nc_param_armed_guard`, `nc_param_nan_setup`,
  `nc_param_huge_setup`, `probe:param_file_nan`; known-bug `nc_bug_restore_devid_params` (NT-02),
  `nc_bug_param_armed_midqueue` (NT-01, app layer).
- SITL: `sitl_params`, `sitl_param_set`, `sitl_param_file_roundtrip`, `sitl_rover_setup_params`, `sitl_sub_setup_params`,
  `sitl_lossy`, `sitl_lossy_b`, `sitl_lossy_c`, `sitl_reboot`.
- Catalyst UI: `test_C4_paramEditorListsAndBitmask`, `test_P09_paramNaN_newPagesDoNotCrash`,
  `test_P09_paramHuge_newPagesDoNotCrash`, `test_P01_proModeSendsTypedValue`, `test_SC16_everySetupPage_copter`.
