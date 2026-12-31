# B-7 Tools: App/UI/LogReviewView.swift

Opens a downloaded DataFlash `.bin` log on the iPad: graph, flight modes, parameters. The old file cited Mission Planner; this spec replaces it.
The parser is `DataFlashLog` in MAVLinkKit ([DataFlash.md](DataFlash.md)). Nothing here talks to the vehicle.

## 1. Interface
`struct LogReviewPicker: View { init() }`, shown as a sheet by the DataFlash logs page of `SetupView.swift`. It brings its own `NavigationStack`. No environment objects. The page for one log is internal to this file.

## 2. Log list
- Lists the `.bin` files (any case) of `DocumentsStore.shared.tlogs` / `dataflash`, that is *Files > Possum Pilot > logs > dataflash*, where `LogStore` saves downloads. Creates the folder if it is missing. Hidden files are left out.
- Sorted by file name, descending (downloaded logs normally start with the date, so the newest comes first). Name and size for each. Updated when the page appears and with a refresh control.
- Empty: says that there is no log and how to get one (download it, copy it with the Files app, or open one).
- Opens a file from anywhere through the system file importer: `.bin`, and any data file, because iOS has no known type for `.bin`. Such a file needs security-scoped access while it is read, and the access must be given back in every case.
- Choosing a file opens its page. A cancelled import does nothing.

## 3. One log
- **Loading** off the main thread with a progress sign and the file name; logs can be 100 MB, so read them memory-mapped. Leaving the page during loading must be harmless.
- **Failure**: say that the log could not be read, with the reason from the error (`DataFlashError` has a readable description). No crash for any file content.
- **Summary**: number of message types, number of records, duration in seconds (never negative), and the number of skipped bytes when it is above 0, because then the file is damaged.
- **Graph**: choose a message type (`messageNames`, each with its record count), then one or more of its numeric fields (`columns(of:)`); at least four at the same time, with a limit that is told to the user. Another message type clears the choice.
  Start with `ATT` if the log has it, else with the first type.
  - Points: `values(message:column:)` reduced with `DataFlashLog.downsample` (about 2000 points for each line, which keeps spikes). Non-finite values are left out; they must not reach the chart.
  - Time axis: seconds since `startTime`. A message without a time column gives record numbers instead: then label the axis so and do not subtract the start time.
  - Every line has a legend entry `<message>.<field>`. Prompts when nothing is chosen.
- **Flight modes**: `modeChanges` in order: name, start in seconds since the log start, and how long it lasted (until the next change, or the end of the log; never negative). Says so when the log has none.
- **Parameters**: name and value (`parameters`), sorted by name, with a search that ignores case and matches any part. Whole numbers without decimals, others in short form; must be safe for NaN, infinity and huge values. Says so when the log has none.

## 4. Fixed names
- Launch hook `MPOpenLogReview` (Bool) through `LaunchHook.bool`, debug builds only (AR-15, FA-05): about 1 s after the list appears, open the first log if none is open. `SetupView.swift` reads the same hook to open the sheet.
  `scripts/sim_screenshots.sh` puts `sample.bin` into `Documents/logs/dataflash` for the screenshot `23-log-review`.
- Folder `Documents/logs/dataflash`, extension `bin`.
- No identifiers and no UserDefaults keys. The button that opens this sheet belongs to `SetupView.swift`.

## 5. Window sizes, theme, redraw
- A sheet: from about 320 pt (small window) to about 700 pt. In a narrow sheet the message list and the chart must not share the width so that the chart becomes useless; use a menu or put one above the other.
- Lists use `.gcsFormStyle()` (declared in `SetupView.swift`); the chart must be readable in both themes. Swift Charts (iOS 16 API only).
- The page depends on no live object, so telemetry does not redraw it.
- No grouping separators in record counts (BUG-036). Tap area on the whole field button (BUG-042).

## 6. Sources
ArduPilot wiki "Downloading and Analyzing Data Logs" and the onboard message log list; Apple: Swift Charts, `fileImporter`, `startAccessingSecurityScopedResource`.

## 7. Tests
UI `test_SC15_dataflashReview`; the parser has unit tests and `probe:dataflash_fuzz`; fixture `Packages/MAVLinkKit/Tests/MAVLinkKitTests/Fixtures/sample.bin`.

## 8. Free choices
How the three parts are arranged and named, the number of fields above four, colours of the lines, zooming, a close button for the sheet (recommended: the old one had none), mode changes drawn in the graph.

## 9. Open points
1. `DataFlashLog` names modes with the Copter table for every vehicle, so the modes of a Rover, Plane or Sub log have wrong names. To correct it, MAVLinkKit must find the firmware (first `MSG` text). Until then: show the mode number too when the log is not from a Copter.
2. The old page subtracted the start time also from record numbers (messages without a time column). Section 3 corrects that.
