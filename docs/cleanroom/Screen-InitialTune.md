# Component: InitialTune (`Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift`)

Target: the calculator for first copter settings. Its former constants and curves trace back to Mission Planner (GPLv3) (RA-08).
**This spec replaces `InitialTune.md`, which contains them.** No number of the old file is given here, and none may be looked for. If the clean
side has seen `InitialTune.md`, the old source, its tests, `gui.md` or the prototype, it must stop and say so.

## 1. Interface (Foundation only, no I/O, deterministic)

```
public enum InitialTune {
    public enum Chemistry: String, CaseIterable, Sendable {     // order = order in the picker
        case lipo = "LiPo", lipoHV = "LiPoHV", liIon = "LiIon"
    }
    public static let parameterOrder: [String]
    public static func parameters(propInches: Double, cells: Int, chemistry: Chemistry) -> [String: Double]
    public static func suggestions(propInches: Double, cells: Int, chemistry: Chemistry,
                                   has: (String) -> Bool) -> [(name: String, value: Double)]
}
```
Used by the Academy's Build tab (`suggestions`, `Chemistry`), the unit tests and the harness probe `nc_initial_tune_ranges` (`parameters`,
`Chemistry.allCases`). The former public rounding function and the per-cell voltage property are dropped on purpose: nothing outside the file uses
them except a test of the old numbers.

- `parameterOrder`: every parameter that can be suggested, in display order (a free choice; related ones together).
- `parameters`: names and units as in ArduCopter up to 4.6. Its keys are a **subset** of `parameterOrder`: what has no published value is missing.
- `suggestions`: the same values in `parameterOrder`, with the name and unit the vehicle uses. `CopterParamNames.reported(_:_:)` gives them for
  renamed parameters: ArduCopter 4.7 has `ATC_ACC_*_MAX` in deg/s/s where older ones have `ATC_ACCEL_*_MAX` in cdeg/s/s. If the vehicle reports both
  names, the 4.7 name wins; if neither, keep the old name and unit. A wrong unit here is a factor of 100 in an acceleration limit, so test both
  directions.

## 2. Parameters it may suggest

| Purpose | Parameters | Depends on |
|---|---|---|
| Gyro and accelerometer filters | `INS_GYRO_FILTER`, `INS_ACCEL_FILTER` | as published |
| Rate controller filters | `ATC_RAT_RLL_FLTD`, `ATC_RAT_PIT_FLTD`, `ATC_RAT_RLL_FLTT`, `ATC_RAT_PIT_FLTT`, `ATC_RAT_YAW_FLTT`, `ATC_RAT_YAW_FLTD`, `ATC_RAT_YAW_FLTE` | as published |
| Acceleration limits | `ATC_ACCEL_R_MAX`, `ATC_ACCEL_P_MAX`, `ATC_ACCEL_Y_MAX` | propeller |
| Yaw response | `ACRO_YAW_P` | as published |
| Thrust curve | `MOT_THST_EXPO` | propeller |
| Motor voltage scaling | `MOT_BAT_VOLT_MAX`, `MOT_BAT_VOLT_MIN` | cells, chemistry |
| Battery arming check and failsafe | `BATT_ARM_VOLT`, `BATT_LOW_VOLT`, `BATT_CRT_VOLT` | cells, chemistry |

Nothing outside this table is suggested. In particular no PID gains, frame, motor, ESC or failsafe **action** parameters.

## 3. Where values come from
- Only from public ArduPilot documentation on ardupilot.org, read by the clean side itself. Start with *Setting the Aircraft Up for Tuning*, *Tuning
  Process Instructions*, the motor thrust scaling and voltage compensation pages, the battery and power module setup and battery failsafe pages, and
  the Copter parameter reference (ranges, units).
- Do not use: Mission Planner (source, its calculator, or wiki passages that describe that calculator), ArduPilot Methodic Configurator,
  spreadsheets linked from the wiki, QGroundControl, or forum posts.
- Every value or published relation between two parameters gets a comment with the page's address and the date it was read, and an entry in the
  clean side's log. Take over numbers only, no sentences or tables from the wiki.
- **Interpolation**: where a page gives values for several propeller sizes, interpolate between neighbouring published points with a method of your
  own. Hit every published point exactly. Never fit a curve to resemble known results.
- **Outside the published sizes**: use the end value only if the page itself says that it applies to smaller or larger ones. Otherwise leave the
  parameter out.
- **No published value: leave the parameter out.** This holds for each chemistry on its own: a LiPo value must not be stretched to high-voltage LiPo
  or Li-ion. A general statement, such as a voltage per cell, may be multiplied by the number of cells if the page describes it that way.
- When pages contradict each other, take the more cautious value and note both.

## 4. Safety rules
- Every returned value is finite, for any input: zero, negative, huge, NaN or infinite propeller, and any `Int` for cells (no overflow trap). An
  impossible input (propeller not finite or not greater than zero, fewer than one cell) gives no values that depend on it.
- Every value is inside the published range of its parameter in the ArduPilot reference, in the unit it is given in, before and after the change to
  4.7 names (P-06: the calculator once suggested acceleration limits above the range, and they were written without a warning). Clamp to that range.
  Two exceptions: if a published starting value itself lies outside the reference range, leave it out and record it; if clamping a cell-dependent
  voltage would falsify it (very few or very many cells), leave it out too.
- Round after calculating, to a step that suits the parameter. Rounding must not leave the range, miss a published point or break the orders below.
- Roll and pitch get the same limit and filters, and appear together or not at all.
- A larger propeller never gets a higher gyro filter frequency or a higher acceleration limit than a smaller one.
- Battery voltages keep this order: arming ≥ low > critical > motor minimum, and motor maximum > motor minimum. All rise with the number of cells. If
  the published values do not give a complete, consistent set for a chemistry, leave out the three `BATT_*` values together, so that no failsafe
  voltage is suggested without its partner. The two motor voltages also appear together or not at all.
- The calculator only suggests. The Build tab asks before anything is written.

## 5. Tests to replace
These pin results of the old numbers, or need every parameter to be present. The clean side must not see the old ones; it writes new ones against the
published values, each naming its page.

| Test | What it checks, in general terms | New test |
|---|---|---|
| `InitialTuneTests.testFiveInch`, `testTenInch`, `testFifteenHalfInch` | exact filter, acceleration and expo results for three propeller sizes | each published point is returned exactly; a size between two points lies between their values |
| `InitialTuneTests.testBattery4SLiPo` | exact arming, failsafe and motor voltages for one pack | the published per-cell values times the cells |
| `InitialTuneTests.testChemistries` | one motor voltage for each of the two other chemistries | published value, or missing |
| `InitialTuneTests.testRoundToArdu` | the old rounding function | drop with the function |
| `InitialTuneTests.testAllKeysPresent` | every parameter is always returned | keys are a subset of `parameterOrder`; exactly those with a published value are present |
| `InitialTuneTests.testClamps` | old floors and caps for a very large propeller | values inside the reference ranges |
| `NewCodeEdgeTests.testInitialTuneEveryPickerCombinationFiniteAndClamped` | over all picker choices: finite, all keys, old limits, old rounding step, roll = pitch | same loop: finite, inside the reference range, subset of keys, roll = pitch |
| `NewCodeEdgeTests.testInitialTuneMonotonicInPropSizeAndCells` | filter and yaw limit never rise with size, battery order, voltage rises with cells (no old numbers, but it needs those keys) | same rules, for the keys that are present |
| `NewCodeEdgeTests.testInitialTuneDegenerateInputsStayFinite` | finite for impossible inputs (no old numbers) | keep, add NaN, infinity and `Int.max` |
| `CopterParamNamesTests.testInitialTuneOn47UsesNewNamesInDegrees` | exact limits in deg/s/s on 4.7 and one filter value; no old names; the full count | names and unit: 4.7 result = older result / 100, whatever the value |
| `CopterParamNamesTests.testInitialTuneBefore47IsUnchanged` | older firmware, or neither name: same names, order and values as `parameters`; expects all of `parameterOrder` | same, for the present keys in order |
| `CopterParamNamesTests.testInitialTuneOn47StaysInRange` | 4.7 limits inside the reference range | keep the rule; take the bounds from the reference |
| `ProdFixesTests.testAccelMaxClampedForSmallProps` | the roll and pitch limits for the smallest propeller stay under a cap (P-06) | same rule with the bound from the reference, or missing |
| Harness `probe:nc_initial_tune_ranges` (`testing/harness/Sources/NewCodeScenarios.swift`) | over all picker choices against the downloaded ranges: finite, limits in range, battery order. It treats a missing battery value as zero and then fails, and it tolerates one yaw filter outside its range | check the order only for complete sets; no parameter outside its range, and drop the exception |

`InitialTuneTests.swift` is replaced as a whole file, also because its header names the old source. The unrelated tests in the other files stay. The probe
keeps its name, because `testing/scenarios/run.py` and `probe_nc_initial_tune_ranges.sh` start it by name.

## 6. Free choices
Order, interpolation method, rounding steps, how the table of published points is stored, inner structure.

## 7. Open points
- The clean side needs web access to ardupilot.org for this file.
- It was not checked for which sizes and chemistries there are published values. High-voltage LiPo and Li-ion may end up with few or no battery
  values; the lead then decides whether the picker keeps them.
