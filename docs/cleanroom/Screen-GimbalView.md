# B-7 Tools: App/UI/GimbalView.swift

The camera and gimbal card inside the *Actions* page. The old file cited Mission Planner; this spec replaces it.

## 1. Interface
`struct GimbalView: View { init() }`. Only user: `ActionsView`. Environment: `VehicleModel`, `CommandCenter`.

## 2. Purpose and content
Point the mount in pitch and yaw, centre it, point it straight down, take a photo, start and stop video. A short hint says when angles are sent and that a long press on the map can point the camera at a place.

## 3. Behaviour
Ready = `commands.isAttached` and `vehicle.heartbeatAlive`. When not ready nothing is sent and all buttons are disabled; a slider may move, but sends nothing.
Demo and replay: `CommandCenter` refuses with its text (FA-02); never send around it. All commands are tracked `commands.command(…)`; no confirmation.

| Action | Command |
|---|---|
| Angles | MAV_CMD_DO_MOUNT_CONTROL (205): p1 = pitch in degrees, p2 = roll 0, p3 = yaw in degrees, p4 to p6 = 0, p7 = 2 (MAV_MOUNT_MODE_MAVLINK_TARGETING) |
| Centre | 205 with pitch 0 and yaw 0; the controls follow |
| Straight down | 205 with pitch -90 and the yaw that is set; the pitch control follows |
| Photo | MAV_CMD_DO_DIGICAM_CONTROL (203): p5 = 1 (shoot), all others 0 |
| Start video | MAV_CMD_VIDEO_START_CAPTURE (2500): p1 = 0 (all streams), p2 = 0 (no status messages) |
| Stop video | MAV_CMD_VIDEO_STOP_CAPTURE (2501): p1 = 0 |

- Pitch -90 to +30 degrees, yaw -180 to +180 degrees, steps of 1 degree, both start at 0. Degrees, not centidegrees.
- Angles go out **once, when the pilot releases the control**, not while dragging: each command waits for its answer, and a stream of them would block a narrow link.
- The video button shows what the app last asked for, not what the camera reports. Change it only when the command was not refused (attached, no `commands.blockedReason()`).

## 4. Fixed names
No identifiers, keys or launch hooks, and no test looks for a text here. The two angle controls need accessibility labels and a value in degrees.

## 5. Layout
A card in the Actions drawer, usable from about 310 pt width (buttons may wrap). Observes no `FastTelemetry`. Dark and daylight theme from `\.gcsTheme`.

## 6. Sources
`https://mavlink.io/en/messages/common.html` (203, 205, 2500, 2501, MAV_MOUNT_MODE); ArduPilot developer docs on gimbal/mount control and on camera control with MAVLink.

## 7. Free choices
Kind of control for the angles, wording, symbols, arrangement.

## 8. Open points
1. The old card changed the video button also when the command was refused in a replay. The rule in section 3 corrects that.
2. `common.xml` has the newer MAV_CMD_DO_GIMBAL_MANAGER_PITCHYAW (1000). Not used, and not to be used without a test on a real mount.
