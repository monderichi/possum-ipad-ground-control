# B-1: MAVLinkFraming (packet, framer, streaming parser, sender)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/MAVLinkFraming.swift`.
`MAVLinkSender.pack(any:)` lives in `CommandProtocol.swift` today; it is specified here (§2.6) and may move into this
file.

## 1. Public interface

```
public enum MAVLinkConstants {                                    // tests
    public static let stxV1: UInt8                                // 0xFE
    public static let stxV2: UInt8                                // 0xFD
    public static let headerLengthV1: Int                         // 6  (STX..msgid)
    public static let headerLengthV2: Int                         // 10 (STX..msgid)
    public static let signatureLength: Int                        // 13
    public static let incompatFlagSigned: UInt8                   // 0x01
}

public struct MAVLinkPacket: Equatable {                          // App, tests
    public enum Version: UInt8 { case v1 = 1, v2 = 2 }
    public let version: Version
    public let sequence: UInt8
    public let systemID: UInt8
    public let componentID: UInt8
    public let messageID: UInt32
    public let incompatFlags: UInt8                               // internal-only use today
    public let compatFlags: UInt8                                 // internal-only use today
    public let payload: [UInt8]
    public let signature: [UInt8]?                                // tests
    public let raw: [UInt8]                                       // App (replay), tests
    public var info: MAVMessageInfo? { get }
    public var name: String { get }                               // App (inspector)
    public var isSigned: Bool { get }                             // tests
    public func decode() -> MAVLinkMessage?                       // App (inspector)
    public func decode<M: MAVLinkMessage>(_ type: M.Type) -> M?   // App, tests
}
// (no public init: packets are created by the framer only)

public enum MAVLinkFraming {
    public enum FrameResult {                                     // internal-only use today (TLogReader)
        case needMoreData
        case invalid(FrameError)
        case frame(MAVLinkPacket, length: Int)
    }
    public enum FrameError: Equatable {
        case notStartByte
        case badCRC
        case unknownMessage(UInt32)
    }
    public static func frame(in buf: [UInt8], at start: Int) -> FrameResult
    public static func encodeV2(messageID: UInt32, crcExtra: UInt8, payload: [UInt8],
                                sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8]       // harness, tests
    public static func encodeV1(messageID: UInt32, crcExtra: UInt8, payload: [UInt8],
                                sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8]?      // tests
    public static func encode<M: MAVLinkMessage>(_ message: M, version: MAVLinkPacket.Version = .v2,
                                                 sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8]  // harness, tests
}

public final class MAVLinkParser {                                // App, harness, tests
    public struct Stats: Equatable {
        public var packetsReceived: Int      // = 0
        public var crcErrors: Int            // = 0
        public var unknownMessages: Int      // = 0
        public var bytesDiscarded: Int       // = 0
        public var packetsLost: Int          // = 0
        public init()
    }
    public private(set) var stats: Stats
    public init()
    public func reset()
    public func parse(_ data: Data) -> [MAVLinkPacket]
    public func parse(_ bytes: [UInt8]) -> [MAVLinkPacket]
}

public final class MAVLinkSender {                                // App, harness, tests
    public var systemID: UInt8
    public var componentID: UInt8
    public var version: MAVLinkPacket.Version
    public private(set) var nextSequence: UInt8                   // starts at 0
    public init(systemID: UInt8 = 255, componentID: UInt8 = 190, version: MAVLinkPacket.Version = .v2)
    public func takeSequence() -> UInt8
    public func pack<M: MAVLinkMessage>(_ message: M) -> [UInt8]
}
extension MAVLinkSender {
    public func pack(any message: MAVLinkMessage) -> [UInt8]      // App, tests
}
```

## 2. Behaviour

Public sources: mavlink.io "Serialization" (v1/v2 frame layout, CRC coverage, CRC_EXTRA, payload truncation),
"MAVLink 2" (incompat flags, `MAVLINK_IFLAG_SIGNED`), "Message Signing" (13-byte signature: link id 1, timestamp 6,
signature 6), "Packet loss" (sequence numbers per sender).

### 2.1 Frame layout
- v1: `FE len seq sysid compid msgid(1) payload(len) crcLo crcHi` → 6 + len + 2 bytes.
- v2: `FD len incompat compat seq sysid compid msgid(3, little-endian) payload(len) crcLo crcHi [signature(13)]` →
  10 + len + 2 (+13 if `incompat & 0x01`).
- CRC: X.25 (B-1 X25CRC) over all header bytes **after** STX through the end of the payload, then one more byte:
  the message's `crcExtra`. Stored little-endian. The signature is not covered and is **not verified**.

### 2.2 `MAVLinkFraming.frame(in:at:)` (decide one frame starting exactly at `start`)
Checks in this order:
1. No byte at `start` → `.needMoreData`.
2. Byte is neither 0xFE nor 0xFD → `.invalid(.notStartByte)`.
3. Fewer than 2 bytes, or fewer than the header length (6 or 10), or fewer than the full frame length computed from
   `len` and (v2) the signed flag → `.needMoreData`. (A huge `len` therefore waits for enough bytes before failing.)
4. Message ID not in the generated table (`MAVLinkMessages.info(for:)` is nil) → `.invalid(.unknownMessage(id))`
   (cannot be CRC-checked; treated as noise).
5. CRC mismatch → `.invalid(.badCRC)`.
6. Otherwise `.frame(packet, length: total frame bytes)`.
The packet: `version` from STX; v1 has `incompatFlags`/`compatFlags` 0 and no signature; `payload` = the payload bytes
exactly as received (may be shorter or longer than the table length; no checks); `signature` = the 13 bytes when the
signed flag is set, else nil; `raw` = the whole frame STX through signature. `len` is not compared with the table's
lengths.

### 2.3 Packet accessors
- `info` = table lookup by `messageID`; `name` = `info.name`, or `"UNKNOWN_<id>"` if unknown (decimal id).
- `isSigned` ⇔ `signature != nil`.
- `decode()` = `MAVLinkMessages.decode(id:payload:)` (zero-extends short payloads).
- `decode(M.self)`: nil when `messageID != M.mavInfo.id`; otherwise `M(payload:)` with a reader over `payload`
  zero-extended to `M.mavInfo.length`.

### 2.4 Encoding
- `encodeV2`: payload length `n` = the given payload with **trailing 0x00 bytes removed, but at least 1 byte kept**
  (an all-zero payload is sent as one zero byte). Header `FD n 00 00 seq sysid compid id0 id1 id2` (incompat and compat
  flags 0, never signs), payload[0..<n], CRC as in §2.1.
- `encodeV1`: returns nil if `messageID >= 256` or the payload is longer than 255 bytes. Otherwise sends the payload
  **as given, untruncated, including any MAVLink 2 extension fields** (it is called with `payloadBytes()`, i.e. the
  full length). This matches pymavlink's `force_mavlink1` output and the fixture tests require it.
- `encode(message, version:…)`: payload = `message.payloadBytes()`; for `.v1`, use `encodeV1` when it returns a frame,
  otherwise fall back to `encodeV2`; for `.v2`, `encodeV2`.

### 2.5 `MAVLinkParser` (streaming)
- Keeps an internal byte buffer across calls. `parse` appends the new bytes, then repeatedly calls `frame(in:at:)` at
  the current position:
  - `.needMoreData` → stop and keep the unconsumed bytes for the next call.
  - `.invalid` → count it (`badCRC` → `crcErrors += 1`; `unknownMessage` → `unknownMessages += 1`; `notStartByte` →
    no counter), `bytesDiscarded += 1`, and advance **exactly one byte** (rescan from the next byte; a fake or
    corrupted STX must never swallow the real frames behind it).
  - `.frame` → `packetsReceived += 1`, update loss tracking (below), append the packet, advance by the frame length.
- Returns the packets completed by this call, in stream order. Chunk boundaries never matter (any split of the same
  stream yields the same packets and stats).
- Memory: consumed bytes must be released (today: the buffer is emptied when everything was consumed and compacted when
  more than 4096 consumed bytes precede unconsumed data). Not observable except through memory use; must stay bounded
  on endless noise.
- `parse(Data)` is the same as `parse([UInt8](data))`.
- `reset()` clears the buffer, the loss-tracking state and the stats (`Stats()`).

**Loss estimate (`packetsLost`)**, a project requirement (BUG-016, `testing/FIX_LOG.md`: reordering and duplicates
used to be counted as loss, 30 % loss with jitter showed as ~93 %):
- Tracked separately per source, key = (systemID, componentID). The first packet from a source only records its
  sequence.
- For each later packet, `gap` = (seq − (last + 1)) mod 256.
  - `gap == 0`: in order; record seq as last.
  - `1 ≤ gap ≤ 127`: `gap` packets were skipped: `packetsLost += gap`, remember each skipped sequence number for this
    source as "missing" (if the remembered set for the source then holds more than 128 entries, forget all of them:
    a long outage, the window is only meant for reordering); record seq as last.
  - `gap ≥ 128`: a late (reordered) or duplicate packet. Do **not** change `last`. If seq is in this source's missing
    set, remove it and, if `packetsLost > 0`, decrement `packetsLost` (it arrived after all). Duplicates change nothing.
- Example: sequences 0,1,2,5,6 → received 5, lost 2. 100 packets with every pair (0,1),(3,4),… swapped → lost 0.
  Every frame delivered twice → lost 0, received counts both copies.

### 2.6 `MAVLinkSender`
- Defaults: system 255, component 190 (`MAV_COMP_ID_MISSIONPLANNER` in the MIT `common.xml`; the app keeps this
  identity because ArduPilot and other GCS tools recognise it), MAVLink 2.
- `takeSequence()` returns `nextSequence` and then increments it, wrapping 255 → 0. Thread-safe (a lock): concurrent
  callers never get the same number twice in a row.
- `pack(message)` = take a sequence, then `MAVLinkFraming.encode(message, version: version, sequence:, systemID:,
  componentID:)`.
- `pack(any:)` does the same for a message whose concrete type is only known at runtime (uses the dynamic type's
  `mavInfo`); output is byte-identical to `pack(_:)` for the same message and sequence.
- Properties are plain stored vars (the app may change version/ids between packs).

## 3. Tests that pin it

- Unit: `CoreTests.testSenderSequenceWrapsAndUsesGCSIdentity`, `testV2TruncatedPayloadIsZeroExtended` (ATTITUDE with only
  `timeBootMs = 1234` → `len` byte 2), `testSignedPacketIsFramedAndSignatureSkipped`, `testPacketLossFromSequenceGaps`;
  `FixtureTests.*` (v1/v2 byte parity, raw, header fields, noisy stream chunked by 37 bytes with fake STX bytes and a
  corrupted frame → every real frame found and `crcErrors ≥ 1`); `BreakTestRegressionTests.test_BUG016_reorderedPacketsAreNotLoss`,
  `test_cov_parserSurvivesOversizedLengthAndNoise`, `test_cov_duplicatesDoNotCountAsLoss`;
  `CommandTests.testPackAnyMatchesGenericPack`; all protocol tests (they run real framing both ways).
- Harness: `connect`, `connect_udp_listen`, `connect_udp_connect`, `malformed`, `dup_reorder`, `reorder`, `lossy_link`,
  `lossy_link_corrupt`, `blackout`, `high_rate`, `second_vehicle`, `other_gcs`, `compid_switch`, `long_session`,
  `probe:fuzz_pipeline`, `probe:fuzz_pipeline_skip_known`, `replay`.
- SITL: `sitl_smoke`, `sitl_lossy`, `sitl_lossy_b`, `sitl_lossy_c`, and all other `sitl_*`.
- Catalyst UI: `test_A1_B1_launchAndConnect`, `test_SC13_inspector` (packet names, decoded fields in declaration
  order), `test_perf_highRateAndFlood`, `test_perf_longSession`, `test_D4_radioBars`.
