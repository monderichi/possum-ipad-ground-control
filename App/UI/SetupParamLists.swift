// Parameter list pages of Setup and their tables. Clean-room implementation from docs/cleanroom/Screen-SetupView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct ParamList {
    let names: [String]
    let note: String

    private static let batteryFailsafe = [
        "BATT_FS_LOW_ACT", "BATT_LOW_VOLT", "BATT_LOW_MAH", "BATT_FS_CRT_ACT", "BATT_CRT_VOLT", "BATT_CRT_MAH",
    ]

    static func failsafe(_ family: SetupFamily) -> ParamList {
        let names: [String]
        switch family {
        case .plane:
            names = ["THR_FAILSAFE", "THR_FS_VALUE", "FS_SHORT_ACTN", "FS_SHORT_TIMEOUT", "FS_LONG_ACTN", "FS_LONG_TIMEOUT",
                     "FS_GCS_ENABL"] + batteryFailsafe + ["FS_EKF_THRESH"]
        case .rover:
            names = ["FS_ACTION", "FS_TIMEOUT", "FS_THR_ENABLE", "FS_THR_VALUE", "FS_GCS_ENABLE"] + batteryFailsafe
                + ["FS_CRASH_CHECK", "FS_EKF_ACTION", "FS_EKF_THRESH", "FS_OPTIONS"]
        default:
            names = ["FS_THR_ENABLE", "FS_THR_VALUE", "FS_GCS_ENABLE", "FS_GCS_TIMEOUT"] + batteryFailsafe
                + ["FS_EKF_ACTION", "FS_EKF_THRESH", "FS_CRASH_CHECK", "FS_VIBE_ENABLE", "FS_DR_ENABLE", "FS_OPTIONS"]
        }
        return ParamList(names: names, note: "The ground station failsafe reacts to the loss of this iPad's heartbeat. Short gaps "
                            + "are normal over ExpressLRS, so its timeout should be several seconds.")
    }

    static func tuning(_ family: SetupFamily) -> ParamList {
        let names: [String]
        switch family {
        case .plane:
            names = ["RLL_RATE_P", "RLL_RATE_I", "RLL_RATE_D", "PTCH_RATE_P", "PTCH_RATE_I", "PTCH_RATE_D",
                     "RLL2SRV_TCONST", "PTCH2SRV_TCONST", "AIRSPEED_CRUISE", "TRIM_ARSPD_CM", "AIRSPEED_MIN", "AIRSPEED_MAX",
                     "ARSPD_FBW_MIN", "ARSPD_FBW_MAX", "TRIM_THROTTLE", "THR_MIN", "THR_MAX", "ROLL_LIMIT_DEG",
                     "PTCH_LIM_MAX_DEG", "LIM_ROLL_CD", "LIM_PITCH_MAX", "TECS_CLMB_MAX", "TECS_SINK_MAX", "TECS_SPDWEIGHT",
                     "TECS_TIME_CONST", "NAVL1_PERIOD"]
        case .rover:
            names = ["ATC_STR_RAT_P", "ATC_STR_RAT_I", "ATC_STR_RAT_D", "ATC_STR_RAT_FF", "ATC_STR_RAT_MAX",
                     "ATC_STR_ANG_P", "ATC_STR_ACC_MAX", "ATC_SPEED_P", "ATC_SPEED_I", "ATC_SPEED_D", "ATC_ACCEL_MAX",
                     "ATC_DECEL_MAX", "ATC_TURN_MAX_G", "TURN_RADIUS", "CRUISE_SPEED", "CRUISE_THROTTLE", "WP_SPEED",
                     "WP_RADIUS", "MOT_THR_MIN", "MOT_THR_MAX", "MOT_SLEWRATE", "PILOT_STEER_TYPE", "NAVL1_PERIOD"]
        default:
            names = CopterParamNames.tuning
        }
        return ParamList(names: names, note: "Save the parameters first. Make one small change at a time and test it.")
    }

    static let rangefinder = ParamList(
        names: ["RNGFND1_TYPE", "RNGFND1_ORIENT", "RNGFND1_MIN", "RNGFND1_MAX", "RNGFND1_GNDCLR", "RNGFND1_MIN_CM",
                "RNGFND1_MAX_CM", "RNGFND1_GNDCLEAR", "RNGFND1_SCALING", "RNGFND1_OFFSET", "RNGFND1_PIN"],
        note: "Reboot after changing the type.")

    static let airspeed = ParamList(
        names: ["ARSPD_TYPE", "ARSPD_USE", "ARSPD_PIN", "ARSPD_RATIO", "ARSPD_OFFSET", "ARSPD_AUTOCAL", "ARSPD_BUS"],
        note: "Only for firmware with airspeed support. Reboot after changing the type.")

    static let opticalFlow = ParamList(
        names: ["FLOW_TYPE", "FLOW_ORIENT_YAW", "FLOW_FXSCALER", "FLOW_FYSCALER", "FLOW_POS_X", "FLOW_POS_Y", "FLOW_POS_Z"],
        note: "Reboot after enabling. Positions are in metres from the flight controller.")

    static let gps = ParamList(
        names: ["GPS1_TYPE", "GPS2_TYPE", "GPS1_GNSS_MODE", "GPS2_GNSS_MODE", "GPS_TYPE", "GPS_TYPE2", "GPS_GNSS_MODE",
                "GPS_GNSS_MODE2", "GPS_AUTO_CONFIG", "GPS_RATE_MS", "GPS_RATE_MS2", "GPS_AUTO_SWITCH", "GPS_PRIMARY"],
        note: "Reboot after changing the type. The names depend on the firmware version.")

    static let compassConfig = ParamList(
        names: ["COMPASS_ENABLE", "COMPASS_USE", "COMPASS_USE2", "COMPASS_USE3", "COMPASS_ORIENT", "COMPASS_ORIENT2",
                "COMPASS_EXTERNAL", "COMPASS_AUTODEC", "COMPASS_DEC", "COMPASS_LEARN"],
        note: "Calibrate on the Compass page. Reboot after changing use or orientation. COMPASS_DEC is in radians.")

    static let serial = ParamList(
        names: (0...8).flatMap { ["SERIAL\($0)_PROTOCOL", "SERIAL\($0)_BAUD"] },
        note: "Warning: changing the port that this link uses (for example SERIAL6 for ExpressLRS) can cut the connection. "
            + "Changes need a reboot.")
}

struct ParamListPage: View {
    let list: ParamList
    @EnvironmentObject private var params: ParameterStore

    var body: some View {
        SetupForm {
            Section {
                if params.params.isEmpty {
                    Text("Waiting for parameters…").foregroundColor(.secondary)
                } else if !list.names.contains(where: { params.params[$0] != nil }) {
                    Text("This vehicle reports none of the parameters of this page.").foregroundColor(.secondary)
                } else {
                    ForEach(list.names, id: \.self) { ParamAutoRow(name: $0) }
                }
            }
            Section { Text(verbatim: list.note).font(.footnote).foregroundColor(.secondary) }
            SetupDocsFooter()
        }
    }
}
