// Clean-room reimplementation from public specifications (mavlink.io "Serialization: Checksum", CRC catalogue entry
// CRC-16/MCRF4XX, docs/cleanroom/X25CRC.md); see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

/// The MAVLink checksum ("X.25 CRC"), i.e. CRC-16/MCRF4XX: reflected polynomial 0x8408 (0x1021 reversed),
/// initial value 0xFFFF, reflected input and output, no final XOR. Check value of "123456789" is 0x6F91.
public enum X25CRC {
    public static let seed: UInt16 = 0xFFFF

    /// Feeds one byte into a running CRC and returns the new CRC.
    @inline(__always)
    public static func accumulate(_ byte: UInt8, _ crc: UInt16) -> UInt16 {
        var c = crc ^ UInt16(byte)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (c >> 1) ^ 0x8408 : c >> 1
        }
        return c
    }

    /// CRC of `bytes`, starting from `seed`. Empty input returns `seed`.
    public static func calculate<S: Sequence>(_ bytes: S, seed: UInt16 = X25CRC.seed) -> UInt16
        where S.Element == UInt8 {
        var crc = seed
        for b in bytes { crc = accumulate(b, crc) }
        return crc
    }
}
