// Clean-room reimplementation from public specifications (mavlink.io "Serialization" and "Message Definitions",
// docs/cleanroom/MAVLinkPayload.md); see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

/// Static description of one message type (from the MAVLink XML).
public struct MAVMessageInfo: Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let crcExtra: UInt8
    /// Payload length without MAVLink 2 extension fields.
    public let minLength: Int
    /// Full payload length including extension fields.
    public let length: Int

    public init(id: UInt32, name: String, crcExtra: UInt8, minLength: Int, length: Int) {
        self.id = id
        self.name = name
        self.crcExtra = crcExtra
        self.minLength = minLength
        self.length = length
    }
}

/// A MAVLink message type with a packed little-endian payload.
public protocol MAVLinkMessage {
    static var mavInfo: MAVMessageInfo { get }
    init(payload: MAVLinkPayloadReader)
    func encode(into writer: inout MAVLinkPayloadWriter)
}

extension MAVLinkMessage {
    public var mavInfo: MAVMessageInfo { Self.mavInfo }

    /// The full-length payload (untruncated; MAVLink 2 trailing-zero truncation is done by the framer).
    public func payloadBytes() -> [UInt8] {
        var w = MAVLinkPayloadWriter(length: Self.mavInfo.length)
        encode(into: &w)
        return w.bytes
    }
}

/// Reads little-endian values from a payload that is zero-extended to the message's full length.
public struct MAVLinkPayloadReader {
    public let bytes: [UInt8]

    public init(_ payload: [UInt8], length: Int) {
        if payload.count < length {
            var b = payload
            b.append(contentsOf: repeatElement(0, count: length - payload.count))
            bytes = b
        } else {
            bytes = payload
        }
    }

    @inline(__always)
    private func le<T: FixedWidthInteger & UnsignedInteger>(_ o: Int, _: T.Type) -> T {
        var v: T = 0
        for i in 0..<MemoryLayout<T>.size {
            v |= T(bytes[o + i]) << (8 * i)
        }
        return v
    }

    @inline(__always) public func uint8(_ o: Int) -> UInt8 { bytes[o] }
    @inline(__always) public func int8(_ o: Int) -> Int8 { Int8(bitPattern: bytes[o]) }
    @inline(__always) public func uint16(_ o: Int) -> UInt16 { le(o, UInt16.self) }
    @inline(__always) public func int16(_ o: Int) -> Int16 { Int16(bitPattern: le(o, UInt16.self)) }
    @inline(__always) public func uint32(_ o: Int) -> UInt32 { le(o, UInt32.self) }
    @inline(__always) public func int32(_ o: Int) -> Int32 { Int32(bitPattern: le(o, UInt32.self)) }
    @inline(__always) public func uint64(_ o: Int) -> UInt64 { le(o, UInt64.self) }
    @inline(__always) public func int64(_ o: Int) -> Int64 { Int64(bitPattern: le(o, UInt64.self)) }
    @inline(__always) public func float(_ o: Int) -> Float { Float(bitPattern: le(o, UInt32.self)) }
    @inline(__always) public func double(_ o: Int) -> Double { Double(bitPattern: le(o, UInt64.self)) }
}

/// Writes little-endian values into a zero-filled payload of fixed length.
public struct MAVLinkPayloadWriter {
    public private(set) var bytes: [UInt8]

    public init(length: Int) {
        bytes = [UInt8](repeating: 0, count: length)
    }

    @inline(__always)
    private mutating func putLE<T: FixedWidthInteger & UnsignedInteger>(_ v: T, _ o: Int) {
        for i in 0..<MemoryLayout<T>.size {
            bytes[o + i] = UInt8(truncatingIfNeeded: v >> (8 * i))
        }
    }

    @inline(__always) public mutating func put(_ v: UInt8, _ o: Int) { bytes[o] = v }
    @inline(__always) public mutating func put(_ v: Int8, _ o: Int) { bytes[o] = UInt8(bitPattern: v) }
    @inline(__always) public mutating func put(_ v: UInt16, _ o: Int) { putLE(v, o) }
    @inline(__always) public mutating func put(_ v: Int16, _ o: Int) { putLE(UInt16(bitPattern: v), o) }
    @inline(__always) public mutating func put(_ v: UInt32, _ o: Int) { putLE(v, o) }
    @inline(__always) public mutating func put(_ v: Int32, _ o: Int) { putLE(UInt32(bitPattern: v), o) }
    @inline(__always) public mutating func put(_ v: UInt64, _ o: Int) { putLE(v, o) }
    @inline(__always) public mutating func put(_ v: Int64, _ o: Int) { putLE(UInt64(bitPattern: v), o) }
    @inline(__always) public mutating func put(_ v: Float, _ o: Int) { putLE(v.bitPattern, o) }
    @inline(__always) public mutating func put(_ v: Double, _ o: Int) { putLE(v.bitPattern, o) }
}

/// Helpers for `char[N]` fields: NUL-padded, not necessarily NUL-terminated UTF-8 text.
public enum MAVString {
    /// Bytes up to (not including) the first NUL, or all bytes; lossy UTF-8 (invalid sequences become U+FFFD).
    public static func decode(_ bytes: [UInt8]) -> String {
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        return String(decoding: bytes[0..<end], as: UTF8.self)
    }

    /// UTF-8 bytes cut to at most `length`, then NUL-padded to exactly `length`. No terminator is forced.
    public static func encode(_ string: String, length: Int) -> [UInt8] {
        let n = max(0, length)
        var out = Array(string.utf8.prefix(n))
        if out.count < n { out.append(contentsOf: repeatElement(0, count: n - out.count)) }
        return out
    }
}
