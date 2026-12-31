# B-7 / Setup, part 3: pre-arm, frame, fence, battery, logs, parameter tables

Part of the target `App/UI/SetupView.swift`. Read [part 1](Screen-SetupView.md) first. **[changed]** marks differences from the old behaviour.

## 1. Pre-arm and sensors (page `prearm`, not locked)

Observes `FastTelemetry` (vibration, clipping).

- Button `Run pre-arm checks now` (exact, UI test): `calibration.runPrearmChecks()` (MAV_CMD_RUN_PREARM_CHECKS, 401). Explain that ArduPilot answers with one
  message for each problem that blocks arming.
- Pre-arm messages, newest first, at most 30: the entries of `vehicle.messages` whose text contains "prearm" or "arm:" (upper or lower case). Show
  the text unchanged (the test looks for "PreArm"). Without any, say that none was received. That is **not** the same as "ready to arm", so do not
  claim it.
- Sensors: for each entry of `SensorBits.names` whose bit is set in `sensorsPresent`: disabled if not set in `sensorsEnabled`; OK if set in `sensorsHealthy`; else unhealthy
  (red, with a symbol). Bits that are not present are left out.
- EKF: `ekfVariances` in the order velocity, horizontal position, vertical position, compass, terrain altitude, two decimals. Vibration X, Y, Z with one
  decimal. Clipping counts. Fewer or non-finite values must not crash.

## 2. Frame (page `frame`)
Choice rows for `FRAME_CLASS` and `FRAME_TYPE`, and the note that a change needs a reboot (Params screen). "Waiting for parameters" while none are loaded.

## 3. Geofence and maximum altitude (page `fence`)

### 3.1 States
No parameters yet: waiting. Neither `FENCE_ENABLE` nor `FENCE_ALT_MAX` reported: this firmware has no geofence.

### 3.2 Quick altitude limit (only Copter and Plane, and only if `FENCE_ALT_MAX` is reported)
- Field in metres above home (`DecimalField` with its `isValid` binding). It starts with the vehicle's `FENCE_ALT_MAX`, else 120. **[changed]** If the value arrives later and the
  pilot has not typed, take it over.
- Button `Apply altitude limit` (exact, UI test). Write-locked. Disabled if the text is invalid or the value is outside 10...1000 m.
- **[changed]** Also disabled until `FENCE_ENABLE`, `FENCE_TYPE` and `FENCE_ACTION` have arrived with finite values. The old page took 0 for a missing FENCE_TYPE and would have
  switched off the circle and polygon fences.
- BUG-022 (a 15 m limit applied at 26 m made a real ArduCopter breach the fence and return at once): if the vehicle is armed and the limit is lower than
  the present relative altitude plus 10 m, ask first. The dialog names both heights and says that the fence is breached at once and triggers its
  action (RTL or land). Apply is the destructive choice. The lock and `ParameterStore` already refuse writes while armed; keep this check too.
- One `setMany` with:

| Parameter | Value |
|---|---|
| `FENCE_ALT_MAX` | the limit in metres |
| `FENCE_ENABLE` | 1 |
| `FENCE_TYPE` | the present mask with bit 0 (maximum altitude) set, other bits unchanged |
| `FENCE_ACTION` | 1 (RTL or land), but only if it is 0 (report only). Any other action stays |

- Explain these four writes on the page before the button is used, and that the vehicle returns or lands when it climbs above the limit. If `setMany` returns false, say that
  nothing was written.

### 3.3 All settings
Rows: `FENCE_ENABLE`, `FENCE_TYPE` (bits), `FENCE_ALT_MAX` (m, not on Rover), `FENCE_ACTION`, `FENCE_RADIUS` (m), `FENCE_MARGIN` (m), `FENCE_AUTOENABLE`. The names are the same in 4.6 and 4.7.
Notes: circle and polygon fences need a GPS fix to arm; polygons are drawn on the Plan screen; the altitude is measured from home; test at a safe
height, a Rover at low speed.

## 4. Battery monitor (page `battery`)

- Live: `batteryVoltage` (two decimals, V), `batteryCurrent` (one decimal, A), `batteryRemaining` (percent; below 0 = unknown, a dash), `batteryConsumedMah` if known.
- Rows: `BATT_MONITOR`, `BATT_CAPACITY` (mAh), `BATT_ARM_VOLT` (V), `BATT_VOLT_MULT`, `BATT_AMP_PERVLT` (A/V), `BATT_AMP_OFFSET` (V).

### 4.1 Calibration

| | Voltage | Current |
|---|---|---|
| Field (`DecimalField`; its title is what the test looks for) | `V` | `A` |
| Button | `Calibrate voltage` (exact) | free |
| Rescales | `BATT_VOLT_MULT` | `BATT_AMP_PERVLT` |
| Compared with | `vehicle.batteryVoltage` | `vehicle.batteryCurrent` |
| Disabled if | text invalid, measured value not above 0, voltage reading not above 0, parameter not reported | same, but the current reading must be above 0.2 A |

- New value = old value x measured / reading. Read the reading at the moment of the tap.
- Both buttons are write-locked. An action that still runs while armed writes nothing and says to disarm first.
- BUG-018: a typo (1.64 instead of 16.4 V) rescaled the battery reading tenfold without a word. In flight this triggers the battery failsafe, and the opposite typo
  hides an empty battery. So if measured / reading is below 0.8 or above 1.25, ask first. The dialog title is exactly `Large calibration change`; it names
  the change in percent and asks to check the typed value. Apply is destructive. 0.8 and 1.25 themselves pass.
- **[changed]** Refuse a present value that is not finite or is 0, and a result that is not finite.
- After the write show name, old and new value (four decimals). **[changed]** Only if it was not refused (armed again, demo or replay).
- Explain: measure at the battery connector; the current needs a steady load.

## 5. DataFlash logs (page `logs`, not locked)

Uses `LogStore` (`entries`, `listing`, `downloading`, `received`, `rate`, `message`).

- `Review a downloaded log…` (exact, with the ellipsis character) opens `LogReviewPicker()` as a sheet. Works at any time.
- List logs: `refresh()`. Disabled while listing or downloading. The test accepts a button named `List`.
- Show `message` if there is one.
- During a download: log number, progress, received and total size, rate in kB/s (`rate / 1024`, one decimal), and cancel (`cancel()`). A size of 0 must not
  divide by zero.
- Each log: number, date or "no date", size, and download (`start(entry)`), disabled while another download runs or the vehicle is armed.
- Erase all logs: disabled while armed or if no log is listed. Always ask first: every log on the flight controller's card is deleted for good. Then
  `eraseAll()` (sent once).
- Tell where the files are: Files › Possum Pilot › logs › dataflash. Warn that a download over ExpressLRS is slow (a few kB/s, 5 MB takes more
  than half an hour) and much faster over a Wi-Fi bridge.
- Launch hook `MPOpenLogReview` (bool, through `LaunchHook`): open the review sheet about one second after the page appears. `LogReviewPicker` reads the same hook.

## 6. Parameters of the list pages

Show at least these. Names the vehicle does not have are left out by the row. Order and grouping are free, but keep things together that belong together
(low and critical battery; P, I, D of one axis). "older" = replaced in current firmware, still needed for older vehicles.

### 6.1 Failsafe
| Firmware | Radio | Ground station | Battery | EKF and others |
|---|---|---|---|---|
| Copter, unknown | `FS_THR_ENABLE`, `FS_THR_VALUE` | `FS_GCS_ENABLE`, `FS_GCS_TIMEOUT` | the six below | `FS_EKF_ACTION`, `FS_EKF_THRESH`, `FS_CRASH_CHECK`, `FS_VIBE_ENABLE`, `FS_DR_ENABLE`, `FS_OPTIONS` |
| Plane | `THR_FAILSAFE`, `THR_FS_VALUE`, `FS_SHORT_ACTN`, `FS_SHORT_TIMEOUT` (older), `FS_LONG_ACTN`, `FS_LONG_TIMEOUT` | `FS_GCS_ENABL` (sic) | the six below | `FS_EKF_THRESH` |
| Rover, boat | `FS_ACTION`, `FS_TIMEOUT`, `FS_THR_ENABLE`, `FS_THR_VALUE` | `FS_GCS_ENABLE` | the six below | `FS_CRASH_CHECK`, `FS_EKF_ACTION`, `FS_EKF_THRESH`, `FS_OPTIONS` |

Battery: `BATT_FS_LOW_ACT`, `BATT_LOW_VOLT`, `BATT_LOW_MAH`, `BATT_FS_CRT_ACT`, `BATT_CRT_VOLT`, `BATT_CRT_MAH`.
Note: the ground station failsafe reacts to the loss of this iPad's heartbeat. Short gaps are normal over ExpressLRS, so the timeout should be several seconds.
Sub has its failsafes on the ROV setup page.

### 6.2 Tuning
- Copter, unknown: `CopterParamNames.tuning` as it is. It has the 4.6 and the 4.7 names.
- Plane: `RLL_RATE_P`, `RLL_RATE_I`, `RLL_RATE_D`, `PTCH_RATE_P`, `PTCH_RATE_I`, `PTCH_RATE_D`, `RLL2SRV_TCONST`, `PTCH2SRV_TCONST`; `AIRSPEED_CRUISE` and older `TRIM_ARSPD_CM`; `AIRSPEED_MIN`, `AIRSPEED_MAX` **[changed: added]** and
  older `ARSPD_FBW_MIN`, `ARSPD_FBW_MAX`; `TRIM_THROTTLE`, `THR_MIN`, `THR_MAX`; `ROLL_LIMIT_DEG`, `PTCH_LIM_MAX_DEG` **[changed: added]** and older `LIM_ROLL_CD`, `LIM_PITCH_MAX`; `TECS_CLMB_MAX`, `TECS_SINK_MAX`,
  `TECS_SPDWEIGHT`, `TECS_TIME_CONST`; `NAVL1_PERIOD`.
- Rover, boat: `ATC_STR_RAT_P`, `ATC_STR_RAT_I`, `ATC_STR_RAT_D`, `ATC_STR_RAT_FF`, `ATC_STR_RAT_MAX`, `ATC_STR_ANG_P`, `ATC_STR_ACC_MAX`; `ATC_SPEED_P`, `ATC_SPEED_I`, `ATC_SPEED_D`, `ATC_ACCEL_MAX`, `ATC_DECEL_MAX`; `ATC_TURN_MAX_G`,
  `TURN_RADIUS`; `CRUISE_SPEED`, `CRUISE_THROTTLE`, `WP_SPEED`, `WP_RADIUS`; `MOT_THR_MIN`, `MOT_THR_MAX`, `MOT_SLEWRATE`; `PILOT_STEER_TYPE`; `NAVL1_PERIOD` (older). `WP_OVERSHOOT` and `TURN_MAX_G` do not exist in Rover 4.7.3 (the second one became
  `ATC_TURN_MAX_G`) and are left out.
- Note: one small change at a time, test it, save the parameters first.

### 6.3 Sensors and ports
| Page | Parameters | Note must say |
|---|---|---|
| `rangefinder` | `RNGFND1_TYPE`, `RNGFND1_ORIENT`, `RNGFND1_MIN`, `RNGFND1_MAX`, `RNGFND1_GNDCLR` **[changed: added]**, older `RNGFND1_MIN_CM`, `RNGFND1_MAX_CM`, `RNGFND1_GNDCLEAR`; `RNGFND1_SCALING`, `RNGFND1_OFFSET`, `RNGFND1_PIN` | reboot after changing the type |
| `airspeed` | `ARSPD_TYPE`, `ARSPD_USE`, `ARSPD_PIN`, `ARSPD_RATIO`, `ARSPD_OFFSET`, `ARSPD_AUTOCAL`, `ARSPD_BUS` | only on firmware with airspeed support; reboot after changing the type |
| `flow` | `FLOW_TYPE`, `FLOW_ORIENT_YAW`, `FLOW_FXSCALER`, `FLOW_FYSCALER`, `FLOW_POS_X`, `FLOW_POS_Y`, `FLOW_POS_Z` | reboot after enabling; positions in metres from the flight controller |
| `gps` | `GPS1_TYPE`, `GPS2_TYPE`, `GPS1_GNSS_MODE`, `GPS2_GNSS_MODE`, older `GPS_TYPE`, `GPS_TYPE2`, `GPS_GNSS_MODE`, `GPS_GNSS_MODE2`; `GPS_AUTO_CONFIG`, `GPS_RATE_MS`, `GPS_RATE_MS2`, `GPS_AUTO_SWITCH`, `GPS_PRIMARY` | reboot after changing the type; names depend on the firmware |
| `compasscfg` | `COMPASS_ENABLE`, `COMPASS_USE`, `COMPASS_USE2`, `COMPASS_USE3`, `COMPASS_ORIENT`, `COMPASS_ORIENT2`, `COMPASS_EXTERNAL`, `COMPASS_AUTODEC`, `COMPASS_DEC` (radians), `COMPASS_LEARN` | calibrate on the compass page; reboot after changing use or orientation |
| `serial` | `SERIAL0_PROTOCOL`...`SERIAL8_PROTOCOL` and `SERIAL0_BAUD`...`SERIAL8_BAUD`, protocol and baud of a port together | **changing the port that this link uses (for example SERIAL6 for ExpressLRS) can cut the connection**; needs a reboot |

### 6.4 Units of older names
The downloaded documentation covers only the latest release, so older names have no unit there. Fallback (raw values are shown, never converted):

| Older name | Unit | New name | Unit |
|---|---|---|---|
| `RNGFND1_MIN_CM`, `RNGFND1_MAX_CM`, `RNGFND1_GNDCLEAR` | cm | `RNGFND1_MIN`, `RNGFND1_MAX`, `RNGFND1_GNDCLR` | m |
| `TRIM_ARSPD_CM` | cm/s | `AIRSPEED_CRUISE` | m/s |
| `ARSPD_FBW_MIN`, `ARSPD_FBW_MAX` | m/s | `AIRSPEED_MIN`, `AIRSPEED_MAX` | m/s |
| `LIM_ROLL_CD`, `LIM_PITCH_MAX` | cdeg | `ROLL_LIMIT_DEG`, `PTCH_LIM_MAX_DEG` | deg |
| the renamed Copter parameters | | `CopterParamNames.unit(of:)` | |

### 6.5 Where option lists come from
All value lists and bit names of these pages (failsafe actions, fence types, serial protocols, GPS types, orientations, ...) come from the downloaded documentation. The app has
no built-in copy. Mode names come from `ArduPilotModes`, sensor names from `SensorBits`. Nothing else is needed.

## 7. Sources
- common.xml: SYS_STATUS, MAV_SYS_STATUS_SENSOR, BATTERY_STATUS, VIBRATION, MAV_CMD_RUN_PREARM_CHECKS, LOG_REQUEST_LIST, LOG_REQUEST_DATA, LOG_ERASE; ardupilotmega.xml: EKF_STATUS_REPORT.
- ardupilot.org: Pre-Arm Safety Checks, Geofencing (cylindrical and polygon fences), Failsafe pages of each vehicle, Power Module Configuration (voltage and current calibration), Downloading Logs
  via MAVLink, the complete parameter lists of Copter, Plane, Rover and Sub for 4.6 and 4.7.

## 8. Free choices
Wording and look, order of sections and rows, how the four fence writes are explained, whether lists have headings per group.
