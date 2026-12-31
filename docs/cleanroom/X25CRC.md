# B-1: X25CRC

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/X25CRC.swift`.

## 1. Public interface

```
public enum X25CRC {                                                    // tests; framing (internal use)
    public static let seed: UInt16                                      // = 0xFFFF
    public static func accumulate(_ byte: UInt8, _ crc: UInt16) -> UInt16
    public static func calculate<S: Sequence>(_ bytes: S, seed: UInt16 = X25CRC.seed) -> UInt16
        where S.Element == UInt8
}
```
Used by: tests (`CoreTests`), `MAVLinkFraming` (B-1), the message generator (CRC_EXTRA, B-2). Not used by `App/`.
`accumulate` may stay `@inline(__always)` (performance only).

## 2. Behaviour

- The checksum is **CRC-16/MCRF4XX**, which MAVLink calls "X.25 CRC": polynomial 0x1021 in reflected form (0x8408),
  initial value 0xFFFF, input and output reflected, **no final XOR**. Public sources: mavlink.io "Serialization →
  Checksum"; the reference `crc_accumulate` in the MIT `mavlink/c_library_v2` header `checksum.h`; the CRC catalogue
  entry "CRC-16/MCRF4XX" (check value 0x6F91).
- `accumulate(byte, crc)` returns the CRC after feeding one byte into a running CRC.
- `calculate(bytes, seed:)` starts from `seed` and accumulates every byte in order. Empty input returns `seed`.
- `calculate` must accept any `Sequence` of `UInt8`, including `ArraySlice` (framing passes slices).
- Pure, thread-safe, no allocation per byte.

## 3. Tests that pin it

- Unit: `CoreTests.testCRCCheckValue` ("123456789" → 0x6F91), `CoreTests.testSignedPacketIsFramedAndSignatureSkipped`
  (builds a frame CRC by hand), and indirectly every framing/fixture test (`FixtureTests`, all protocol tests).
- Harness: every scenario (every frame is CRC-checked). SITL: all `sitl_*`.
