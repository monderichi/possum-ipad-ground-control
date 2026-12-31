import XCTest
@testable import MAVLinkKit

/// Edge cases for the MAVLinkKit code added by GUI round 1 and the production fixes (testing/NEW_CODE_TESTS.md):
/// RateCurve (P-05), finiteInt / finiteUInt32 (P-09),
/// ParamFile META + isRestorable (P-07), ParamEntry.id (P-13).
final class NewCodeEdgeTests: XCTestCase {

    // MARK: RateCurve (P-05)

    private static let stickGrid: [Double] = stride(from: -1.0, through: 1.0, by: 0.01).map { $0 } + [-1, -0.999, 0.999, 1]
    private static let expoGrid: [Double] = stride(from: -1.0, through: 0.94, by: 0.02).map { $0 } + [0.949, 0.9499]

    func testRateCurveMonotonicAndBoundedOverTheWholeRange() {
        var worst = ""
        for e in Self.expoGrid {
            var prev = -Double.infinity
            for x in Self.stickGrid.sorted() {
                let y = RateCurve.inputExpo(x, expo: e)
                if !y.isFinite || abs(y) > 1 + 1e-12 { worst = "not bounded: x=\(x) e=\(e) y=\(y)"; break }
                if y < prev - 1e-12 { worst = "not monotonic: x=\(x) e=\(e) y=\(y) prev=\(prev)"; break }
                prev = y
            }
            if !worst.isEmpty { break }
        }
        XCTAssertTrue(worst.isEmpty, worst)
    }

    func testRateCurveOddSymmetryEndpointsAndSign() {
        for e in Self.expoGrid {
            XCTAssertEqual(RateCurve.inputExpo(1, expo: e), 1, accuracy: 1e-12, "e=\(e)")
            XCTAssertEqual(RateCurve.inputExpo(-1, expo: e), -1, accuracy: 1e-12, "e=\(e)")
            XCTAssertEqual(RateCurve.inputExpo(0, expo: e), 0, accuracy: 1e-12, "e=\(e)")
            for x in [0.1, 0.33, 0.5, 0.9] {
                XCTAssertEqual(RateCurve.inputExpo(-x, expo: e), -RateCurve.inputExpo(x, expo: e), accuracy: 1e-12, "x=\(x) e=\(e)")
                // positive expo softens the centre, negative expo sharpens it
                let y = RateCurve.inputExpo(x, expo: e)
                if e > 0 { XCTAssertTrue(y <= x + 1e-12, "e=\(e) x=\(x) y=\(y)") }
                if e < 0 { XCTAssertTrue(y >= x - 1e-12, "e=\(e) x=\(x) y=\(y)") }
            }
        }
    }

    func testRateCurveOutOfRangeAndNonFiniteInputs() {
        XCTAssertEqual(RateCurve.inputExpo(5, expo: 0.3), 1, accuracy: 1e-12)          // stick clamped
        XCTAssertEqual(RateCurve.inputExpo(-5, expo: 0.3), -1, accuracy: 1e-12)
        XCTAssertEqual(RateCurve.inputExpo(.infinity, expo: 0.3), 1, accuracy: 1e-12)
        XCTAssertEqual(RateCurve.inputExpo(-.infinity, expo: -0.5), -1, accuracy: 1e-12)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: .nan), 0.5, accuracy: 1e-12)     // NaN expo -> linear
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: .infinity), 0.5, accuracy: 1e-12) // >= 0.95 -> linear
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 1.0), 0.5, accuracy: 1e-12)
        // non-finite expo (either sign) is drawn linear; a huge finite negative expo is limited to -1 (bounded)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: -.infinity), 0.5, accuracy: 1e-12)
        let y = RateCurve.inputExpo(0.5, expo: -1e30)
        XCTAssertTrue(y.isFinite && y > 0.5 && y <= 1, "\(y)")
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: -50), RateCurve.inputExpo(0.5, expo: -1), accuracy: 1e-12)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 0), 0.5, accuracy: 1e-12)
    }

    /// ArduPilot parity: expo >= 0.95 is linear, just below it the curve is very flat. The Rates page slider ends at 0.95,
    /// so the drawn curve jumps at the last step, exactly as the vehicle behaves (documented, not a bug).
    func testRateCurveLinearAtThe095Cutoff() {
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 0.95), 0.5, accuracy: 1e-12)
        XCTAssertTrue(RateCurve.inputExpo(0.5, expo: 0.9499) < 0.06)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 0.90), 0.0909, accuracy: 0.0001)
    }

    func testRateScalesWithMaxRate() {
        XCTAssertEqual(RateCurve.rate(1, maxRate: 1080, expo: 0.3), 1080, accuracy: 1e-9)
        XCTAssertEqual(RateCurve.rate(0.5, maxRate: 0, expo: 0.3), 0, accuracy: 1e-12)
        XCTAssertEqual(RateCurve.rate(0.5, maxRate: 202.5, expo: 0), 101.25, accuracy: 1e-9)
        // the Rates page draws x = 0...1 in 40 steps: every point finite and inside 0...maxRate
        for e in [-1.0, -0.5, 0, 0.3, 0.9, 0.95] {
            for i in 0...40 {
                let r = RateCurve.rate(Double(i) / 40, maxRate: 1080, expo: e)
                XCTAssertTrue(r.isFinite && r >= 0 && r <= 1080 + 1e-9, "i=\(i) e=\(e) r=\(r)")
            }
        }
    }

    // MARK: finiteInt / finiteUInt32 (P-09)

    func testFiniteIntBoundaries() {
        XCTAssertEqual(finiteInt(-0.0), 0)
        XCTAssertEqual(finiteInt(0.5), 1)     // schoolbook rounding, away from zero
        XCTAssertEqual(finiteInt(-0.5), -1)
        XCTAssertEqual(finiteInt(1.4999999), 1)
        XCTAssertEqual(finiteInt(Float(Int32.min)), Int(Int32.min))
        XCTAssertNil(finiteInt(-2147483904)) // next Float below Int32.min
        XCTAssertNil(finiteInt(Float(Int64.max)))
        XCTAssertNil(finiteInt(.greatestFiniteMagnitude))
        XCTAssertNil(finiteInt(-.greatestFiniteMagnitude))
        XCTAssertNil(finiteInt(-.infinity))
        XCTAssertNil(finiteInt(-.nan))
        XCTAssertNil(finiteInt(.signalingNaN))
        XCTAssertEqual(finiteInt(.leastNonzeroMagnitude), 0)
        // Float(Int32.max) is 2^31 (Float can't hold 2^31-1); it is accepted and fits Int on 64-bit (documented)
        XCTAssertEqual(finiteInt(Float(Int32.max)), 2147483648)
    }

    func testFiniteUInt32Boundaries() {
        XCTAssertEqual(finiteUInt32(-0.0), 0)
        XCTAssertEqual(finiteUInt32(-0.4), 0)  // rounds to -0
        XCTAssertNil(finiteUInt32(-0.5))       // rounds to -1
        XCTAssertEqual(finiteUInt32(4294967040), 4294967040) // largest Float below 2^32
        XCTAssertNil(finiteUInt32(4294967296))
        XCTAssertNil(finiteUInt32(Float(UInt32.max))) // == 2^32 as a Float
        XCTAssertNil(finiteUInt32(-.infinity))
        XCTAssertNil(finiteUInt32(.signalingNaN))
        XCTAssertEqual(finiteUInt32(65535.5), 65536)
        // SERVO_BLH_RVMASK bits survive the round trip through Float for every single-motor mask (outputs 1...24)
        for bit in 0..<24 {
            let m = UInt32(1) << UInt32(bit)
            XCTAssertEqual(finiteUInt32(Float(m)), m, "bit \(bit)")
        }
    }

    // MARK: ParamFile META + round trip (P-07)

    func testFormatParseRoundTripIsExactForManyValues() {
        var rng = NewCodeSeededRNG(seed: 42)
        var values: [String: Float] = [:]
        var i = 0
        while values.count < 3000 {
            let bits = UInt32(truncatingIfNeeded: rng.next())
            let f = Float(bitPattern: bits)
            if f.isFinite { values[String(format: "P%05d", i)] = f }
            i += 1
        }
        for (k, v) in [("Z_ONE_E9", Float(1e9)), ("Z_NEG_E9", Float(-1e9)), ("Z_MAX", Float.greatestFiniteMagnitude),
                       ("Z_MIN", -Float.greatestFiniteMagnitude), ("Z_TINY", Float.leastNonzeroMagnitude), ("Z_POINT1", Float(0.1)),
                       ("Z_2P24P1", Float(16777217)), ("Z_INT32", Float(Int32.max))] {
            values[k] = v
        }
        let back = ParamFile.parse(ParamFile.format(values, note: "round trip", meta: ["fw": "ArduCopter", "sysid": "1"]))
        XCTAssertEqual(back.count, values.count)
        var mismatch: [String] = []
        for (k, v) in values where back[k] != v { mismatch.append("\(k): \(v) -> \(String(describing: back[k]))") }
        XCTAssertTrue(mismatch.isEmpty, "\(mismatch.count) values changed, e.g. \(mismatch.prefix(3))")
    }

    func testMetaRoundTripForEveryRealVehicleIdentity() {
        for fw in ["ArduCopter", "ArduRover", "ArduSub", "ArduPlane", "AntennaTracker"] {
            for sysid in [1, 2, 42, 254, 255] {
                for fc in [0, 1, 2, 7, 15] {
                    let meta = ["fw": fw, "sysid": String(sysid), "frame_class": String(fc)]
                    let text = ParamFile.format(["A": 1], note: "n", meta: meta)
                    XCTAssertEqual(ParamFile.parseMeta(text), meta)
                }
            }
        }
        // values that contain '=' keep everything after the first '='
        XCTAssertEqual(ParamFile.parseMeta(ParamFile.format([:], meta: ["k": "a=b=c"]))["k"], "a=b=c")
        // no meta -> no #META line, and parseMeta is empty
        XCTAssertFalse(ParamFile.format(["A": 1]).contains("#META"))
    }

    func testParseMetaMalformedAndForeignFiles() {
        XCTAssertTrue(ParamFile.parseMeta("").isEmpty)
        XCTAssertTrue(ParamFile.parseMeta("#META:").isEmpty)
        XCTAssertTrue(ParamFile.parseMeta("#META: ;;;").isEmpty)
        XCTAssertTrue(ParamFile.parseMeta("#META: novalue;=x").isEmpty)
        XCTAssertEqual(ParamFile.parseMeta("#META:sysid=3"), ["sysid": "3"])                 // no space after the colon
        XCTAssertEqual(ParamFile.parseMeta("   #META: sysid = 4 ; fw = ArduSub  "), ["sysid": "4", "fw": "ArduSub"])
        XCTAssertEqual(ParamFile.parseMeta("#META: sysid=1;sysid=2"), ["sysid": "2"])        // last duplicate wins
        XCTAssertEqual(ParamFile.parseMeta("#META: sysid=5\r\nA,1\r\n"), ["sysid": "5"])     // Windows line endings
        XCTAssertEqual(ParamFile.parseMeta("#META: sysid=6\rA,1\r"), ["sysid": "6"])         // old Mac line endings
        XCTAssertEqual(ParamFile.parseMeta("A,1\n#META: sysid=8\n#META: sysid=9\n"), ["sysid": "8"]) // first one wins
        XCTAssertTrue(ParamFile.parseMeta("#NOTE: #META: sysid=1\n").isEmpty)             // inside a note: ignored
        XCTAssertTrue(ParamFile.parseMeta("# META: sysid=1\n#meta: sysid=1\n").isEmpty)   // exact, case-sensitive tag
        // Mission Planner / QGC files carry no META: the Backups page shows "no vehicle info"
        let mp = "#NOTE: 12/1/2026 MP\nACRO_RP_RATE,360\n"
        let qgc = "# Onboard parameters for Vehicle 1\n1\t1\tACRO_RP_RATE\t360\t9\n"
        XCTAssertTrue(ParamFile.parseMeta(mp).isEmpty)
        XCTAssertTrue(ParamFile.parseMeta(qgc).isEmpty)
        XCTAssertEqual(ParamFile.parse(qgc), ["ACRO_RP_RATE": 360])
        // a huge file with the META line last still parses quickly and finds it
        var big = ""
        for i in 0..<20000 { big += "P\(i),\(i)\n" }
        big += "#META: sysid=77\n"
        XCTAssertEqual(ParamFile.parseMeta(big)["sysid"], "77")
    }

    func testRestorableFilterTable() {
        let never = ["SYSID_THISMAV", "MAV_SYSID", "FORMAT_VERSION", "STAT_BOOTCNT", "STAT_FLTTIME", "STAT_RUNTIME", "STAT_RESET", "STAT_DISTFLWN",
                     "COMPASS_DEV_ID", "COMPASS_DEV_ID8", "BARO1_DEVID", "BARO3_DEVID", "ARSPD_DEVID", "ARSPD6_DEVID", "MNT1_DEVID",
                     "INS_ACC_ID", "INS_ACC3_ID", "INS_GYR_ID", "INS_GYR3_ID", "INS_PRODUCT_ID"]
        for n in never { XCTAssertFalse(ParamFile.isRestorable(n), n) }
        let always = ["SYSID_MYGCS", "MAV_GCS_SYSID", "ATC_RAT_RLL_P", "FRAME_CLASS", "FRAME_TYPE", "COMPASS_OFS_X", "INS_ACCOFFS_X",
                      "INS_GYROFFS_Z", "INS_ACC1_CALTEMP", "SERVO_BLH_RVMASK", "ACRO_RP_RATE", "ID", "DEV_ID", "STATS",
                      "MOT_SPIN_ARM", "SERIAL6_PROTOCOL", "MAV1_EXTRA1", "FENCE_ALT_MAX", "INS_POS1_X"]
        for n in always { XCTAssertTrue(ParamFile.isRestorable(n), n) }
    }

    /// NT-02 (known bug): COMPASS_PRIOn_ID hold the compass *device ids* of this board (ArduPilot AP_Compass
    /// "Compass device id with 1st order priority"), exactly like COMPASS_DEV_ID, but are restored from a snapshot.
    func testBUG_NT02_compassPriorityDeviceIdsAreNotRestorable() {
        for n in ["COMPASS_PRIO1_ID", "COMPASS_PRIO2_ID", "COMPASS_PRIO3_ID"] {
            XCTAssertFalse(ParamFile.isRestorable(n), "NT-02: \(n) is a board-specific device id")
        }
    }

    /// NT-06 (known bug, low): ArduPilot 4.7 names the 4th/5th IMU ids INS4_ACC_ID / INS4_GYR_ID / INS5_*; the
    /// `INS_` prefix rule misses them. ParameterStore.isRestorable still drops them through the metadata read-only flag,
    /// but only once the metadata has loaded (and not for firmware without bundled metadata).
    func testBUG_NT06_fourthAndFifthImuIdsAreNotRestorable() {
        for n in ["INS4_ACC_ID", "INS4_GYR_ID", "INS5_ACC_ID", "INS5_GYR_ID"] {
            XCTAssertFalse(ParamFile.isRestorable(n), "NT-06: \(n) is a board-specific IMU id")
        }
    }

    // MARK: ParamEntry (P-13)

    func testParamEntryIdentityIsTheName() {
        let a = ParamEntry(name: "ACRO_RP_RATE", value: 360, type: 9, index: 3)
        let b = ParamEntry(name: "ACRO_RP_RATE", value: .nan, type: 4, index: 99)
        XCTAssertEqual(a.id, b.id)
        XCTAssertNotEqual(a.id, ParamEntry(name: "ACRO_Y_RATE", value: 360, type: 9, index: 3).id)
        XCTAssertTrue(b.isInteger) // MAV_PARAM_TYPE 4 (UINT16) is an integer type
    }
}

/// Deterministic generator (lossy tests must be seeded, or they fail at random).
struct NewCodeSeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
