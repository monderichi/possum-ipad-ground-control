# B-7 Tools: App/UI/InspectorView.swift

Read-only list of every MAVLink message on the link with rate, count and decoded fields. The old file cited Mission Planner; this spec replaces it.

## 1. Interface
`struct InspectorView: View { init() }`, pushed by `DiagnosticsView` inside its `NavigationStack` (two places). Nothing else is used elsewhere.
Environment: `MessageInspector` ([App-MessageInspector.md](App-MessageInspector.md)): `entries` (sorted, at most 4 updates a second), `clear()`.
Decoding: `MAVLinkPacket.decode()` gives the typed message or nil; its stored properties are the fields in wire-definition order (`Mirror`, see [Messages.md](Messages.md)). `MAVString.decode` for text.

## 2. Content and behaviour
- Messages grouped by sender (system id / component id). Each row: message name, message number, rate in Hz with one decimal, count.
- Tapping a row shows or hides the fields of the **last** packet, live. The open rows stay open while the list updates; several can be open.
- Search by message name: ignores case and surrounding spaces, matches any part of the name. Empty search shows all.
- Three different empty states: nothing received yet; nothing matches the search; no decoder for this message (inside an open row).
- *Clear* forgets all entries through `clear()`. It has no confirmation, because it changes only this list. It sends nothing; the page works the same in demo and replay.
- Field values:
  - numbers in plain form; floating-point values with about 5 significant digits; NaN and infinity shown as such, never converted to an integer (packets can hold anything: `probe:fuzz_pipeline`);
  - byte arrays that are text by their field name (such as text, id, name) and hold printable ASCII before the first NUL: as quoted text; else as numbers;
  - arrays: the first few elements and how many more there are, so that a 249-byte array doesn't fill the screen.

## 3. Fixed names
- Navigation title `MAVLink Inspector`. (`DiagnosticsView` has a button with the same words, which `test_SC13_inspector` taps.)
- A static text containing the message name, such as `ATTITUDE`, must be found by the UI test: do not hide the row's text behind another accessibility label.
- `-MPShowInspector YES` is read by `DiagnosticsView` and `RootView`, not here. No identifiers, no UserDefaults keys.

## 4. Window sizes, theme, redraw
- Shown in a sheet: from about 320 pt wide. Name and rate stay readable; long values wrap.
- Page style `.gcsFormStyle()` (declared in `SetupView.swift`), title inline.
- Decode only the open rows; there can be hundreds of entries, four times a second.
- No grouping separators in numbers (BUG-036). The whole row is the tap area (BUG-042).
- Observe only `MessageInspector`.

## 5. Sources
`https://mavlink.io/en/messages/common.html`; Apple: `Mirror`, `searchable`.

## 6. Tests
UI `test_SC13_inspector`; screenshot `22-inspector`.

## 7. Free choices
Layout of rows and fields, wording, number of array elements shown, sorting inside a group, units or enum names as an extra.

## 8. Open points
None. The old rows showed count and message number with the grouping separator of the locale; section 4 corrects that.
