"""Builds App/Resources/MissionCommands.json (the Plan editor's command list) from the MAVLink XML definitions.

LIC-09 (2026-12-02): replaces tools/gen_mission_cmds.ps1, which read Mission Planner's mavcmd.xml (GPLv3).
Sources used here:
  - MAV_CMD entries (id, name, <param index= label= units=>) from message_definitions/v1.0/ardupilotmega.xml and
    everything it includes (common.xml, standard.xml, ...). The MAVLink project publishes these XML files under
    the MIT licence (https://mavlink.io/en/#license).
  - Which commands each vehicle offers: the lists below, written for this project as plain facts about which
    MAV_CMDs ArduPilot 4.7 Copter / Plane / Rover execute in AUTO missions.

Usage:
  python3 -I tools/gen_mission_cmds_xml.py [<message_definitions/v1.0 dir>] [<output json>]
Default input: testing/.sitl/ardupilot/modules/mavlink/message_definitions/v1.0 (ArduPilot's mavlink submodule).

Output (read by App/Vehicle/MissionStore.swift, MissionCommandInfo):
  {"copter": [{"id": 16, "name": "WAYPOINT", "p": [P1, P2, P3, P4, X, Y, Z labels; "" = unused]}, ...],
   "plane": [...], "rover": [...]}
Names drop the MAV_CMD_NAV_ / MAV_CMD_ prefix. Labels are "<label> (<units>)" from the XML.
Order: navigation commands by id, then conditions by id, then everything else by id.
"""
import json
import os
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
DEFAULT_XML = os.path.join(ROOT, "testing", ".sitl", "ardupilot", "modules", "mavlink", "message_definitions", "v1.0")
DEFAULT_OUT = os.path.join(ROOT, "App", "Resources", "MissionCommands.json")

# Mission commands every ArduPilot vehicle runs (navigation basics, jumps, servos/relays, camera and gimbal).
ALL_VEHICLES = [
    "NAV_WAYPOINT", "NAV_LOITER_UNLIM", "NAV_LOITER_TURNS", "NAV_LOITER_TIME", "NAV_RETURN_TO_LAUNCH", "NAV_DELAY",
    "NAV_SCRIPT_TIME",
    "CONDITION_DELAY", "CONDITION_DISTANCE",
    "DO_JUMP", "JUMP_TAG", "DO_JUMP_TAG", "DO_CHANGE_SPEED", "DO_SET_HOME", "DO_SET_RELAY", "DO_REPEAT_RELAY",
    "DO_SET_SERVO", "DO_REPEAT_SERVO", "DO_SET_ROI", "DO_SET_ROI_LOCATION", "DO_SET_ROI_NONE", "DO_DIGICAM_CONFIGURE",
    "DO_DIGICAM_CONTROL", "DO_MOUNT_CONTROL", "DO_SET_CAM_TRIGG_DIST", "DO_GRIPPER", "DO_SET_RESUME_REPEAT_DIST",
    "DO_SPRAYER", "DO_SEND_SCRIPT_MESSAGE", "DO_AUX_FUNCTION", "DO_GIMBAL_MANAGER_PITCHYAW",
    "IMAGE_START_CAPTURE", "IMAGE_STOP_CAPTURE", "SET_CAMERA_ZOOM", "SET_CAMERA_FOCUS", "SET_CAMERA_SOURCE",
    "VIDEO_START_CAPTURE", "VIDEO_STOP_CAPTURE",
]
# Vehicle-specific additions.
EXTRA = {
    "copter": ["NAV_TAKEOFF", "NAV_LAND", "NAV_SPLINE_WAYPOINT", "NAV_GUIDED_ENABLE", "NAV_PAYLOAD_PLACE",
               "NAV_ATTITUDE_TIME", "CONDITION_YAW", "DO_LAND_START", "DO_PARACHUTE", "DO_GUIDED_LIMITS",
               "DO_ENGINE_CONTROL", "DO_WINCH"],
    "plane": ["NAV_TAKEOFF", "NAV_LAND", "NAV_LOITER_TO_ALT", "NAV_VTOL_TAKEOFF", "NAV_VTOL_LAND", "NAV_PAYLOAD_PLACE",
              "NAV_ALTITUDE_WAIT", "NAV_CONTINUE_AND_CHANGE_ALT", "CONDITION_YAW", "DO_LAND_START", "DO_PARACHUTE",
              "DO_ENGINE_CONTROL", "DO_VTOL_TRANSITION", "DO_INVERTED_FLIGHT", "DO_FENCE_ENABLE", "DO_AUTOTUNE_ENABLE"],
    "rover": ["NAV_GUIDED_ENABLE", "NAV_SET_YAW_SPEED", "DO_GUIDED_LIMITS", "DO_SET_REVERSE"],
}


def read_mav_cmds(xml_dir, filename, seen=None):
    """MAV_CMD entries of `filename` and its <include>s: {short name: (id, {index: element})}."""
    seen = seen if seen is not None else set()
    if filename in seen:
        return {}
    seen.add(filename)
    tree = ET.parse(os.path.join(xml_dir, filename))
    out = {}
    for inc in tree.getroot().findall("include"):
        out.update(read_mav_cmds(xml_dir, inc.text.strip(), seen))
    for enum in tree.getroot().iter("enum"):
        if enum.get("name") != "MAV_CMD":
            continue
        for entry in enum.findall("entry"):
            name = entry.get("name", "")
            if not name.startswith("MAV_CMD_"):
                continue
            params = {int(p.get("index")): p for p in entry.findall("param") if (p.get("index") or "").isdigit()}
            out[name[len("MAV_CMD_"):]] = (int(entry.get("value")), params, entry.get("hasLocation") == "true")
    return out


def label(param, index):
    """Short field label for one <param>: label (units); '' when the param is unused (the editor hides it)."""
    if param is None or param.get("reserved") == "true":
        return ""
    text = " ".join((param.text or "").split())
    lab = (param.get("label") or "").strip()
    if not lab:
        if not text or text.lower().startswith("empty") or text.lower() == "reserved":
            return ""
        lab = f"Param {index}"  # used but unnamed in the XML
    units = (param.get("units") or "").strip()
    return f"{lab} ({units})" if units else lab


def build(xml_dir):
    cmds = read_mav_cmds(xml_dir, "ardupilotmega.xml")
    result = {}
    for vehicle in ("copter", "plane", "rover"):
        names = ALL_VEHICLES + EXTRA[vehicle]
        missing = [n for n in names if n not in cmds]
        if missing:
            raise SystemExit(f"{vehicle}: not in the MAVLink XML: {missing}")

        def order(n):
            group = 0 if n.startswith("NAV_") else 1 if n.startswith("CONDITION_") else 2
            return (group, cmds[n][0])

        items = []
        for n in sorted(set(names), key=order):
            cid, params, _ = cmds[n]
            short = n[len("NAV_"):] if n.startswith("NAV_") else n
            items.append({"id": cid, "name": short, "p": [label(params.get(i), i) for i in range(1, 8)]})
        result[vehicle] = items
    return result


def main():
    xml_dir = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_XML
    out = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUT
    result = build(xml_dir)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, separators=(",", ":"))
    for k, v in result.items():
        print(f"{k}: {len(v)} commands")


if __name__ == "__main__":
    main()
