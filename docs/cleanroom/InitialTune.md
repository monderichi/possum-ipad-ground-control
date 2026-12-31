# B-5: InitialTune (initial copter tuning parameters from prop size and battery)

File: `Packages/MAVLinkKit/Sources/MAVLinkKit/InitialTune.swift`.

Public sources: ArduPilot Copter wiki, "Tuning Process Instructions" / "Setting the initial parameters" (the
prop-size based starting values for the gyro filter, rate-controller filters, acceleration limits, thrust expo and the
battery voltages), and the documented ranges of the parameters in the ArduPilot 4.7 parameter reference. The
empirical formulas and their coefficients are facts (curve fits); write them from those pages. Licence of the wiki
text: CC BY-SA; no wiki text is copied, only numbers.

## 1. Public interface (*App* = Academy / Setup › Initial tune; harness probes; tests)

```
public enum InitialTune {
    public enum Chemistry: String, CaseIterable, Sendable {
        case lipo = "LiPo"
        case lipoHV = "LiPoHV"
        case liIon = "LiIon"
        public var cellVoltages: (max: Double, min: Double) { get }
    }
    public static func roundToArdu(_ value: Double, precision: Int) -> Double        // tests
    public static func parameters(propInches: Double, cells: Int, chemistry: Chemistry) -> [String: Double]
    public static let parameterOrder: [String]
}
```
`allCases` order is `lipo, lipoHV, liIon` (the picker shows it).

## 2. Behaviour

Pure functions, no I/O, deterministic. "round_k(x)" below = round x to k decimal places, halves away from zero.

### 2.1 `cellVoltages` (full, empty) per cell
LiPo (4.20, 3.30); LiPoHV (4.35, 3.30); LiIon (4.10, 2.80).

### 2.2 `roundToArdu(value, precision)`
- `precision ≥ 0`: round to that many decimal places (halves away from zero). Example: (1.2345, 2) → 1.23.
- `precision < 0`: round to a multiple of p = 10^(−precision) by **adding p/2 and then dropping the remainder modulo p,
  where the remainder carries the sign of the dividend** (C `fmod` semantics, so the drop is toward zero), then round to
  the nearest integer to remove floating-point dust. Examples (p = 100): 168610.6 → 168600; 168650.0 → 168700;
  168649.9 → 168600. For negative inputs this rule truncates toward zero after the half-step (−160 → −100); keep it.

### 2.3 `parameters(propInches:cells:chemistry:)`
Inputs are first sanitised: d = max(propInches, 0.5) inches; n = max(cells, 1) as a real number. Output: exactly the
19 keys of `parameterOrder`, all finite for any finite input (including 0, negatives, 1e9 inches, `Int.max / 2`
cells). It must never trap, also not for a NaN prop size (the harness calls it with NaN; the values are then
unspecified, today some come out NaN).

| Key | Value |
|---|---|
| `INS_GYRO_FILTER` (G) | max(20, round_0(289.22 · d^−0.838)) |
| `ATC_RAT_RLL_FLTD`, `ATC_RAT_PIT_FLTD`, `ATC_RAT_RLL_FLTT`, `ATC_RAT_PIT_FLTT`, `ATC_RAT_YAW_FLTT` (H) | max(10, round_1(G / 2)) |
| `ATC_RAT_YAW_FLTD` | 0 |
| `ATC_RAT_YAW_FLTE` | 2 |
| `INS_ACCEL_FILTER` | 10 |
| `ATC_ACCEL_Y_MAX` (Y) | clamp(roundToArdu(−900 · d + 36000, −2), 8000 … 72000) |
| `ATC_ACCEL_P_MAX`, `ATC_ACCEL_R_MAX` | clamp(roundToArdu(−2.613267 · d³ + 343.39216 · d² − 15083.7121 · d + 235771, −2), 10000 … 180000) |
| `ACRO_YAW_P` | round_2(0.5 · Y / 4500) |
| `MOT_THST_EXPO` | min(round_2(0.15686 · ln(d) + 0.23693), 0.80) (no lower clamp) |
| `MOT_BAT_VOLT_MAX` | round_2(Vfull · n) |
| `MOT_BAT_VOLT_MIN` | round_2(Vempty · n) |
| `BATT_ARM_VOLT` | round_2((n − 1) · 0.1 + (Vempty + 0.3) · n) |
| `BATT_LOW_VOLT` | round_2((Vempty + 0.3) · n) |
| `BATT_CRT_VOLT` | round_2((Vempty + 0.2) · n) |

Project requirements behind the clamps (P-06, `testing/FIX_LOG.md` / review PROD-1): the upper bounds 72000 and 180000
are the ArduPilot 4.7 metadata ranges of `ATC_ACCEL_Y_MAX` and `ATC_ACCEL_P/R_MAX`; the raw formula exceeds 180000 for
props below about 4.6 in, and a value outside the range would be written to the vehicle. The lower bounds (gyro filter
≥ 20 Hz, rate filters ≥ 10 Hz, Y ≥ 8000, P/R ≥ 10000) keep huge props sane. Both acceleration maxima are multiples of
100 after rounding.

Reference values (pinned by tests): 5 in / 6S LiPo → G 75, P/R 168600, Y 31500, expo 0.49, H 37.5, FLTE 2.
10 in / 4S LiPo → G 42, P 116700, Y 27000, expo 0.60, ARM 14.7, LOW 14.4, CRT 14.0, VMAX 16.8, VMIN 13.2.
15.5 in / 6S LiPoHV → G 29, P 74700, Y 22100, expo 0.67. 7 in / 6S LiPoHV → VMAX 26.1. 7 in / 4S LiIon → VMIN 11.2.

Properties pinned over every picker value (3.0…30.0 in by 0.5, 1…14 S, all chemistries): P = R within
10000…180000; Y within 8000…72000; G within 20…256; expo within 0…0.8; `ACRO_YAW_P` within 1…10; G and Y never rise
with prop size; for each chemistry ARM ≥ LOW > CRT > VMIN, VMAX > VMIN, and VMAX rises with cells.

### 2.4 `parameterOrder` (display and write order, exact)
`INS_GYRO_FILTER, ATC_RAT_RLL_FLTD, ATC_RAT_PIT_FLTD, ATC_RAT_RLL_FLTT, ATC_RAT_PIT_FLTT, ATC_RAT_YAW_FLTT,
ATC_RAT_YAW_FLTD, ATC_RAT_YAW_FLTE, INS_ACCEL_FILTER, ATC_ACCEL_Y_MAX, ATC_ACCEL_P_MAX, ATC_ACCEL_R_MAX, ACRO_YAW_P,
MOT_THST_EXPO, MOT_BAT_VOLT_MAX, MOT_BAT_VOLT_MIN, BATT_ARM_VOLT, BATT_LOW_VOLT, BATT_CRT_VOLT`.

ArduCopter 4.7 names (2026-12-23): `InitialTune.suggestions(…, has:)` returns the same list with `ATC_ACC_Y/P/R_MAX` in
deg/s/s (value / 100) when the vehicle reports those names instead of `ATC_ACCEL_Y/P/R_MAX`.

Known, unchanged (NT-05, info only): some filter values for 3.0–3.5 in props and the 1 S / ≥ 13 S motor voltages fall
outside the 4.7 metadata ranges; the UI marks them. Do not clamp them in the rewrite unless the project decides so.

## 3. Tests that pin it

- Unit: `InitialTuneTests.*` (`testFiveInch`, `testTenInch`, `testFifteenHalfInch`, `testBattery4SLiPo`,
  `testChemistries`, `testRoundToArdu`, `testAllKeysPresent`, `testClamps`); `ProdFixesTests.testAccelMaxClampedForSmallProps`;
  `NewCodeEdgeTests.testInitialTuneEveryPickerCombinationFiniteAndClamped`, `testInitialTuneMonotonicInPropSizeAndCells`,
  `testInitialTuneDegenerateInputsStayFinite`.
- Harness: `probe:nc_initial_tune_ranges` (all 2310 picker combinations against the 4.7.3 metadata ranges; NOTE lines
  for NT-05) and the new-code scenarios that apply the tune (`testing/harness/Sources/NewCodeScenarios.swift`).
- Catalyst UI: `test_SC16_everySetupPage_copter` (Initial tune page renders).
