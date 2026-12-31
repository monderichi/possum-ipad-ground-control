// ArduCopter 4.7 renamed several parameters and moved them from centi-units to SI units. The facts below (names, units and
// the factor 0.01) were checked against an ArduCopter 4.7.3 parameter list. Own code, no parameter descriptions (LIC-03).

import Foundation

/// A Copter parameter that has one name and unit up to 4.6 and another from 4.7 on.
public struct RenamedCopterParam: Equatable, Sendable {
    public let old: String
    public let oldUnit: String
    public let new: String
    public let newUnit: String
    /// All of them are centi-units before 4.7: new value = old value / 100.
    public static let oldPerNew = 100.0
}

/// The name, unit and scale of a renamed parameter as the connected vehicle reports it.
public struct ReportedCopterParam: Equatable, Sendable {
    public let name: String
    public let unit: String
    /// Vehicle value = value in deg, m or m/s × scale.
    public let scale: Double
}

public enum CopterParamNames {
    public static let renamed: [RenamedCopterParam] = [
        .init(old: "ATC_ACCEL_R_MAX", oldUnit: "cdeg/s/s", new: "ATC_ACC_R_MAX", newUnit: "deg/s/s"),
        .init(old: "ATC_ACCEL_P_MAX", oldUnit: "cdeg/s/s", new: "ATC_ACC_P_MAX", newUnit: "deg/s/s"),
        .init(old: "ATC_ACCEL_Y_MAX", oldUnit: "cdeg/s/s", new: "ATC_ACC_Y_MAX", newUnit: "deg/s/s"),
        .init(old: "ANGLE_MAX", oldUnit: "cdeg", new: "ATC_ANGLE_MAX", newUnit: "deg"),
        .init(old: "PILOT_SPEED_UP", oldUnit: "cm/s", new: "PILOT_SPD_UP", newUnit: "m/s"),
        .init(old: "PILOT_SPEED_DN", oldUnit: "cm/s", new: "PILOT_SPD_DN", newUnit: "m/s"),
        .init(old: "WPNAV_SPEED", oldUnit: "cm/s", new: "WP_SPD", newUnit: "m/s"),
        .init(old: "WPNAV_SPEED_UP", oldUnit: "cm/s", new: "WP_SPD_UP", newUnit: "m/s"),
        .init(old: "WPNAV_SPEED_DN", oldUnit: "cm/s", new: "WP_SPD_DN", newUnit: "m/s"),
        .init(old: "WPNAV_RADIUS", oldUnit: "cm", new: "WP_RADIUS_M", newUnit: "m"),
        .init(old: "LOIT_SPEED", oldUnit: "cm/s", new: "LOIT_SPEED_MS", newUnit: "m/s"),
        .init(old: "RTL_ALT", oldUnit: "cm", new: "RTL_ALT_M", newUnit: "m"),
        .init(old: "RTL_SPEED", oldUnit: "cm/s", new: "RTL_SPEED_MS", newUnit: "m/s"),
        .init(old: "LAND_SPEED", oldUnit: "cm/s", new: "LAND_SPD_MS", newUnit: "m/s"),
    ]

    /// The variant of the parameter called `old` before 4.7 that the vehicle has (the 4.7 name wins), or nil if it has neither.
    public static func reported(_ old: String, _ has: (String) -> Bool) -> ReportedCopterParam? {
        guard let r = renamed.first(where: { $0.old == old }) else { return nil }
        if has(r.new) { return ReportedCopterParam(name: r.new, unit: r.newUnit, scale: 1) }
        if has(r.old) { return ReportedCopterParam(name: r.old, unit: r.oldUnit, scale: RenamedCopterParam.oldPerNew) }
        return nil
    }

    /// Unit of a renamed parameter, for when the parameter documentation is not downloaded. 500 is a normal WPNAV_SPEED
    /// (cm/s) but not a WP_SPD (m/s), so the unit must always be on screen.
    public static func unit(of name: String) -> String? {
        for r in renamed {
            if r.new == name { return r.newUnit }
            if r.old == name { return r.oldUnit }
        }
        return nil
    }

    /// Names of the Copter Tuning page. Both variants are listed; a page shows only the ones the vehicle reports.
    public static let tuning: [String] = [
        "ATC_RAT_RLL_P", "ATC_RAT_RLL_I", "ATC_RAT_RLL_D", "ATC_RAT_PIT_P", "ATC_RAT_PIT_I", "ATC_RAT_PIT_D",
        "ATC_RAT_YAW_P", "ATC_RAT_YAW_I", "ATC_RAT_YAW_D", "ATC_ANG_RLL_P", "ATC_ANG_PIT_P", "ATC_ANG_YAW_P",
        "ATC_INPUT_TC", "ATC_ACCEL_R_MAX", "ATC_ACC_R_MAX", "ATC_ACCEL_P_MAX", "ATC_ACC_P_MAX",
        "ATC_ACCEL_Y_MAX", "ATC_ACC_Y_MAX",
        "INS_GYRO_FILTER", "INS_ACCEL_FILTER", "MOT_THST_HOVER", "MOT_THST_EXPO", "MOT_SPIN_ARM", "MOT_SPIN_MIN",
        // PSC_NE_* / PSC_D_* are the 4.7+ names of PSC_VELXY/POSXY/ACCZ.
        "PSC_ACCZ_P", "PSC_ACCZ_I", "PSC_D_ACC_P", "PSC_D_ACC_I", "PSC_VELXY_P", "PSC_NE_VEL_P",
        "PSC_POSXY_P", "PSC_NE_POS_P", "ANGLE_MAX", "ATC_ANGLE_MAX",
        "PILOT_SPEED_UP", "PILOT_SPD_UP", "PILOT_SPEED_DN", "PILOT_SPD_DN",
        "WPNAV_SPEED", "WP_SPD", "WPNAV_SPEED_UP", "WP_SPD_UP", "WPNAV_SPEED_DN", "WP_SPD_DN",
        "WPNAV_RADIUS", "WP_RADIUS_M", "LOIT_SPEED", "LOIT_SPEED_MS", "RTL_ALT", "RTL_ALT_M", "RTL_SPEED", "RTL_SPEED_MS",
        "LAND_SPEED", "LAND_SPD_MS", "AUTOTUNE_AXES", "AUTOTUNE_AGGR",
    ]
}
