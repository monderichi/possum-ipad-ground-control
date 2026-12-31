// Tests of InitialTune against the values published on ardupilot.org (read 2026-12-27) and the safety rules of
// docs/cleanroom/Screen-InitialTune.md.
//   [tune]     https://ardupilot.org/copter/docs/setting-up-for-tuning.html
//   [autotune] https://ardupilot.org/copter/docs/autotune.html
//   [ref]      https://autotest.ardupilot.org/Parameters/ArduCopter/apm.pdef.json

import XCTest
import MAVLinkKit

final class InitialTuneTests: XCTestCase {
    private typealias Chemistry = InitialTune.Chemistry

    /// Picker choices of the Build tab.
    private let sizes = Array(stride(from: 3.0, through: 30.0, by: 0.5))
    private let cellCounts = Array(1...14)

    /// [ref] ranges in the units up to 4.6 (accel limits in cdeg/s/s).
    private let ranges: [String: ClosedRange<Double>] = [
        "INS_GYRO_FILTER": 0...256, "INS_ACCEL_FILTER": 0...256,
        "ATC_RAT_RLL_FLTD": 0...50, "ATC_RAT_PIT_FLTD": 0...50,
        "ATC_RAT_RLL_FLTT": 5...50, "ATC_RAT_PIT_FLTT": 5...50, "ATC_RAT_YAW_FLTT": 5...50,
        "ATC_ACCEL_R_MAX": 0...180_000, "ATC_ACCEL_P_MAX": 0...180_000, "ATC_ACCEL_Y_MAX": 0...72_000,
        "MOT_THST_EXPO": -1...1, "MOT_BAT_VOLT_MAX": 6...53, "MOT_BAT_VOLT_MIN": 6...42,
    ]

    private func values(_ inches: Double, _ cells: Int = 4, _ chemistry: InitialTune.Chemistry = .lipo) -> [String: Double] {
        InitialTune.parameters(propInches: inches, cells: cells, chemistry: chemistry)
    }

    // [tune]: gyro 80 / 40 / 20 Hz and expo 0.55 / 0.65 / 0.75 at 5 / 10 / 20 inch; accel filter 10 Hz.
    func testPublishedFilterAndExpoPoints() {
        for (inches, gyro, expo) in [(5.0, 80.0, 0.55), (10.0, 40.0, 0.65), (20.0, 20.0, 0.75)] {
            let p = values(inches)
            XCTAssertEqual(p["INS_GYRO_FILTER"], gyro)
            XCTAssertEqual(p["MOT_THST_EXPO"], expo)
            XCTAssertEqual(p["INS_ACCEL_FILTER"], 10)
            XCTAssertEqual(p["ATC_RAT_YAW_FLTT"], gyro / 2)
        }
    }

    // [tune]: 1100 / 500 / 200 (roll, pitch) and 200 / 100 / 90 (yaw) deg/s/s at 10 / 20 / 30 inch.
    func testPublishedAccelPoints() {
        for (inches, rp, yaw) in [(10.0, 1100.0, 200.0), (20.0, 500.0, 100.0), (30.0, 200.0, 90.0)] {
            let p = values(inches)
            XCTAssertEqual(p["ATC_ACCEL_R_MAX"], rp * 100)
            XCTAssertEqual(p["ATC_ACCEL_P_MAX"], rp * 100)
            XCTAssertEqual(p["ATC_ACCEL_Y_MAX"], yaw * 100)
        }
    }

    // [tune]: rate filters = gyro / 2. [autotune]: 10 Hz for roll and pitch from 13 inch on.
    func testRateFilters() {
        for name in ["ATC_RAT_RLL_FLTD", "ATC_RAT_PIT_FLTD", "ATC_RAT_RLL_FLTT", "ATC_RAT_PIT_FLTT"] {
            XCTAssertEqual(values(5)[name], 40)
            XCTAssertEqual(values(10)[name], 20)
            XCTAssertEqual(values(13)[name], 10)
            XCTAssertEqual(values(20)[name], 10)
        }
    }

    func testBetweenPointsLiesBetween() {
        let p = values(15)
        XCTAssertTrue((20...40).contains(p["INS_GYRO_FILTER"] ?? -1))
        XCTAssertTrue((0.65...0.75).contains(p["MOT_THST_EXPO"] ?? -1))
        XCTAssertTrue((50_000...110_000).contains(p["ATC_ACCEL_R_MAX"] ?? -1))
        XCTAssertTrue((10_000...20_000).contains(p["ATC_ACCEL_Y_MAX"] ?? -1))
    }

    func testOutsidePublishedSizes() {
        // Nothing is published below 5 inch.
        XCTAssertEqual(Set(values(3).keys), ["INS_ACCEL_FILTER", "MOT_BAT_VOLT_MAX", "MOT_BAT_VOLT_MIN"])
        XCTAssertNil(values(4.5)["INS_GYRO_FILTER"])
        // Accel limits are published from 10 to 30 inch only.
        XCTAssertNil(values(9.5)["ATC_ACCEL_R_MAX"])
        XCTAssertNil(values(9.5)["ATC_ACCEL_Y_MAX"])
        XCTAssertNil(values(30.5)["ATC_ACCEL_R_MAX"])
        // "20 inch props (or larger)".
        XCTAssertEqual(values(40)["INS_GYRO_FILTER"], 20)
        XCTAssertEqual(values(40)["MOT_THST_EXPO"], 0.75)
    }

    // [tune]: 4.2 V and 3.3 V per cell for standard LiPo.
    func testLiPoVoltages() {
        for cells in 2...12 {
            let p = values(10, cells)
            XCTAssertEqual(p["MOT_BAT_VOLT_MAX"] ?? -1, 4.2 * Double(cells), accuracy: 0.001)
            XCTAssertEqual(p["MOT_BAT_VOLT_MIN"] ?? -1, 3.3 * Double(cells), accuracy: 0.001)
        }
        // Outside the [ref] range both are left out rather than clamped.
        for cells in [1, 13, 14] {
            XCTAssertNil(values(10, cells)["MOT_BAT_VOLT_MAX"])
            XCTAssertNil(values(10, cells)["MOT_BAT_VOLT_MIN"])
        }
    }

    func testNothingUnpublishedIsSuggested() {
        for chemistry in Chemistry.allCases {
            let p = values(10, 4, chemistry)
            for name in ["BATT_ARM_VOLT", "BATT_LOW_VOLT", "BATT_CRT_VOLT", "ATC_RAT_YAW_FLTE", "ATC_RAT_YAW_FLTD",
                         "ACRO_YAW_P"] {
                XCTAssertNil(p[name])
            }
        }
        for chemistry in [Chemistry.lipoHV, Chemistry.liIon] {
            XCTAssertNil(values(10, 4, chemistry)["MOT_BAT_VOLT_MAX"])
            XCTAssertNil(values(10, 4, chemistry)["MOT_BAT_VOLT_MIN"])
        }
    }

    func testEveryPickerChoiceFiniteInRangeAndOrdered() {
        for chemistry in Chemistry.allCases {
            for cells in cellCounts {
                for inches in sizes {
                    let p = values(inches, cells, chemistry)
                    for (name, value) in p {
                        XCTAssertTrue(InitialTune.parameterOrder.contains(name), name)
                        XCTAssertTrue(value.isFinite && (ranges[name]?.contains(value) ?? false), "\(name) \(value) at \(inches)")
                    }
                    XCTAssertEqual(p["ATC_ACCEL_R_MAX"], p["ATC_ACCEL_P_MAX"])
                    XCTAssertEqual(p["ATC_RAT_RLL_FLTD"], p["ATC_RAT_PIT_FLTD"])
                    XCTAssertEqual(p["ATC_RAT_RLL_FLTT"], p["ATC_RAT_PIT_FLTT"])
                    XCTAssertEqual(p["MOT_BAT_VOLT_MAX"] == nil, p["MOT_BAT_VOLT_MIN"] == nil)
                    if let high = p["MOT_BAT_VOLT_MAX"], let low = p["MOT_BAT_VOLT_MIN"] { XCTAssertTrue(high > low) }
                }
            }
        }
    }

    func testLargerPropellerNeverRaisesLimits() {
        let names = ["INS_GYRO_FILTER", "ATC_RAT_RLL_FLTD", "ATC_RAT_RLL_FLTT", "ATC_RAT_YAW_FLTT",
                     "ATC_ACCEL_R_MAX", "ATC_ACCEL_Y_MAX"]
        for name in names {
            var last = Double.greatestFiniteMagnitude
            for inches in stride(from: 3.0, through: 40.0, by: 0.1) {
                guard let v = values(inches)[name] else { continue }
                XCTAssertTrue(v <= last, "\(name) rises at \(inches)")
                last = v
            }
        }
    }

    func testVoltagesRiseWithCells() {
        for cells in 3...12 {
            for name in ["MOT_BAT_VOLT_MAX", "MOT_BAT_VOLT_MIN"] {
                XCTAssertTrue((values(10, cells)[name] ?? 0) > (values(10, cells - 1)[name] ?? .infinity))
            }
        }
    }

    func testOddInput() {
        for inches in [Double.nan, .infinity, -.infinity, 0, -5] {
            XCTAssertEqual(Set(values(inches, 0).keys), ["INS_ACCEL_FILTER"])
        }
        for cells in [0, -1, Int.min, Int.max] {
            XCTAssertNil(values(10, cells)["MOT_BAT_VOLT_MAX"])
        }
        for inches in [1e-300, 1e300, Double.greatestFiniteMagnitude] {
            for (name, value) in values(inches, Int.max) {
                XCTAssertTrue(value.isFinite && (ranges[name]?.contains(value) ?? false), name)
            }
        }
    }

    func testSuggestionsBefore47KeepNamesOrderAndValues() {
        let p = values(10)
        for has: (String) -> Bool in [{ _ in false }, { $0.hasPrefix("ATC_ACCEL_") }] {
            let s = InitialTune.suggestions(propInches: 10, cells: 4, chemistry: .lipo, has: has)
            XCTAssertEqual(s.map { $0.name }, InitialTune.parameterOrder.filter { p[$0] != nil })
            for row in s { XCTAssertEqual(row.value, p[row.name]) }
        }
    }

    // ArduCopter 4.7: deg/s/s, a factor of 100 smaller. The 4.7 name wins when both are reported.
    func testSuggestionsOn47UseNewNamesInDegrees() {
        for both in [false, true] {
            let s = InitialTune.suggestions(propInches: 10, cells: 4, chemistry: .lipo) {
                $0.hasPrefix("ATC_ACC_") || (both && $0.hasPrefix("ATC_ACCEL_"))
            }
            let byName = Dictionary(uniqueKeysWithValues: s.map { ($0.name, $0.value) })
            XCTAssertEqual(byName["ATC_ACC_R_MAX"], 1100)
            XCTAssertEqual(byName["ATC_ACC_P_MAX"], 1100)
            XCTAssertEqual(byName["ATC_ACC_Y_MAX"], 200)
            XCTAssertNil(byName["ATC_ACCEL_R_MAX"])
            XCTAssertNil(byName["ATC_ACCEL_P_MAX"])
            XCTAssertNil(byName["ATC_ACCEL_Y_MAX"])
        }
    }
}
