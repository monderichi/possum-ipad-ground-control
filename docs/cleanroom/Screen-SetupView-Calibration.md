# B-7 / Setup, part 2: accelerometer, compass, radio, flight modes, motor test

Part of the target `App/UI/SetupView.swift`. Read [part 1](Screen-SetupView.md) first: interface, lock, rows, fixed names. All pages here are locked while
armed. **[changed]** marks differences from the old behaviour.

`CalibrationStore` builds and sends all commands named here, and its spec ([App-CalibrationStore.md](App-CalibrationStore.md)) has the state machine. The pages call its methods
and show its state. They never build a COMMAND_LONG for a calibration themselves and never repeat one: a second MAV_CMD_PREFLIGHT_CALIBRATION
restarts a running calibration.

## 1. Accelerometer (page `accel`)

| `calibration.accel` | What the pilot sees | Action |
|---|---|---|
| `.idle` | What will happen: six positions, keep still in each | Start: `startAccel()` (241, param5 = 1). Disabled while armed |
| `.starting` | Waiting, with a progress sign | Reset: `resetAccel()` |
| `.place(position)` | `positionName` large, `positionHelp` below | Large main button "in position, continue": `confirmPosition()` (42429, param1 = position). Write-locked |
| `.success` | Success, and that the flight controller must be rebooted before flying | Done: `resetAccel()` |
| `.failed` | Failure, and that the reason is in the messages | Try again: `resetAccel()` |

- The flight controller asks for the positions. The app never moves on by itself. The continue button stays usable after a tap (BUG-021: on a lossy
  link the confirm or the result can be lost; the store resends a confirm when the vehicle asks again after 2 s, and takes the result
  also from STATUSTEXT).
- Free addition: a way out of `.place` with `resetAccel()`. If you add it, say that this only resets the app, not the vehicle.
- Level: a separate section with the instruction to place the vehicle in its normal flying attitude first. `calibrateLevel()` (241, param5 = 2). Disabled
  while armed. It sets the attitude trim.
- Show the newest 6 entries of `vehicle.messages`: failure reasons arrive as text.

## 2. Compass (page `compass`)

- Explain: start, rotate the vehicle around all axes until every compass is done; good results are saved by the vehicle itself.
- Start: `startCompass()` (42424, params 0, 1, 1, 0, 0 = all compasses, retry on failure, save automatically, no delay, no automatic reboot). Disabled
  while armed.
- Accept: `acceptCompass()` (42425, param1 = 0 = all). Enabled only when `vehicle.magCalReports` is not empty, write-locked.
- Cancel: `cancelCompass()` (42426, param1 = 0). Always enabled, also while armed.
- Progress: for each id in `vehicle.magCalProgress`, sorted, "Compass <id + 1>" with percent and bar. If there is none: "waiting" when
  `calibration.compassRunning`, else "not running".
- When `vehicle.magCalReports` has a report for the id: `CalibrationStore.magStatus(calStatus)`, fitness (one decimal), the three offsets (whole numbers), and
  whether it was saved (`autosaved` not 0). Status 4 is success (green). **Every other status is not a success and must not look like one**
  (BUG-028: a failed compass showed a full green bar; the model now reports 100 % only on success, so show its value unchanged and in red).
- `FixedYawCalSection()` from [SetupExtraPages](Screen-SetupExtraPages.md) is on this page.
- Note: reboot after a successful calibration; over ExpressLRS the progress moves slowly, which is normal.

## 3. Radio (page `radio`)

Observes `FastTelemetry` (`rcChannels`, 18 values in µs; `rcChannelCount`).

### 3.1 Live values
- Show max(8, min(16, `rcChannelCount`)) channels as `CH1`, `CH2`, ... (exact, UI test) with a bar over 800...2200 µs, clamped, and the value.
- 0 and 65535 mean "no value" and are shown as a dash.
- BUG-036: show values without a locale's thousands separator, `1500` and never `1.500` (`test_D4`). This applies to all µs values in Setup.
- `rcChannelCount` 0: say that there is no RC input and to check receiver power and the transmitter.

### 3.2 Calibration
- Start: disabled if `rcChannelCount` is 0 or the vehicle is armed. Clears earlier extremes.
- While capturing, the lowest and highest value per channel are recorded and shown. Only values strictly between 800 and 2200 µs count.
- BUG-029: narrow links send RC_CHANNELS at 1 Hz, so stick extremes were missed and the stored range was too small. On start call `commands.sendQuiet(MAVCmd.setMessageInterval,
  params: [65, 100000])` (command 511, RC_CHANNELS = 65, 10 Hz). On save, on cancel, and **[changed]** also when the page goes away during a capture, send
  `[65, 0]` (0 = default rate).
- Tell the pilot: move all sticks and switches to their ends, then centre the sticks and put the throttle down, then save.
- Save (write-locked) handles each shown channel that moved more than 300 µs. Channels that moved less are left alone:

| Parameter (n = 1...16) | Value |
|---|---|
| `RCn_MIN`, `RCn_MAX` | the recorded lowest and highest value |
| `RCn_TRIM` | the present value, limited to MIN...MAX. Exception: on the throttle channel of a Copter, Plane or unknown vehicle it is MIN. Rover and Sub throttles spring back to the centre and are handled like any stick |

- The throttle channel is `RCMAP_THROTTLE`, or 3 if it is missing or not a valid channel number (non-finite values must not crash, **[changed]**).
- **[changed]** Refuse to save, and say why, if RC input is lost at that moment (`rcChannelCount` 0, or the present value of a channel to be written is not
  strictly between 800 and 2200). Otherwise the trim of roll, pitch or yaw would be stored as the minimum.
- Write everything with one `ParameterStore.setMany` (it saves a backup first and refuses while armed). Nothing moved enough: write nothing and say so. After a
  successful call tell how many channels are being written and where the confirmation appears. If it returns false, say that nothing was written.
- Never write `RCn_REVERSED`.

## 4. Flight modes (page `modes`)

Observes `FastTelemetry` for the mode channel.

- Copter, Plane: `FLTMODE_CH`, `FLTMODE1`...`FLTMODE6`. Rover: `MODE_CH`, `MODE1`...`MODE6`.
- Show the mode switch channel with its parameter name (row label exactly "Mode switch channel", a UI test taps it to close a menu), the present
  PWM of that channel, and `vehicle.modeName`.
- BUG-005: channel **0 means "disabled" and is a valid setting**. The old page took array element -1 and crashed. For 0, say that the mode
  switch is disabled. Limit the channel to 0...32, handle non-finite values, and show a dash for a channel without data. **[changed]** Before the
  parameter has arrived, show "waiting" and no active position; do not assume a default channel (they differ per firmware).
- Active position from the PWM, if it is strictly between 800 and 2200 µs (ArduPilot's fixed ranges):

| Position | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| µs | up to 1230 | 1231-1360 | 1361-1490 | 1491-1620 | 1621-1749 | 1750 and more |

- The active position is clearly marked (colour and symbol, not colour alone). The ranges are explained on the page.
- Six rows. Each has a menu picker **titled with the parameter name** (`FLTMODE2`; the UI test finds the button whose label begins with it). The options are
  the modes of `ArduPilotModes.table(for:)` for the vehicle type, sorted by number, each shown with exactly the mode name of the table ("Loiter", "AltHold").
- A choice is written at once: `params.set(name, Float(number))`. Write-locked. Show a pending write. A row whose parameter has not arrived says so.
- A present value that is not in the table (negative, NaN, a newer mode) is shown as its raw value and never as mode 0. It must not crash.
- BUG-040, strict here: this page redraws with every RC packet, and a redrawn list row also rebuilds the open menu inside it. So put the **whole row** in
  `Steady`, not only the picker, keyed by parameter name, value, vehicle type, whether the position is active, and whether a write is pending. Accepted by
  `test_steadyPicker_flightModeWritesTheChosenPosition`: 30 of 30 taps write the chosen value to the chosen position.

## 5. Motor test (page `motors`)

**This page makes motors spin.** Command: `calibration.motorTest(motor:throttle:duration:count:)` = MAV_CMD_DO_MOTOR_TEST (209): param1 position in the test order from 1, param2 = 0
(throttle in percent), param3 throttle, param4 seconds, param5 number of motors, param6 = 0 (the autopilot's own order).

### 5.1 Safety rules, all vehicles
1. All start buttons are disabled until the pilot turns on a confirmation switch, coloured as a danger:
   - Copter, Sub, unknown: "I have REMOVED THE PROPELLERS" in meaning. The label must contain the word `PROPELLERS` (`test_D6`).
   - Rover, boat: the whole vehicle is lifted, the wheels are off the ground.
2. The switch is off whenever the page opens. It is never stored. It is off again after changing the page or losing the vehicle.
3. Start buttons are also disabled while the vehicle is armed, and **[changed]** while `vehicle.heartbeatAlive` is false: a command that waits for a lost link is
   retried and could start a motor late, when somebody is near it again.
4. The page warns that motors, wheels or propellers spin and to keep people away.
5. One tap sends one command. No repeat, no auto-continue, no stored settings.
6. During a test ArduPilot reports itself as armed. So the red banner appears and the buttons are disabled until the test ends. That is right: do not hide
   it, and do not clear the confirmation switch because of it. (On Copter 4.7.3, disarming also ends a running test.)
7. The result strip shows the answer ("Motor A test: accepted"). Refusals (safety switch, RC not calibrated, not landed) arrive in Messages; point
   there. ArduPilot turns off its throttle and GCS failsafes during a test.

UI test layout: the confirmation row is as wide as the page and a standard switch is at its right end (the test taps at 96 % of the width). The first Copter button is
labelled exactly `A` and exists, disabled, before the confirmation.

### 5.2 Settings and Copter buttons

| | Copter, Sub, unknown | Rover, boat |
|---|---|---|
| Throttle | 1...30 %, step 1, starts at 5 | -100...100 %, step 5, starts at 10; negative = reverse, or steer left |
| Duration | 1...5 s, step 0.5, starts at 2 | same |

The limit of 30 % is a safety limit of the app. Keep it.

One button per test position, labelled with `CalibrationStore.motorLetter(position)`, explained as ArduPilot's motor test order (clockwise, starting at the front or front right; not
the motor numbers). Another button tests all in sequence: `motor: 1, count: <number of positions>`, same guards. ArduPilot pauses between the motors.

Number of positions by `FRAME_CLASS` (`finiteInt`; missing or unknown value: 4):

| Class | Frame | Positions | Old app |
|---|---|---|---|
| 1 | Quad | 4 | 4 |
| 2, 5 | Hexa, Y6 | 6 | 6 |
| 3, 4 | Octa, OctaQuad | 8 | 8 |
| 7 | Tri | 4 **[changed]**: front right, rear motor, rear tilt servo, front left | 3 (never reached the front left motor) |
| 8, 9 | Single, Coax | 6 **[changed]**: four flap servos, then two motors | 4 and 2 (never reached a motor) |
| 10 | Bicopter | 4 **[changed]**: right motor, right tilt, left motor, left tilt | 2 (never reached the left motor) |
| 12 | DodecaHexa | 12 | 12 |
| 14 | Deca | 10 | 10 |

For classes 7 to 10 say that some positions move a servo. Helicopter classes (6, 11, 13) ignore a test in percent; the default of 4 stays.

### 5.3 Rover and boat
ArduPilot's rover test numbers are fixed: 1 throttle, 2 steering, 3 left throttle, 4 right throttle.

| Outputs (`SERVO1_FUNCTION`...`SERVO16_FUNCTION`) | Buttons |
|---|---|
| one of them is 73 (throttle left) or 74 (throttle right): skid steering | Left = **3**, Right = **4** **[changed]** |
| otherwise | Throttle = 1, Steering = 2 |

The old page sent 1 and 2 for Left and Right. ArduPilot answers "accepted" to that, but on a skid-steer vehicle no output moves, so a healthy motor looks
dead. There is no "all in sequence" button for rovers.

### 5.4 Sub
`FRAME_CONFIG` gives the number of thrusters: 0, 1 = 6; 2, 3 = 8; 4 = 3; 5 = 4; 6 = 5; other or missing = 8 (missing: 6). Non-finite values must not crash
**[changed]**. Buttons `M1`, `M2`, ...

ArduSub 4.7.3 refuses the present command. It wants param6 = 2 (board order), an armed vehicle, the command repeated at 2 Hz or more, and numbers its outputs from 0.
**Do not repair this by changing one value.** ArduSub maps 0...100 % to the full RC range, whose middle is stop, so 5 % would be almost
full reverse thrust. Until the lead decides (part 1, open point 2), send the same command as for Copter; the vehicle refuses it, and the strip shows that.

## 6. Sources
- common.xml: MAV_CMD_PREFLIGHT_CALIBRATION, MAV_CMD_DO_MOTOR_TEST, MOTOR_TEST_THROTTLE_TYPE, MOTOR_TEST_ORDER, MAV_CMD_SET_MESSAGE_INTERVAL, RC_CHANNELS; ardupilotmega.xml:
  MAV_CMD_ACCELCAL_VEHICLE_POS, MAV_CMD_DO_START_MAG_CAL / ACCEPT / CANCEL, MAG_CAL_PROGRESS, MAG_CAL_REPORT.
- ardupilot.org: Accelerometer Calibration, Compass Calibration, Radio Control Calibration, RC Transmitter Flight Mode Configuration, Connect ESCs and Motors (motor order,
  motor test), Rover Motor and Servo Configuration, parameter lists (FRAME_CLASS, FRAME_CONFIG, SERVOn_FUNCTION).
- The motor numbers in 5.2 to 5.4 were checked by the spec side against ArduPilot 4.7.3.

## 7. Free choices
Wording, order of sections, look of bars and progress, how extremes are shown, slider or stepper for throttle and duration (the limits stay).
