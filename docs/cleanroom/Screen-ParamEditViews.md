# Screen: parameter editor, file picker, compare (`App/UI/ParamEditViews.swift`)

Target: three sheets that were modelled on Mission Planner's parameter editing and comparison.

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct ParamEditView: View`, `ParamEditView(param: ParamEntry)` | `ParametersView` |
| `struct ParamCompareView: View`, `ParamCompareView(fileName: String, values: [String: Float])` | `ParametersView` |
| `struct ParamFilePicker: View`, `ParamFilePicker(files: [URL], onPick: (URL) -> Void, onBrowse: () -> Void, title: String = "Load parameters", folderName: String = "params", fileKind: String = ".param")`, argument order as written | `ParametersView` (defaults); `PlanView` with `title: "Load mission", folderName: "missions", fileKind: ".waypoints"` |

The editor and the compare sheet read `ParameterStore` and `VehicleModel` from the environment; the picker needs neither.
All three are sheets with their own navigation bar and use `gcsFormStyle()` (sheets are outside the themed Setup container).

Members needed: `ParameterStore.params`, `metadata`, `pendingNames`, `isAttached`, `set(_:_:)`, `setMany(_:reason:)`, `refresh(_:)`,
`differences(from:)`, `isRestorable(_:)`, `banner`; `VehicleModel.armed`; `ParameterSession.same(_:_:isInteger:)`; `ParamFile.formatValue`;
`ParamMeta`; `ParamDocsAttribution`.

## 2. Editor

### 2.1 Content
- The parameter name as title; a way to close; a button that asks the vehicle for this one value again (`store.refresh`).
- From the description, each only if present: display name, description text, units, range, increment, reboot required, read-only. With
  downloaded text, always `ParamDocsAttribution()` (LIC-03: the text is ArduPilot's and must be credited where it is shown).
- Without a description: tell apart "no descriptions on this iPad" (say where to download them: the Parameters screen or Planner settings) and
  "this parameter has none".
- The current value, which follows the store live while the sheet is open.
- The new value: a text field that starts with the current value; a list of the named options when there are any; one switch per bit when there
  is a bitmask; step up/down when the increment is greater than zero. All of them edit the same value, so they always agree.

### 2.2 Value rules
- Accept a comma as decimal separator (Greek and other European keyboards) and ignore spaces around the number. Only a finite number counts
  (BUG-020: ArduPilot ignores NaN and infinity, so such a write only times out). Otherwise say that it is not a number, and do not write.
- Named options: the list shows code and label. A value that is not in the list is shown as custom, with the value, and is not changed by
  opening the list.
- Bits: only bit numbers 0 to 31 can be shown as set or be changed. The bit numbers come from a downloaded file and are not trusted; a negative
  or huge one must be inert and must not crash (FA-04). A value that is not finite must not crash either (P-09).
- Do not let a switch silently drop other bits (new here): when the value cannot be read as a whole number from 0 to 4294967295 (negative,
  fractional or too large), switch the bit controls off and leave the text field as the way to change it.
- Steps start from the typed value, or from the current value if the text is not a number, and land on multiples of the increment without
  floating-point tails.
- Whole numbers are shown without decimals and never with a grouping separator (BUG-036).

### 2.3 Writing
- The write button is disabled when any of these holds: vehicle armed; not a finite number; equal to the current value
  (`ParameterSession.same`); the description says read-only; the store is not attached. The first four are existing rules; the last is new,
  because the store silently ignores a write without a session.
- While armed, a clear warning at the top says that the vehicle must be disarmed to write. The rest stays readable.
- Outside the described range: warn next to the field, and ask before writing. The question names the parameter and its normal range. Only the
  "write anyway" answer writes.
- Check `armed` again at the moment of writing, also after that question (P-11: a vehicle can be armed from the transmitter while a dialog is
  open, and ArduPilot accepts PARAM_SET in flight). The store refuses as well; never pass `allowArmed: true` here.
- One write = one `store.set(name, value)`. The store sends PARAM_SET, retries, and reports the answer in `banner`, which the Parameters screen
  shows. The sheet closes after writing.
- While this parameter is waiting for the vehicle's answer (`pendingNames`), say so.
- In replay and demo the store refuses and sets the banner (FA-02).

## 3. File picker
Lists the files it was given, by name, in the given order (newest first), as buttons that call `onPick`. A separate button calls `onBrowse` for
the system file browser. With no files, say that there are no files of `fileKind` in Possum Pilot › `folderName` yet. Has a cancel button. The
caller closes the sheet after `onPick` and `onBrowse`.

## 4. Compare
- Uses `store.differences(from: values)`: the names that differ, and the names this vehicle does not have. NaN on both sides is not a
  difference (BUG-020).
- Shows: the file name; how many parameters the file has and how many differ; how many are unknown to this vehicle and will be skipped, with
  some of their names; and one row per difference with name, vehicle value, file value, a tick, and a sign when a reboot is needed.
- **Default ticks (P-07, NT-02, NT-06)**: every difference for which `store.isRestorable(name)` is true. System ID, device ids, counters and
  read-only parameters start unticked, because they belong to one vehicle: writing them from another vehicle's file can make this app lose the
  link or make the autopilot miss its compass. The pilot can still tick them by hand. Say why they are unticked whenever there are such rows.
- Set the default ticks once, when the sheet opens. Later updates of the store must not undo the pilot's choices.
- The write button shows how many are ticked. Disabled while armed or when nothing is ticked. The armed warning is the same as in the editor.
- Writing: `store.setMany` with exactly the ticked names and the file's values, then close. The store saves an automatic backup first, sends a
  few at a time, refuses when armed (P-11), and stops the rest of the queue if the vehicle arms (NT-01). If `setMany` returns false, nothing was
  written: the reason is in `banner`, and the pilot must see it (in the open sheet, or on the Parameters screen after closing).
- Nothing is written by opening the sheet or by ticking.

## 5. Fixed names
- No accessibility identifiers, UserDefaults keys or launch hooks.
- `test_C4_paramEditorListsAndBitmask` (the part that needs downloaded descriptions) needs: for `FRAME_CLASS`, the text `Quad` visible in the
  editor without another tap (the label of the chosen option is enough); for `ARMING_CHECK`, more than three switches or check boxes. It closes
  the sheet with a button called `Cancel` if there is one, otherwise with the Escape key: the editor must close with one of the two.
- Default texts of the picker: `Load parameters`, `params`, `.param`.

## 6. Sizes, theme, redraw
Sheets take the system's size and must scroll. Observe only `ParameterStore` and `VehicleModel`. An options list built as an in-place menu must
be wrapped in `Steady` (BUG-040); a pushed list needs no wrapping. Colours for warnings come from the theme.

## 7. Sources
mavlink.io Parameter Protocol; ardupilot.org parameter reference (range, increment, values and bitmask fields); Apple SwiftUI documentation.

## 8. Free choices
Order of the sections, wording, symbols, how options and bits are presented, whether the compare list can be searched or ticked all at once.

## 9. Open points
- The app holds values as 32-bit floats, so a bitmask above 16777216 may not be exact. The store reports it when the vehicle keeps another value.
