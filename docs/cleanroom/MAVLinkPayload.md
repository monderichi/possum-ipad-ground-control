# B-1: MAVLinkPayload (message protocol, payload reader/writer, strings)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/MAVLinkPayload.swift`.

## 1. Public interface

```
public struct MAVMessageInfo: Equatable, Sendable {                       // App (via .mavInfo), tests, generated code
    public let id: UInt32
    public let name: String
    public let crcExtra: UInt8
    public let minLength: Int
    public let length: Int
    public init(id: UInt32, name: String, crcExtra: UInt8, minLength: Int, length: Int)
}

public protocol MAVLinkMessage {                                          // App, tests, generated code
    static var mavInfo: MAVMessageInfo { get }
    init(payload: MAVLinkPayloadReader)
    func encode(into writer: inout MAVLinkPayloadWriter)
}

extension MAVLinkMessage {
    public var mavInfo: MAVMessageInfo { get }                            // App (e.g. type(of:).mavInfo / instance)
    public func payloadBytes() -> [UInt8]                                 // tests, framing
}

public struct MAVLinkPayloadReader {                                      // generated code, framing
    public let bytes: [UInt8]
    public init(_ payload: [UInt8], length: Int)
    public func uint8(_ o: Int) -> UInt8
    public func int8(_ o: Int) -> Int8
    public func uint16(_ o: Int) -> UInt16
    public func int16(_ o: Int) -> Int16
    public func uint32(_ o: Int) -> UInt32
    public func int32(_ o: Int) -> Int32
    public func uint64(_ o: Int) -> UInt64
    public func int64(_ o: Int) -> Int64
    public func float(_ o: Int) -> Float
    public func double(_ o: Int) -> Double
}

public struct MAVLinkPayloadWriter {                                      // generated code, tests (FixtureTests)
    public private(set) var bytes: [UInt8]
    public init(length: Int)
    public mutating func put(_ v: UInt8, _ o: Int)
    public mutating func put(_ v: Int8, _ o: Int)
    public mutating func put(_ v: UInt16, _ o: Int)
    public mutating func put(_ v: Int16, _ o: Int)
    public mutating func put(_ v: UInt32, _ o: Int)
    public mutating func put(_ v: Int32, _ o: Int)
    public mutating func put(_ v: UInt64, _ o: Int)
    public mutating func put(_ v: Int64, _ o: Int)
    public mutating func put(_ v: Float, _ o: Int)
    public mutating func put(_ v: Double, _ o: Int)
}

public enum MAVString {                                                   // App (decode), harness, tests
    public static func decode(_ bytes: [UInt8]) -> String
    public static func encode(_ string: String, length: Int) -> [UInt8]
}
```
The accessors may be `@inline(__always)` (performance only).

## 2. Behaviour

Public sources: mavlink.io "Serialization" (little-endian, packed payload, MAVLink 2 trailing-zero truncation),
"Message Definitions" (`char[N]` fields are NUL-padded, not necessarily NUL-terminated).

- `MAVMessageInfo`: plain value. `minLength` = payload length without MAVLink 2 extension fields; `length` = full
  length. Equality is memberwise.
- `MAVLinkMessage.mavInfo` (instance) returns the type's static `mavInfo`.
- `payloadBytes()` returns the **full-length, untruncated** payload: a writer of `length` zero bytes, then
  `encode(into:)`. Truncation for MAVLink 2 is the framer's job (B-1 framing), not this function's.
- `MAVLinkPayloadReader(payload, length:)`: if the payload is shorter than `length`, `bytes` is the payload followed
  by zeros up to `length` (MAVLink 2 senders strip trailing zeros); if equal or longer, `bytes` is the payload
  unchanged (extra bytes are kept, never read by generated code).
- Reader accessors read **little-endian** at byte offset `o` of `bytes`: unsigned as-is; signed types are the
  two's-complement reinterpretation of the unsigned value of the same width; `float`/`double` are the IEEE-754 bit
  patterns of the 32/64-bit unsigned values (NaN payloads preserved, no conversion). An out-of-range offset is a
  programming error (the generated code never produces one because the reader is padded to `length`).
- `MAVLinkPayloadWriter(length:)` starts with `length` zero bytes. Each `put` writes the value little-endian at offset
  `o`, overwriting; signed values as their two's-complement bit pattern; floats as their IEEE bit pattern. `bytes` is
  readable, not settable from outside.
- `MAVString.decode`: takes the bytes **up to (not including) the first 0x00**, or all bytes if there is none, and
  decodes them as UTF-8; invalid sequences become U+FFFD (lossy decode, never fails). Examples: a 16-byte name with no
  NUL (`"SR0_POSITION_XYZ"`) decodes completely.
- `MAVString.encode(string, length:)`: the string's UTF-8 bytes, cut to at most `length` bytes (a cut may split a
  multi-byte character; that is accepted), then padded with 0x00 to exactly `length` bytes. No terminator is forced
  when the text fills the field.

## 3. Tests that pin it

- Unit: `CoreTests.testV2TruncatedPayloadIsZeroExtended`, `testStringHelpers`, `testSignedPacketIsFramedAndSignatureSkipped`,
  `FixtureTests.*` (every type, every offset, float bit patterns), `ParameterTests.testSetUsesVehicleReportedType`
  (name encode/decode), all protocol tests.
- Harness: `param_16char` (16-character name without NUL, read and written), `statustext_flood`, `nc_statustext_burst`,
  `nan_values`, `inf_values`, `huge_values` (float bit patterns pass through untouched), `probe:fuzz_pipeline`.
- SITL: all `sitl_*`.
