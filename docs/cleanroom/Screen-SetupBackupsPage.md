# Screen: Setup › Backups & diff (`App/UI/SetupBackupsPage.swift`)

Target: the page for parameter snapshots; partly modelled on Mission Planner's parameter save, load and compare.

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct BackupsPage: View`, `BackupsPage()` | `SetupView`, for the page `backups`. `SetupView` adds the title, the form style and the red armed banner with Disarm (this page is one of those locked while armed; the banner does not disable controls, each control does that itself) |

Environment objects: `ParameterStore`, `VehicleModel`.
`ParameterStore` members needed: `params`, `firmware`, `downloadState`, `banner`, `save(note:)`, `savedFiles()`, `readSnapshot(_:)`,
`readSnapshotMeta(_:)`, `differences(from:)`, `isRestorable(_:)`, `isAutoBackup(_:)`, `maxAutoBackups`, `setMany(_:reason:)`, type `Difference`.
Also `ParamFile.systemID`, `ParamFile.formatValue`, `finiteInt`, `VehicleModel.armed`.

The harness scenario `nc_restore_filter` repeats this page's rules on the store (differences, then `isRestorable`, then
`setMany(reason: "restore")`). Keep the page to the same rules, so that the scenario keeps proving it.

## 2. Purpose and content
The pilot can save all parameters of the vehicle, see what differs between a saved file and the vehicle now, and write the differing values back.

- **Take a snapshot**: `store.save(note:)` with a note that says it was made by hand. Disabled without parameters. Then show the file name or the
  error, and refresh the list. It only writes a file on the iPad, so it stays available while armed.
- **Explain the automatic ones**: a full copy is saved before every bulk write; the newest `ParameterStore.maxAutoBackups` are kept.
- **The snapshots**, newest first in the order of `savedFiles()`. For each:
  - file name without extension; automatic or manual;
  - the vehicle it came from: firmware, system id, frame class, with "?" for a missing one, or a remark that the file has no vehicle information;
  - a clear warning when it came from a different vehicle, with what differs (3.2);
  - number of parameters, number that would be restored, and number this vehicle does not have (only if there are any);
  - show differences (disabled when there are none); restore.
- **Differences**: a sheet with every value that a restore would write: name, value now, value in the file.
- With no files, say so. A file that cannot be read is left out of the list.

## 3. Behaviour

### 3.1 What is restored
The differences from `store.differences(from:)` for which `store.isRestorable(name)` is true, and nothing else. The counts, the differences
sheet, the question and the write all use this same set.
Never written (P-07, NT-02, NT-06): the vehicle's system id (`SYSID_THISMAV`, from 4.7 `MAV_SYSID`), counters (`STAT_*`), `FORMAT_VERSION`,
device and sensor ids (`*_DEV_ID*`, `*_DEVID`, `INS*_ID`, `COMPASS_PRIO*_ID`), and everything the descriptions mark read-only. Reason: with
another vehicle's system id the app loses the link, and with foreign sensor ids the compass or IMU is not found. The rule itself is in the
store; do not write a second one here.

### 3.2 Different vehicle (P-07)
Compare the file's `#META` values `fw`, `sysid` and `frame_class` with `store.firmware`, the vehicle's system id (`ParamFile.systemID`) and
`FRAME_CLASS`. A difference counts only when both sides are known. Convert vehicle values with `finiteInt` (P-09: NaN or a huge value from the
vehicle must not crash; such a value counts as unknown). A mismatch does not block the restore; it is shown in the list and repeated in the question.

### 3.3 Restore
1. The button is disabled when nothing would be restored, while armed, and without parameters.
2. It asks first. The question gives the number of values, the snapshot's vehicle, the warning for a different vehicle (settings of another
   airframe can make this one unflyable), that ids and read-only values are skipped, and that some need a reboot. The confirming button repeats the
   number and is marked destructive.
3. On confirmation, check `vehicle.armed` again. If armed, write nothing and say that nothing was restored because the vehicle is armed (P-11: it
   can be armed from the transmitter while the question is open).
4. Otherwise `store.setMany(values, reason: "restore")`. It saves an automatic snapshot of the current values first, sends PARAM_SET a few at a
   time, and drops the rest of the queue if the vehicle arms (NT-01).
5. If it returns false, nothing was queued. Show the store's reason from `banner`: armed, or replay/demo (FA-02). Do not always say "armed".
6. If it returns true, say that the restore is running, with the number and the file name. Do not claim that all values were written: failures come
   later, in the store's `banner`. Refresh the list shortly after, so that the new automatic snapshot appears.
- Write exactly the set that the question announced. If the vehicle's values changed since the list was built, compute the set again before asking.

### 3.4 Keeping the list true
Build the list when the page appears, after a snapshot, after a restore, and (new here) when a parameter download finishes. Otherwise a page
opened during the download shows every value as unknown.
Reading some dozens of files of about 30 KB must not block scrolling. Do not rebuild the list for every telemetry or parameter change.

### 3.5 Heartbeat lost
No own reaction: the list stays readable, and the store reports missing answers.

## 4. Fixed names
- Accessibility identifier `setup.backups` on the page's heading. Setup row and heading text: `Backups & diff` (the row belongs to `SetupView`;
  UI tests tap it by this text).
- Launch hook `-MPSetupPage backups` (handled in `SetupView`).
- Reason text `restore` passed to `setMany`: it becomes part of the file name `auto-<date>-restore.param`.
- Files in `Documents/params`: automatic `auto-<yyyy-MM-dd'T'HH-mm-ss>-<reason>.param`, manual `<firmware> <yyyy-MM-dd HH-mm-ss>.param`; `.parm`
  files are listed too. Written by the store.
- UserDefaults: none.
- `test_P09_paramNaN_newPagesDoNotCrash` and `test_P09_paramHuge_newPagesDoNotCrash` open this page with NaN and huge parameters.

## 5. Sizes, theme, redraw
Fits the Setup content column at every size of `AdaptiveLayout.swift` (icon-only rail below 900 pt); a row's buttons may move below its text, and
their words are never broken. The differences sheet uses `gcsFormStyle()`. Observe `ParameterStore` and `VehicleModel` only. Numbers without
grouping separator (BUG-036).

## 6. Sources
mavlink.io Parameter Protocol; ardupilot.org parameter reference (`MAV_SYSID`, `SYSID_THISMAV`, `FRAME_CLASS`, `COMPASS_PRIO1_ID`); the project's
file format in [ParameterProtocol.md](ParameterProtocol.md), section 4.

## 7. Free choices
Layout of a snapshot, badges, colours, wording, grouping by automatic/manual. Deleting or sharing files is not part of the page until now.

## 8. Open points
- If the automatic snapshot fails (disk full), the store says so in `banner` but still writes. The page therefore must not state that a backup was
  saved unless a new automatic file is in the list. Whether a failed backup should stop a restore is for the lead to decide.
- A restore is possible after an incomplete download; the automatic snapshot is then incomplete too. The lead may want to require a complete one,
  as the Academy's Build tab does.
