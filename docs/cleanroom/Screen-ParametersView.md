# Screen: Parameters (`App/UI/ParametersView.swift`)

Target: the full parameter list, which was modelled on Mission Planner's raw parameter pages. This spec describes what the pilot can do on
the screen; how it looks beyond the fixed points below is decided by the clean side.
The three sheets this screen opens are specified in [Screen-ParamEditViews.md](Screen-ParamEditViews.md).

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct ParametersView: View` with `var onOpenNovice: () -> Void = {}`; memberwise use `ParametersView(onOpenNovice:)` | `RootView` (the `params` top-level screen). The closure opens the Novice Academy on its iPad guide tab |

Nothing else in the file is used elsewhere. The `Identifiable` conformance of `ParamEntry` lives in MAVLinkKit (P-13): do not add one here,
because a conformance in the app on a package type breaks when the package adds its own.

Environment objects available: `ParameterStore`, `VehicleModel`, `CommandCenter`; environment values `gcsTheme`, `gcsWindow`;
`PilotSettings.shared`. The editor and compare sheets need `ParameterStore` and `VehicleModel` passed on explicitly.

Members needed:
- `ParameterStore`: `params`, `downloadState`, `pendingNames`, `queuedWrites`, `metadata`, `firmware`, `rebootNeeded`, `banner`, `isAttached`,
  `download()`, `save()`, `savedFiles()`.
- `VehicleModel.armed`; `CommandCenter.isAttached`, `reboot()`.
- `ParamMeta`: `displayName`, `summary`, `units`, `range`, `rebootRequired`, `label(for:)`.
- `ParamFile.parse`, `ParamFile.formatValue`; `ParamDocsBar`; `IconOnlyWhenNarrow`; `Steady`.

## 2. Purpose and content

### 2.1 Novice lock
While `PilotSettings.shared.novice` is true, the whole screen is replaced by a centred panel with a shield. No parameter, search field or
button of the normal screen is reachable or visible. The panel says that raw parameters are locked in Novice mode, and why: changing them
by hand can disable failsafes or reverse motors. It has two buttons:
- **Back to Novice Academy**: calls `onOpenNovice`.
- **Unlock Pro mode**: asks for confirmation first. The question says that Pro mode shows every raw parameter and removes the beginner
  guard rails. Only the confirming button sets `novice = false`; cancel changes nothing.

The lock must react at once when the pilot level is changed in the top bar while the screen is open. If a sheet of the normal screen is
open at that moment, it must not stay usable (the raw editor would get around the lock).

### 2.2 Normal screen
1. **Tools**: search, download progress or count, writes in progress, Refresh, Save, Load, Reboot.
2. **Filters**: quick filters by purpose, and a filter by name prefix.
3. **Parameter descriptions**: `ParamDocsBar(firmware: store.firmware, hasDescriptions: !store.metadata.isEmpty)`, shown while a vehicle is
   attached (LIC-03: descriptions are never bundled; this bar offers the download, or shows the attribution).
4. **Messages**: the store's banner, and the reboot notice.
5. **The list**, or one line that says why there is none.

## 3. Behaviour

### 3.1 Search and filters
- Search ignores case and leading/trailing spaces, and matches the parameter name, the display name and the description text. An empty
  search matches everything.
- Prefix filter: the part of a name before its first underscore (the whole name if it has none). The prefixes come from the vehicle's own
  parameters, sorted, each with its count, plus an entry for all with the total.
- Quick filters: at least All, Tuning, Battery, Fence, and the telemetry link. What each must find:

  | Filter | Names starting with |
  |---|---|
  | Tuning | `ATC_`, `PSC_`, `INS_HNTCH`, `MOT_` |
  | Battery | `BATT` |
  | Fence | `FENCE_` |
  | Link | `SR` followed directly by a digit (ArduPilot up to 4.6), `MAV` (4.7 renamed `SRn_*` to `MAVn_*`, BUG-034), `SERIAL` |

  `SERVO*` and `SRV_*` must not appear under Link. The label must make clear that the link filter covers ExpressLRS and stream rates.
- Do not offer a "changed from default" filter: neither MAVLink nor the descriptions as this app stores them give default values.
- Search, quick filter and prefix filter apply together. The result is sorted by name.
- A prefix chosen for one vehicle must not leave the list empty for the next one: fall back to all when the chosen prefix no longer exists.

### 3.2 A row
Shows: the name in a monospaced font; the display name and the range, when descriptions are present; the value with its unit; the text of
the chosen option when the value is one of the listed options; whether a reboot is needed after changing it; a progress sign while a write
of this parameter waits for the vehicle (`pendingNames`); and a visible button or button-like mark that opens the editor. A tap anywhere on
the row opens the editor too.
- Values use `ParamFile.formatValue`, never a locale-formatted number.
- The reboot marker and the action word stay on one line and are never broken inside the word (SIM-4: they wrapped mid-word).
- The tap writes nothing, so "Edit" describes the action better than "Write" (review GUI-2, item 10).

### 3.3 Column headings and narrow windows
Found in a 590 x 820 window: the heading of the description column was squeezed into a column of single letters.
- **No heading word is ever broken or squeezed**, at any window size. Headings stay on one line.
- When `window.isCompact` is true, either leave out the heading of the description column, or have no description column and put the description
  under the parameter name. The second is preferred, because the description then keeps a useful width.
- The value (with its unit) and the action button of every row stay fully visible at every size: not cut, not wrapped inside a word or number, not pushed
  out of the window. When there is too little width, the description gives way first (shortened or on its own line), then the option text.
- The parameter name (up to 16 characters) is shown in full.
- Check at 590 x 820 with descriptions downloaded and without, with a parameter that has the reboot marker, a pending write, a long unit and a value with many digits.

### 3.4 Progress and counts
- While downloading with a known total: progress bar and `received/total`. Without a total: say that the list is being requested.
- Download failed: say that it is incomplete, with received and total ("?" when unknown), and that Refresh tries again.
- Finished: the number of parameters.
- While writes are queued or waiting: show how many (`queuedWrites` + number of `pendingNames`).
- Counts are drawn without the locale's grouping separator (BUG-036: "1.500" read as 1.5 in a Greek locale): `Text(verbatim:)` or `String(_:)`.

### 3.5 Refresh, Save, Load, Reboot
| Action | Enabled when | What it does |
|---|---|---|
| Refresh | the store is attached | `store.download()` (PARAM_REQUEST_LIST and gap filling are the store's job) |
| Save | there are parameters | `store.save()`, then names the file and its folder in the Files app (Possum Pilot › params), with the count; on error, says why |
| Load | there are parameters | opens the file picker sheet with `store.savedFiles()`, from which the system file browser can be opened |
| Reboot | `commands.isAttached` and not armed | asks first, then `commands.reboot()` (MAV_CMD_PREFLIGHT_REBOOT_SHUTDOWN, 246, param1 = 1, with the command session's own retry) |

- The reboot question says that the vehicle must be disarmed, that the link drops for a few seconds, and that parameters are downloaded again.
- Check `vehicle.armed` again when the pilot confirms, and send nothing if it armed while the question was open (new here; same reason as P-11:
  the vehicle can be armed from the transmitter while a dialog is up).
- Loading: the system browser accepts any file type (`.param` has no registered type). Open the file with security-scoped access and release it
  afterwards. Decode as UTF-8, then as ISO Latin-1. Tell the pilot when the file cannot be read, and when it contains no parameters. Otherwise
  open the compare sheet with the file name and the parsed values. **Loading never writes**: only the compare sheet can.
- The picker sheet must be gone before the system browser or the compare sheet opens, otherwise iPadOS can drop the second presentation.

### 3.6 Messages
- `store.banner`: shown until the pilot taps it (sets it to nil) or the store replaces it. It carries results the pilot must see: value
  confirmed, value refused by the vehicle, no answer, refused because armed (P-11), queued writes cancelled because the vehicle armed (NT-01),
  refused in replay or demo (FA-02). It must therefore be visible on this screen in every state, also when the list is empty.
- `store.rebootNeeded`: a notice that a changed parameter only takes effect after a reboot, with a button that opens the same reboot question;
  disabled while armed.

### 3.7 No list
- Not attached: ask the pilot to connect to a vehicle.
- Attached but no parameters: the text of 3.4, with an activity indicator while downloading.

### 3.8 Heartbeat lost, replay, demo
- The screen does not react to a lost heartbeat itself: the last values stay readable, and the store reports "no answer" after its retries.
- In replay and demo the store and `CommandCenter` refuse every write and command and give the reason. The screen must show it, not hide it.

## 4. Fixed names
- Accessibility identifiers: `params.lock` (the lock panel, as a container whose buttons stay reachable), `params.groupMenu` (the prefix menu
  in compact windows).
- `ParamDocsBar` brings its own identifiers (`paramdocs.download`, `paramdocs.attribution`).
- Search field text, looked up by `test_C4_paramEditorListsAndBitmask`: `Search name or description`.
- The same test taps the static text that equals the parameter name (`FRAME_CLASS`, `ARMING_CHECK`), so the name must stay its own static text
  element in the row.
- Button texts named in the tester guide (T8) and `testing/GUI_ROUND1_MAC_CHECKS.md`: `Unlock Pro mode`, `Back to Novice Academy`.
- Launch hook: `-MPScreen params` (or `config`) opens the screen; handled in `RootView`.
- UserDefaults: none of its own. The pilot level is `pilot.novice`, owned by `PilotSettings`.
- Files: `Documents/params/*.param`, written by the store.

## 5. Window sizes, theme, redraw
- `window.isCompact` false: the prefix filter is a list beside the parameters. `isCompact` true: it becomes a menu next to the quick filters,
  using the same selection, and the four tool buttons show icons only (`IconOnlyWhenNarrow`; the words stay as accessibility names) (FA-01).
- Must work without clipped controls at 1180x820, 820x1100, 700x600 and 590x820 (`test_otherScreens_everySize`). The quick filters may scroll
  sideways. For the rows and headings see 3.3.
- Wrap the prefix menu in `Steady`, with everything it shows in the key (BUG-040: a menu rebuilt while open loses taps).
- A vehicle has about 1400 parameters. Use a lazy list, and do not count each prefix again for every row or redraw.
- Observe `VehicleModel` for `armed` only; never `FastTelemetry` or `LinkManager` (BUG-037, BUG-040).
- Text in accent colours uses the theme's readable variants (`skyText`, `greenText`, `amberText`, `redText`), so it works in the daylight theme.
- Plain buttons need `contentShape(Rectangle())` on the label (BUG-042).

## 6. Sources
mavlink.io, Parameter Protocol (PARAM_REQUEST_LIST, PARAM_VALUE, PARAM_SET) and `common.xml` MAV_CMD 246; ardupilot.org parameter reference;
Apple documentation for `fileImporter` and security-scoped URLs.

## 7. Free choices
Column headings and order, whether there are columns at all, wording, icons, sizes, colours, order of the tools, extra quick filters.

## 8. Open points
- Review AR-20 suggests "Switch to Pro mode", so that App Review does not take "Unlock" for a paid unlock. The lead decides; the tester guide
  and the Mac check list change with it.
