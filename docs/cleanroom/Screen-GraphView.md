# B-7 Display: App/UI/GraphView.swift

The target is a live graph of selected telemetry values, modelled on Mission Planner's tuning graph.

Role: a drawer page on the Fly screen. It only displays; sampling and storage are in `App/Vehicle/TelemetryHistory.swift`. It sends nothing to a vehicle.

## 1. Interface

`GraphView()`, used by `App/UI/FlyDrawer.swift` in the Graph drawer (without extra padding, height 160...420 pt).

Environment available: `TelemetryHistory` (object), `\.gcsTheme`, `\.gcsWindow`.
Members it needs: `selected`, `isSelected(_:)`, `toggle(_:)`, `samples(for:)`, `revision`, `paused`, `clear()`, `windowSeconds` (120), `maxSelected` (6); `TelemetryCatalogue.all` and `def(_:)`.

## 2. What the pilot can do

- **Choose series**: a menu with every entry of `TelemetryCatalogue.all`, name and unit (no empty brackets when there is no unit), the selected ones ticked. Tapping toggles one. Show how many are selected and that six is the maximum; at the
  maximum the model ignores further choices, so make that visible (for instance by disabling the others).
- **Normalise**: a switch, off at first and not stored. On, every series is scaled to 0...1 between its own smallest and largest value in the window, so that values of different size can be compared. A constant series must not divide by zero; it is drawn as a flat line.
- **Pause and resume** (`history.paused`): while paused no samples are taken and the picture stands still, also when the view is redrawn for another reason.
- **Clear**: empties all samples at once.

## 3. The chart

- One line per selected series over the last 120 s. Time runs left to right, "now" is at the right edge; the time axis always spans the whole window, so the scale does not change while data comes in.
- Every series can be told apart by colour, with a legend that names it. The colour of a series does not change with each new sample.
- Skip non-finite samples, in the drawing and in the smallest and largest value (BUG-003). A gap is better than a wrong line.
- Without data: say either that no series is chosen or that data is awaited. Never an empty frame.
- Selected series without samples yet do not prevent the others from being drawn.

## 4. Behaviour of the model to know about

- Samples arrive at 5 Hz for each selected series; `revision` increases with each one and is the signal to redraw. Up to 6 x 600 points: drawing must stay cheap (thin out if needed). Do not observe `VehicleModel` or `FastTelemetry`.
- The selection is stored by the model under `graph.series`; the view writes no defaults.
- Pausing also stops the diagnostic samples that the agent report uses, so do not pause automatically.
- On a lost link the model keeps sampling the last known values; the flight display carries the warning.

## 5. Redraw and touch

- BUG-040: the series menu is open while the graph redraws 5 times a second, and taps got lost. Wrap it in `Steady(key:)` with `.equatable()`; the key must hold the selected series.
- Tap areas as in `Theme.swift` (`.contentShape` on plain buttons, BUG-042).

## 6. Fixed names
Accessibility labels `Pause` / `Resume` (following the state) and `Clear graph` on the two icon buttons. No identifiers, keys or launch hooks of its own; `-MPTab graph` opens the page through `FlyScreen`. `test_SC12_graph` opens it and checks that the app keeps running.

## 7. Looks
Controls in one row that also fits a drawer of about 230 pt (icons only, or wrapping); the chart takes the remaining height and stays usable at 160 pt drawer height. Both themes; axis text and grid readable on the panel.

## 8. Sources
Apple: Swift Charts (`Chart`, `LineMark`, `chartXScale`, `chartForegroundStyleScale`; iOS 16). [App-TelemetryHistory.md](App-TelemetryHistory.md).

## 9. Free choices
Colours, line style, axes and grid, place of legend and controls, icons, wording, grouping of the menu, showing the latest value in the legend.

## Open points
None.
