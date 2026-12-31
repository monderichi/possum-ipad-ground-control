# B-7 Tools: App/UI/FlightDataTabs.swift

Three views: the pre-flight checklist drawer, the servo and relay drawer, and the ESC/battery sections of the Status drawer. The old file cited Mission Planner; this spec replaces it.

## 1. Interface
```
struct ChecklistView: View { init() }        // FlyDrawer.swift: fills the drawer, brings its own scrolling; FlyDrawer hides the scroll background
struct ServoView: View { init() }            // FlyDrawer.swift: inside a vertical ScrollView with 14 pt side padding
struct ESCStatusSection: View { init() }     // TelemetryViews.swift: placed between the sections of an inset-grouped List, so it must consist of `Section`s
```
| View | Environment |
|---|---|
| `ChecklistView` | `VehicleModel`, `FastTelemetry` (relative altitude), `LinkManager` (link quality) |
| `ServoView` | `FastTelemetry` (servo outputs), `CommandCenter`, `ParameterStore` |
| `ESCStatusSection` | `VehicleModel` (battery), `FastTelemetry` (ESCs) |

Observe `FastTelemetry` only where one of its values is shown (BUG-037). `finiteInt` is in MAVLinkKit.

## 2. Pre-flight checklist
### 2.1 Content
1. **Checked by the app** from live telemetry: name, present value (with the limit where there is one), and one of three states: passed, failed, information only / unknown. The states differ in symbol, not only in colour.
2. **Checked by the pilot**: a list of items to tick, and a control that clears all ticks. Ticks are not stored between app starts: every flight needs a new check.
3. **Limits** the pilot can change.

It is advice only. It never blocks arming and sends nothing to the vehicle.

### 2.2 Live facts
| Fact | From | Passed when |
|---|---|---|
| GPS fix | `gpsFixName`, `gpsFixType` | 3D fix or better (GPS_FIX_TYPE) |
| Satellites | `satellites` | at least the minimum |
| HDOP | `hdop` | finite, above 0 and not above the maximum (99.99 = unknown) |
| Battery | `batteryVoltage`, cell count (2.3) | pack voltage at least cells x minimum per cell; unknown when no cell count can be found |
| EKF | `ekfVariances` | all finite and below a limit |
| Failsafe | `systemStatus`, `warning` | state is neither MAV_STATE_CRITICAL (5) nor MAV_STATE_EMERGENCY (6), and there is no `warning`; show the warning text otherwise |
| Pre-arm checks | `sensorsPresent`, `sensorsHealthy` | bit MAV_SYS_STATUS_PREARM_CHECK (1 << 28) healthy; unknown when the vehicle does not report the bit as present |
| Home | `home` | known |
| Telemetry link | `LinkManager.linkQualityPct` | at least a limit; unknown when nil |
| On the ground | `FastTelemetry.relativeAltitude` | close to 0, above or below |
| Flight mode | `modeName` | information only |

- Without a live heartbeat (`heartbeatAlive` false) no fact may show as passed.
- Link quality must be the value of the last seconds, not a sum since the connection began (BUG-016: a dead link still showed 100 %).

**All limits are this project's own** (LIC-15). No test needs a certain number, so the old ones are not given here. Derive defaults from the public ArduPilot pages on pre-arm checks, GPS/HDOP, EKF failsafe and battery setup, and write the
source of each into the log. The page says in one line which defaults it has and that Li-ion cells need a lower minimum than LiPo.

### 2.3 Limits and cell count
- The pilot can change: minimum satellites, maximum HDOP, minimum volts per cell, number of cells. Sensible ranges, so that a check can't be switched off by an absurd value. A stored value outside the range is treated as the nearest
  end; a non-finite one as the default.
- Cell count: the pilot's number if above 0. For 0 ("automatic"): the number of cell voltages from `VehicleModel.cellVoltages` that can be one single cell. ArduPilot reports the whole pack as "cell 1" when it has no per-cell data, so
  a pack voltage must not count as a cell. If there is none: an estimate from the pack voltage, marked as estimated. No estimate for a missing, zero or non-finite voltage.

### 2.4 Items for the pilot
Write 5 to 8 short items of your own from the public ArduPilot first-flight and safety pages: things telemetry can't see.

## 3. Servo and relay
### 3.1 Content
- A warning that an override of an output with a motor can spin it.
- One row for each output 1, 2, 3 …: number, function, present pulse width in µs (a dash when it is 0) with a bar, and controls that set the output to its low end, its neutral and its high end, plus a one-tap way to alternate between low and high.
- At least 8 rows, and up to the highest output with a value above 0 (`servoOutputs` has 16). Never index beyond the array.
- Four relays, numbers 0 to 3, each on/off.

### 3.2 Commands (`commands.command`, tracked; no confirmation)
| Action | Command |
|---|---|
| Set output n | MAV_CMD_DO_SET_SERVO (183): p1 = output number from 1, p2 = pulse width in µs |
| Relay r | MAV_CMD_DO_SET_RELAY (181): p1 = relay number from 0, p2 = 1 on, 0 off |

- Pulse widths: low = `SERVOn_MIN`, neutral = `SERVOn_TRIM`, high = `SERVOn_MAX` of that output, from `ParameterStore.params`. While a parameter is not received: 1100, 1500, 1900 (ArduPilot's defaults).
  A value that is not finite or not a plausible pulse width is not sent and must not crash a label (FA-04, P-09 class).
- The label of each command names the output or relay and the value (BUG-002, review 1: quick taps on outputs 5, 6 and 7 are queued, and each answer must name the right one).
- Relay state and the low/high alternation are what the app last **asked for**; the vehicle doesn't report them. Say so for VoiceOver and in the wording if you can. Change them only if the command was not refused
  (`commands.isAttached`, `commands.blockedReason()` is nil): earlier a relay showed "on" that had never been switched.

### 3.3 Motor outputs are blocked (safety, BUG-014)
All controls of an output are disabled when any of these holds:
- its `SERVOn_FUNCTION` is **not received yet**. Unknown counts as a motor. Over ExpressLRS the parameters take about a minute; before the fix, motor outputs could be overridden in that time;
- the value is not finite;
- the function is a motor: 33 to 40 (Motor 1 to 8) or 82 to 85 (Motor 9 to 12).

The row says why it is blocked (waiting for parameters, or motor output). There is no way to unlock it here; motors are tested on the Setup page for it. A huge function value must not trap (FA-04).
ArduPilot itself refuses the command for outputs in use, so this is a second barrier, and it must stay.

### 3.4 Other conditions
- All controls are disabled while `commands.isAttached` is false or the heartbeat is lost.
- Demo and replay: `CommandCenter` refuses with its text (FA-02). Show `commands.lastResult` or disable the controls with a reason.
- Function name: `params.metadata["SERVOn_FUNCTION"]?.label(for:)` (n = the number) when the parameter descriptions are downloaded, else the number of the function.

## 4. ESC and battery sections (Status drawer)
- ESC section only when `FastTelemetry.escCount` > 0: one row per motor that reports a speed, temperature or voltage above 0: motor number from 1, rpm, °C, V and A. A hot ESC is marked in the warning colour; choose the limit and note its source.
  Do not read more entries than `escs` has.
- Battery section only when there is data: consumed mAh (`batteryConsumedMah`), and the cell voltages with two decimals.

## 5. Fixed names
| Kind | Exact |
|---|---|
| UserDefaults | `checklist.minSats` (Int), `checklist.maxHdop` (Double), `checklist.minCellVolts` (Double, V), `checklist.cells` (Int, 0 = automatic). Pilots have values stored |
| Checklist text | a static text that contains `GPS`, visible without scrolling (`test_F1_checklist`) |
| Servo buttons | the low-end button of every output is found by the name `Low` (label or accessibility identifier), one per output, in output order; at least 8 exist at once, so no lazy stack (`test_F4_servoMotorOutputsGreyed`: the first is disabled, the fifth enabled) |
| ESC text | a static text that contains `rpm` or `Motor 1` (`test_B4_escTelemetryInStatus`) |

If VoiceOver is to hear "Output 5 low", set that as the label and `Low` as the identifier.
`-MPTab checklist`, `-MPTab servo`, `-MPTab status` open the drawers (`FlyScreen`). This file reads no launch hook.

## 6. Window sizes, theme, redraw
- Drawer 160 to 420 pt high, content from about 310 pt wide. Servo rows: values and controls may be on two lines.
- `ChecklistView` keeps the drawer's own background visible (`scrollContentBackground(.hidden)` is set from outside).
- **BUG-036**: no grouping separators: 1500 µs and 9000 rpm must not read "1.500" and "9.000" in a Greek or German locale. Use verbatim text for every integer (also mAh).
- `ServoView` redraws up to 10 times a second; no `Menu` or `Picker` in it without `Steady` (BUG-040). Every button has its own tap area (BUG-042).
- Both themes from `\.gcsTheme`.

## 7. Sources
`https://mavlink.io/en/messages/common.html` (181, 183, SYS_STATUS, MAV_SYS_STATUS_SENSOR, MAV_STATE, GPS_FIX_TYPE, EKF_STATUS_REPORT in ardupilotmega.xml); ArduPilot wiki: "Pre-Arm Safety Checks", "EKF Failsafe", "Servo", "Relay Switch",
complete parameter list (`SERVO1_FUNCTION`, `SERVO1_MIN`, `SERVO1_TRIM`, `SERVO1_MAX`, `GPS_HDOP_GOOD`, `FS_EKF_THRESH`, `BATT_ARM_VOLT`). [App-VehicleModel.md](App-VehicleModel.md) for the meaning of each value.

## 8. Tests
UI: `test_F1_checklist`, `test_F4_servoMotorOutputsGreyed`, `test_B4_escTelemetryInStatus`; harness: `servo_before_params`, `esc_telemetry`, `sitl_arm`. Screenshots `04-data-status`, `05-data-checklist`, `06-data-servo`.

## 9. Free choices
Order and wording of all checks, all limits and their ranges, the pilot's items, look of the servo rows, names of the servo controls other than `Low`, how relays are shown.

## 10. Open points
1. New against the old file: no "passed" without a heartbeat (EKF was green with no vehicle), link quality of the last seconds instead of since connecting, servo and relay controls off when the heartbeat is lost, requested state changes only when the command goes out.
2. **Decide**: also block outputs that drive propulsion under another function: throttle 70, 73, 74, boost throttle 81, helicopter rotor speed 31 and 32, motors 13 to 32 (check the numbers in the public list of `SERVO1_FUNCTION`). Recommended:
   on a Plane or Rover, output 3 with "Throttle" is offered today. ArduPilot refuses most of these itself.
3. Ticks are lost when the drawer closes, because the drawer view goes away. Keeping them until the app ends would be better.
