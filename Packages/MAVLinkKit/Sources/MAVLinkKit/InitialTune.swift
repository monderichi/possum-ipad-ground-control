// First copter settings from ArduPilot's public tuning guide. Clean-room implementation from
// docs/cleanroom/Screen-InitialTune.md; see docs/CLEANROOM_LOG.md.
//
// Sources, all read 2026-12-27:
//   [tune]     https://ardupilot.org/copter/docs/setting-up-for-tuning.html
//   [autotune] https://ardupilot.org/copter/docs/autotune.html
//   [ref]      https://ardupilot.org/copter/docs/parameters.html and the ranges in
//              https://autotest.ardupilot.org/Parameters/ArduCopter/apm.pdef.json
//
// The pages give values for 5, 10, 20 and 30 inch; sizes between them are interpolated here, which is our own choice.
//
// Left out because nothing usable is published: ATC_RAT_YAW_FLTD and ACRO_YAW_P (no value), ATC_RAT_YAW_FLTE (the
// published start value 2 is below the reference range of 5...50), BATT_ARM_VOLT / BATT_LOW_VOLT / BATT_CRT_VOLT (no
// voltage per cell for any chemistry), and every voltage for high-voltage LiPo and Li-ion.

import Foundation

public enum InitialTune {
    public enum Chemistry: String, CaseIterable, Sendable {
        case lipo = "LiPo"
        case lipoHV = "LiPoHV"
        case liIon = "LiIon"
    }

    public static let parameterOrder: [String] = [
        "INS_GYRO_FILTER", "INS_ACCEL_FILTER",
        "ATC_RAT_RLL_FLTD", "ATC_RAT_PIT_FLTD", "ATC_RAT_RLL_FLTT", "ATC_RAT_PIT_FLTT", "ATC_RAT_YAW_FLTT",
        "ATC_ACCEL_R_MAX", "ATC_ACCEL_P_MAX", "ATC_ACCEL_Y_MAX",
        "MOT_THST_EXPO", "MOT_BAT_VOLT_MAX", "MOT_BAT_VOLT_MIN",
    ]

    /// Values published for some propeller sizes, in inches and ascending.
    private struct Table {
        let points: [(inches: Double, value: Double)]
        /// True only where the page says the last value also holds for larger propellers.
        let holdsAbove: Bool

        /// Straight line between neighbouring published points; nil outside the published sizes.
        func value(at inches: Double) -> Double? {
            guard inches.isFinite, let first = points.first, let last = points.last, inches >= first.inches else { return nil }
            if inches >= last.inches { return inches == last.inches || holdsAbove ? last.value : nil }
            for (a, b) in zip(points, points.dropFirst()) where inches <= b.inches {
                if inches == b.inches { return b.value }
                return a.value + (b.value - a.value) * (inches - a.inches) / (b.inches - a.inches)
            }
            return nil
        }
    }

    // [tune]: "20 inch props (or larger)" for the gyro filter and the thrust expo.
    private static let gyroFilter = Table(points: [(5, 80), (10, 40), (20, 20)], holdsAbove: true)
    private static let thrustExpo = Table(points: [(5, 0.55), (10, 0.65), (20, 0.75)], holdsAbove: true)
    // [tune], in deg/s/s (the 4.7 parameters ATC_ACC_*_MAX). No statement about smaller or larger propellers.
    private static let accelRollPitch = Table(points: [(10, 1100), (20, 500), (30, 200)], holdsAbove: false)
    private static let accelYaw = Table(points: [(10, 200), (20, 100), (30, 90)], holdsAbove: false)

    // [tune]: 10 Hz, for every size.
    private static let accelFilter = 10.0
    // [autotune]: from 13 inch on, the roll and pitch D and target filters are 10 Hz. [tune] says gyro filter / 2, which
    // is higher between 13 and 20 inch; the lower (more cautious) value is taken.
    private static let largePropInches = 13.0
    private static let largePropRateFilter = 10.0

    // [tune] and [ref]: 4.2 V and 3.3 V per cell, standard LiPo only. In tenths of a volt so that products are exact.
    private static let lipoMaxDecivolts = 42
    private static let lipoMinDecivolts = 33
    // [ref]: ranges of MOT_BAT_VOLT_MAX and MOT_BAT_VOLT_MIN.
    private static let maxVoltRange = 6.0...53.0
    private static let minVoltRange = 6.0...42.0

    /// Names and units as in ArduCopter up to 4.6. A parameter without a published value is missing.
    public static func parameters(propInches: Double, cells: Int, chemistry: Chemistry) -> [String: Double] {
        var out: [String: Double] = ["INS_ACCEL_FILTER": accelFilter]
        let inches = propInches > 0 ? propInches : .nan // the tables reject NaN and infinity

        if let raw = gyroFilter.value(at: inches) {
            let gyro = clamp(raw.rounded(.down), 0...256) // rounded down: less noise through
            out["INS_GYRO_FILTER"] = gyro
            // [tune]: gyro filter / 2. Ranges [ref]: FLTD 0...50, FLTT 5...50.
            let half = clamp((gyro / 2).rounded(.down), 5...50)
            out["ATC_RAT_YAW_FLTT"] = half
            let rollPitch = inches >= largePropInches ? min(half, largePropRateFilter) : half
            for name in ["ATC_RAT_RLL_FLTD", "ATC_RAT_PIT_FLTD", "ATC_RAT_RLL_FLTT", "ATC_RAT_PIT_FLTT"] {
                out[name] = rollPitch
            }
        }
        if let expo = thrustExpo.value(at: inches) {
            out["MOT_THST_EXPO"] = clamp((expo * 100).rounded() / 100, -1...1)
        }
        // [ref]: 0...1800 deg/s/s for roll and pitch, 0...720 for yaw, step 10. Given here in cdeg/s/s.
        if let v = accelRollPitch.value(at: inches) {
            let centi = clamp(floorToTen(v), 0...1800) * RenamedCopterParam.oldPerNew
            out["ATC_ACCEL_R_MAX"] = centi
            out["ATC_ACCEL_P_MAX"] = centi
        }
        if let v = accelYaw.value(at: inches) {
            out["ATC_ACCEL_Y_MAX"] = clamp(floorToTen(v), 0...720) * RenamedCopterParam.oldPerNew
        }
        // The count is checked before multiplying, so that a huge Int cannot overflow.
        if chemistry == .lipo, cells >= 1, cells <= 100 {
            let high = Double(cells * lipoMaxDecivolts) / 10
            let low = Double(cells * lipoMinDecivolts) / 10
            // Clamping would falsify a per-cell value, so very small and very large packs get neither.
            if maxVoltRange.contains(high), minVoltRange.contains(low) {
                out["MOT_BAT_VOLT_MAX"] = high
                out["MOT_BAT_VOLT_MIN"] = low
            }
        }
        return out
    }

    /// The same values in display order, with the names and units the vehicle reports (4.7 renamed the accel limits).
    public static func suggestions(propInches: Double, cells: Int, chemistry: Chemistry,
                                   has: (String) -> Bool) -> [(name: String, value: Double)] {
        let values = parameters(propInches: propInches, cells: cells, chemistry: chemistry)
        var out: [(name: String, value: Double)] = []
        for name in parameterOrder {
            guard let value = values[name] else { continue }
            if let reported = CopterParamNames.reported(name, has) {
                // `value` is in the pre-4.7 unit; `scale` is the reported unit per SI unit.
                out.append((reported.name, value / RenamedCopterParam.oldPerNew * reported.scale))
            } else {
                out.append((name, value))
            }
        }
        return out
    }

    private static func floorToTen(_ v: Double) -> Double { (v / 10).rounded(.down) * 10 }

    private static func clamp(_ v: Double, _ range: ClosedRange<Double>) -> Double {
        min(max(v, range.lowerBound), range.upperBound)
    }
}
