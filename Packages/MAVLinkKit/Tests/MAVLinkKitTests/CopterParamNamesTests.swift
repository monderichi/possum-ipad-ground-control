import XCTest
@testable import MAVLinkKit

final class CopterParamNamesTests: XCTestCase {
    func testLeanAngleOn47IsDegrees() {
        let r = CopterParamNames.reported("ANGLE_MAX") { $0 == "ATC_ANGLE_MAX" }
        XCTAssertEqual(r, ReportedCopterParam(name: "ATC_ANGLE_MAX", unit: "deg", scale: 1))
    }

    func testLeanAngleBefore47IsCentidegrees() {
        let r = CopterParamNames.reported("ANGLE_MAX") { $0 == "ANGLE_MAX" }
        XCTAssertEqual(r, ReportedCopterParam(name: "ANGLE_MAX", unit: "cdeg", scale: 100))
    }

    func testNeitherNameIsNil() {
        XCTAssertNil(CopterParamNames.reported("ANGLE_MAX") { _ in false })
        XCTAssertNil(CopterParamNames.reported("NOT_RENAMED") { _ in true })
    }

    func testTuningPageListsBothVariantsOnce() {
        XCTAssertEqual(Set(CopterParamNames.tuning).count, CopterParamNames.tuning.count)
        for r in CopterParamNames.renamed {
            XCTAssertTrue(CopterParamNames.tuning.contains(r.old), r.old)
            XCTAssertTrue(CopterParamNames.tuning.contains(r.new), r.new)
            XCTAssertLessThanOrEqual(r.new.count, 16, r.new)
        }
    }

    func testSystemIDUnderEitherName() {
        XCTAssertEqual(ParamFile.systemID { $0 == "MAV_SYSID" ? 7 : nil }, 7)
        XCTAssertEqual(ParamFile.systemID { $0 == "SYSID_THISMAV" ? 3 : nil }, 3)
        XCTAssertNil(ParamFile.systemID { _ in nil })
    }

    func testUnits() {
        XCTAssertEqual(CopterParamNames.unit(of: "WPNAV_SPEED"), "cm/s")
        XCTAssertEqual(CopterParamNames.unit(of: "WP_SPD"), "m/s")
        XCTAssertNil(CopterParamNames.unit(of: "ATC_RAT_RLL_P"))
    }
}
