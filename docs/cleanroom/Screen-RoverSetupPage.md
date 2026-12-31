# B-7 / Setup: App/UI/RoverSetupPage.swift

Target: `App/UI/RoverSetupPage.swift` (page `roversetup`, "Rover setup", for rovers and boats), whose old version was modelled on Mission Planner's frame
and motor pages. Read [Screen-SetupView.md](Screen-SetupView.md) first; the page is locked while armed.

## 1. Interface
`struct RoverSetupPage: View`, no arguments, used by `SetupView`. Needs `ParameterStore` and `FastTelemetry` (live servo values). Uses `ParamOptionRow(name:)` and
`ParamAutoRow(name:)`.

## 2. Content
1. "Waiting for parameters" while none are loaded.
2. `FRAME_CLASS` and `FRAME_TYPE` as choice rows. Note: a change needs a reboot (Params screen).
3. **Drive outputs**: every output n = 1...16 whose `SERVOn_FUNCTION` is one of these, with the live µs value and bar (800...2200, clamped; 0 or no data = a dash; no
   thousands separator, BUG-036), the meaning, and whether `SERVOn_REVERSED` is on (any value but 0):

   | Function | Meaning |
   |---|---|
   | 26 | ground steering |
   | 70 | throttle |
   | 73 | throttle left, skid steering |
   | 74 | throttle right, skid steering |

   If parameters are loaded but no output has such a function, warn and point to the Servo output page. Explain that a skid-steer vehicle uses 73 and 74 and no
   steering output. A function value that is NaN, infinite or huge (1e20) must not crash (BUG-005): use `finiteInt` and skip the output.
4. `MOT_PWM_TYPE`, `MOT_THR_MIN`, `MOT_THR_MAX` (percent) as automatic rows.
5. **Checks before the first drive**, text only, in the pilot's order:
   - wheels off the ground; the safety switch pressed, if there is one; then arm, in MANUAL;
   - steering stick right: the wheels or rudder turn right, else reverse the steering output with `SERVOn_REVERSED`;
   - throttle forward: the wheels turn forward, else reverse the throttle output or swap two motor wires;
   - skid steering: stick right moves the left wheel forward and the right wheel backward; correct each side (73, 74) by itself;
   - the Motor test page spins each output alone; calibrate the radio and set the failsafe before driving.

   Tell the pilot to disarm before a direction is changed: the settings are locked while armed.

The page itself sends no command. It writes parameters only through the shared rows.

## 3. Redraw, sizes, names
- The live values change several times a second. Keep them in a small view of their own, so that the menus of the rows are not redrawn (BUG-040).
- An output line stacks in narrow windows.
- No identifier, key or launch hook of its own. The UI test finds the page by the rail title `Rover setup` and expects that it exists for vehicle types 10
  and 11 only.

## 4. Sources
ardupilot.org/rover: Motor and Servo Configuration, First Drive with Rover, parameter list (FRAME_CLASS, FRAME_TYPE, SERVOn_FUNCTION, MOT_*); common.xml SERVO_OUTPUT_RAW.

## 5. Free choices
Wording, layout, whether the check list is collapsible.

## 6. Open points
Omni frames (functions Motor1...Motor4) are not listed as drive outputs, as today. A later feature.
