# B-7 / Setup: App/UI/SetupMotorDirPage.swift

Target: `App/UI/SetupMotorDirPage.swift` (page `motordir`, "Motor direction", Copter and unknown vehicles). The page is the app's own idea; its old version took the motor test
from Mission Planner. Read [Screen-SetupView.md](Screen-SetupView.md) and [section 5 of part 2](Screen-SetupView-Calibration.md) first. **[changed]** marks
differences from the old behaviour.

## 1. Interface
`struct MotorDirectionPage: View`, no arguments, used by `SetupView`. Needs `VehicleModel`, `ParameterStore`, `CalibrationStore`.

## 2. Purpose
Spin one motor at a time, compare its direction with the expected one, and reverse single motors in the ESC settings.

## 3. Safety rules
**This page makes motors spin.**
1. A confirmation switch in red says that all propellers are removed. It is off when the page opens, is never stored, and is off again after a page change or a lost
   vehicle.
2. Every spin button and every reverse switch is disabled unless the switch is on, the vehicle is not armed, and **[changed]** `vehicle.heartbeatAlive` is true.
3. If the vehicle is armed, say that it must be disarmed first (in addition to the red banner).
4. Spin: `calibration.motorTest(motor: <test position>, throttle: 5, duration: 2)`, that is MAV_CMD_DO_MOTOR_TEST (209) with 5 % for 2 s. Both values are fixed and shown on the
   button. No repeat, no "all motors" button here. During a test the vehicle reports itself as armed, so the buttons are disabled until it ends; keep the
   confirmation switch on.
5. Reversing only collects changes. They are written with one button after a confirmation (section 5).
6. **No "props in" / "props out" presets.** An earlier version had them. They reversed all motors but left the yaw direction of `FRAME_TYPE` unchanged, so
   the vehicle would have had inverted yaw control. They also removed the pilot's corrections of single motors.

## 4. Expected directions
Quad X (`FRAME_CLASS` 1 and `FRAME_TYPE` 1), seen from above, is the only built-in layout:

| Test position | Motor | Place | Direction |
|---|---|---|---|
| A (1) | M1 | front right | counter-clockwise (CCW) |
| B (2) | M4 | rear right | clockwise (CW) |
| C (3) | M2 | rear left | CCW |
| D (4) | M3 | front left | CW |

- Letters from `CalibrationStore.motorLetter`. The motor number and the test position are different things; show both.
- Any other frame: say that there is no built-in diagram, name the two parameter values, and refer to the ArduPilot frame diagram. Offer one spin button per test
  position; the number of positions is the table in part 2, section 5.2.
- P-09: both values can be NaN, infinite or 1e20 and must not crash (`finiteInt`).
- **[changed]** If one of the two values has not arrived or is not valid, say that the frame is not known, and treat it as "any other frame" with 4 positions. The old page
  assumed Quad X and showed directions that may be wrong.

## 5. Reversing a motor
- Uses `SERVO_BLH_RVMASK`: a bit mask by **output channel** (bit 0 = output 1) for DShot/BLHeli ESCs. If it is not reported, explain the other ways: swap two of the three motor
  wires, or change it in the ESC's configurator (BLHeli, AM32).
- Only for Quad X there is a switch per motor. For other frames refer to the Params screen.
- The output of a motor is the n of the `SERVOn_FUNCTION` (n = 1...32) that has the motor's function: Motor1...Motor8 = 33...40, Motor9...Motor12 = 82...85. **[changed]** If no output has it (not
  loaded, or not assigned), offer no switch for this motor. The old page then assumed that motor and output number are the same and could have reversed another motor.
- A switch shows the collected value, else the vehicle's, and changes only its own bit. All other bits stay as they are.
- `finiteUInt32` for the present mask (P-09). **[changed]** If it is not valid, offer no switches instead of starting from 0. If the new mask cannot be represented exactly in a `Float`
  (possible with outputs above 24), do not write and say so.
- "Write": enabled only if the page is unlocked by section 3, a change is collected, it differs from the vehicle's mask, and the frame is Quad X. Also write-locked.
- "Discard": enabled when a change is collected.
- The confirmation names the new and the present mask and says that a backup is saved first. In its action check `vehicle.armed` again, then
  `params.setMany(["SERVO_BLH_RVMASK": Float(mask)], reason: "motor-direction")`. The reason becomes part of the backup's file name
  (`auto-<date>-motor-direction.param`), so keep it.
- P-11: the vehicle can be armed from the transmitter while the dialog is open. If it is armed or `setMany` returns false, nothing was written: say so and keep the collected change.
  A false result can also mean demo or replay, so do not always give "armed" as the reason.
- After a successful call, say what is being written and that the change needs a reboot, then test the motors again. Clear the collected change.
- **[changed]** Drop a collected change when the parameters are cleared (new download, other vehicle).

## 6. Layout, redraw, names
- Order: confirmation, expected directions, test per motor, reversing. A drawn quad with four motors is welcome instead of a list, if every button keeps a clear
  label and works in narrow windows.
- Direction is shown as text, not by colour alone.
- No high-rate values: do not observe `FastTelemetry`.
- Identifier `setup.motordir` on the page's own heading, a static text "Motor direction". `test_P09_*` opens the page with NaN and huge parameters and expects no crash;
  `scripts/sim_screenshots.sh` opens it with `motordir`. No key or launch hook of its own.

## 7. Sources
common.xml: MAV_CMD_DO_MOTOR_TEST. ardupilot.org/copter: Connect ESCs and Motors (motor order diagrams, testing the motor spin directions), DShot ESCs / BLHeli pass-through, parameter list
(FRAME_CLASS, FRAME_TYPE, SERVOn_FUNCTION, SERVO_BLH_RVMASK). The Quad X table was checked against ArduPilot 4.7.3.

## 8. Free choices
Wording, look, drawing or list.

## 9. Open points
The **[changed]** items only remove guesses; the lead should confirm that a motor without a known output gets no reverse switch.
