import XCTest
@testable import MAVLinkKit

/// Review findings P-05, P-06, P-07, P-09, P-13.
final class ProdFixesTests: XCTestCase {
    func testRateCurveExpo() {
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 0.3), 0.41176, accuracy: 0.0001)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: -0.5), 0.6, accuracy: 0.0001)
        XCTAssertEqual(RateCurve.inputExpo(1, expo: 0.3), 1, accuracy: 1e-9)
        XCTAssertEqual(RateCurve.inputExpo(-1, expo: 0.3), -1, accuracy: 1e-9)
        XCTAssertEqual(RateCurve.inputExpo(0, expo: 0.3), 0, accuracy: 1e-9)
        XCTAssertEqual(RateCurve.inputExpo(0.5, expo: 0.95), 0.5, accuracy: 1e-9) // linear
        XCTAssertEqual(RateCurve.rate(0.5, maxRate: 360, expo: 0.3), 148.2, accuracy: 0.1)
    }

    func testRestorableFilter() {
        for n in ["SYSID_THISMAV", "FORMAT_VERSION", "STAT_RUNTIME", "COMPASS_DEV_ID", "COMPASS_DEV_ID2",
                  "INS_ACC_ID", "INS_GYR2_ID", "BARO1_DEVID"] {
            XCTAssertFalse(ParamFile.isRestorable(n), n)
        }
        for n in ["ATC_RAT_RLL_P", "FRAME_CLASS", "INS_GYRO_FILTER", "SERIAL1_BAUD"] {
            XCTAssertTrue(ParamFile.isRestorable(n), n)
        }
    }

    func testMetaRoundTripAndStillParses() {
        let text = ParamFile.format(["A": 1, "B": 2.5], note: "n", meta: ["fw": "ArduCopter", "sysid": "1", "frame_class": "1"])
        let m = ParamFile.parseMeta(text)
        XCTAssertEqual(m["fw"], "ArduCopter"); XCTAssertEqual(m["sysid"], "1"); XCTAssertEqual(m["frame_class"], "1")
        XCTAssertEqual(ParamFile.parse(text), ["A": 1, "B": 2.5]) // the comment line is ignored
        XCTAssertTrue(ParamFile.parseMeta("A,1\n").isEmpty)
    }

    func testFiniteConversions() {
        XCTAssertNil(finiteInt(nil)); XCTAssertNil(finiteInt(.nan)); XCTAssertNil(finiteInt(.infinity))
        XCTAssertNil(finiteInt(1e20)); XCTAssertEqual(finiteInt(4.0), 4); XCTAssertEqual(finiteInt(-3), -3)
        XCTAssertNil(finiteUInt32(.nan)); XCTAssertNil(finiteUInt32(.infinity)); XCTAssertNil(finiteUInt32(-1))
        XCTAssertNil(finiteUInt32(5e9)); XCTAssertEqual(finiteUInt32(15), 15)
    }

    func testParamEntryIdentifiable() {
        XCTAssertEqual(ParamEntry(name: "X", value: 1, type: 9, index: 0).id, "X")
    }
}
