# Screen: App/UI/RootView.swift

Target: `App/UI/RootView.swift`, the app's top-level window (its old header names Mission Planner's main window as the model).
It holds the top bar, shows one of five screens below it, shows the replay bar while a log is played, and decides what a pilot sees
first after launch. It sends one kind of command to the vehicle: a flight mode change.

## 1. Interface

| Declaration | Used by |
|---|---|
| `struct RootView: View`, created as `RootView(link: link)` with a `LinkManager` | `App/PossumPilotApp.swift` |

No other file uses anything else from this file; every other type in it is private to the new file. `PossumPilotApp` puts these objects in the
environment: `LinkManager`, `VehicleModel`, `FastTelemetry`, `ParameterStore`, `CommandCenter`, `MissionStore`, `CalibrationStore`,
`ReplayController`, `SpeechAlerts`, `LogStore`, `TelemetryHistory`, `MessageInspector`, `ManualControl`.

Interfaces it needs:
- `LinkManager`: `state` (`isActive`, `description`, the cases), `backupStatus` (`BackupLinkStatus` and its `text`), `linkQualityPct`, `isReplaying`, `isDemo`,
  `connect(kind:host:port:bleDevice:backup:)`, `disconnect()`, `vehicle`, `speech`
- `VehicleModel`: `systemID`, `heartbeatAlive`, `vehicleType`, `vehicleTypeName`, `customMode`, `modeName`, `armed`, `sensorsPresent`, `sensorsHealthy`, `gpsFixType`,
  `satellites`, `hdop`, `batteryVoltage`, `batteryRemaining`
- `CommandCenter`: `isAttached`, `setMode(_:name:)`; `ArduPilotModes.table(for:)`; `MAVType`
- `ReplayController`: `loaded`, `playing`, `playPause()`, `position` (0...1), `seek(to:)`, `elapsed`, `duration`, `speed`, `fileName`
- `SpeechAlerts.enabled`; `PilotSettings.shared` (`novice`, `beginnerCap`, `capAltitude`, `capSpeed`); `AppNavigation.shared.requestedSetupPage`
- `NFZFlyMonitor.shared.start(vehicle:speech:)`; `LaunchHook`; `Steady`
- `GCSTheme`, `GCSAccent`, `gcsPill`, `gcsPanel`, `gcsCard`, `GCSButtonStyle`, `\.gcsTheme`; `GCSWindow`, `\.gcsWindow`, `WindowSizeRestrictor`, `WindowTooSmallView`
- Views it shows: `FlyScreen(onOpenNovice:onOpenAutoTune:)`, `PlanView()`, `SetupView()`, `ParametersView(onOpenNovice:)`,
  `NoviceAcademyView(onOpenFly:initialTab:)` (tab type `NoviceAcademyView.Tab`), `ConnectView()`, `DiagnosticsView()`, `SplashOverlay(onFinish:)` with
  `SplashOverlay.shouldSkip`, `SafetyNoticeView(onAccept:)`

**"Live"** below means: `systemID` is known and `heartbeatAlive` is true.

## 2. Purpose and content

### 2.1 Window
From top to bottom: the top bar, the chosen screen (takes all remaining space), and the replay bar (only while a log or the demo is played).
Above those, when needed: the "window too small" cover, and above everything the splash.

Five screens, in this order: Fly, Plan, Setup, Params, Novice. The app starts on Fly.
- Fly can ask for the Novice screen on its guide tab (`.guide`) or on its AutoTune tab (`.autotune`).
- Params can ask for the Novice screen on its guide tab.
- Novice can ask for Fly. That request also turns Novice mode on (`PilotSettings.shared.novice = true`), so a beginner never lands there uncapped.

### 2.2 Top bar
Left to right: link pill, Novice badge, mode pill, arm pill, pre-arm pill; the five screen buttons; telemetry strip, voice switch, diagnostics button,
pilot menu. The mode pill and *Fly* must stay in the left part, because the narrowest bar scrolls sideways and both must be reachable without scrolling (section 5).

| Element | Shows | Action |
|---|---|---|
| Link pill | A status dot and the link text (3.3), or an invitation to connect | Opens the Connect sheet |
| Novice badge | Only in Novice mode: a green safety badge | none |
| Mode pill | Vehicle family (without the "Ardu" prefix) and mode name; "—" when not live | Opens the mode grid (3.4) |
| Arm pill | Armed (red, pulsing), disarmed (green), "—" when not live (neutral) | none: arming is never possible from the bar |
| Pre-arm pill | Four states (3.5) | Opens Setup on the pre-arm page |
| Screen buttons | One joined group, current screen highlighted. Novice has its own green accent. Params looks locked (dimmed, lock symbol) in Novice mode but can be tapped: the Params screen itself explains the lock | Switches screen |
| Telemetry strip | GPS: fix type, satellites, HDOP (1 decimal). Battery: volts (1 decimal), percent when known | none |
| Voice switch | Speech alerts on or off | Toggles `SpeechAlerts.enabled` |
| Diagnostics button | An "i" | Opens `DiagnosticsView` as a sheet |
| Pilot menu | Pilot level; its symbol tells Novice from Pro | See 3.6 |

### 2.3 Replay bar
Play/pause, elapsed time, a position slider, total time, playback speed, the file name (one line, shortened) or the demo badge, and Stop.

## 3. Behaviour

### 3.1 Launch order
1. The splash shows first, unless `SplashOverlay.shouldSkip` says no (test launches).
2. When the splash ends, or at once when it is skipped: if the safety notice is due, show it full screen. Otherwise, if no link is active, open the Connect sheet.
3. When the pilot accepts the notice: store the acceptance, close the notice, and about 0.4 s later open the Connect sheet if no link is active. **Reason:** two
   modal presentations at the same moment make iPadOS drop one of them, so the splash, the notice and the sheet must follow each other.
4. The notice is due until it was accepted once (`safety.ack.v1`). **AR-09** (App Review guideline 1.4, physical harm): every new user reads it before anything can
   be connected, so there is no way around it in a release build. In debug builds it shows only with `-MPShowSafety YES`, so UI tests and the screenshot script are not blocked.
5. An automatic connection by launch hook (3.8) shows neither notice nor sheet.

When the window first appears, start `NFZFlyMonitor` with the link's vehicle and speech objects. Without it there is no no-fly-zone warning on Fly at all.

### 3.2 Values without a live vehicle
**BUG-001, BUG-012 (safety):** after a link failure or Disconnect the bar went on showing ARMED, the mode and the battery of the last vehicle as if they were current.
So the mode, arm, pre-arm, GPS and battery elements show "—" (pre-arm: unknown) in neutral colours whenever the vehicle is not live, whatever the
state of the transport. The pilot must never see an old value in the bar.

### 3.3 Link pill
- No active link (disconnected or failed): invitation to connect, neutral colour.
- Active link: `state.description`, shortened in the middle when it is too long. In the full bar, add the link quality in whole percent when the vehicle's heartbeat is
  alive and `linkQualityPct` is known; no figure otherwise (BUG-016: a dead link showed 100 %).
- Colour: green with a live heartbeat; amber while the link is open or connecting without a heartbeat; amber whenever the backup link carries the traffic.
- Backup link (ExpressLRS behind 4G), only while a link is active: a second symbol next to the dot tells the state without opening anything:

| `backupStatus` | Meaning for the pilot | Symbol idea, colour |
|---|---|---|
| `.off` | No backup configured | nothing |
| `.waiting` | No backup available now | struck shield, amber |
| `.ready` | Will take over | checked shield, green |
| `.unverified` | Usable, but not confirmed to be the same vehicle | checked shield, amber (must differ from ready) |
| `.inUse` | 4G failed, flying on the backup | swap arrows, amber |

- In the shorter bars, while the backup is in use and the link is open, the text is just the name of the backup radio, "ExpressLRS": the longer state text would be cut off.
- The accessibility value always holds the full state (section 4), because the visible text can be shortened.

### 3.4 Flight mode
- The pill works only with a live vehicle; otherwise it is disabled.
- It opens a popover with all modes of `ArduPilotModes.table(for:)` for this vehicle type, ordered by mode number, the current one marked, and a close button. It scrolls when there are many.
- A tap on a mode calls `CommandCenter.setMode(number, name:)` **once** and closes the popover. There is no confirmation: changing mode must be fast in an emergency.
  `CommandCenter` sends `MAV_CMD_DO_SET_MODE` (176; param1 = 1, custom mode enabled; param2 = mode number) and does the retries, acknowledgement and result text; this view never resends.
- The mode buttons are disabled while `commands.isAttached` is false. That is always so in demo and replay, where no command may leave the app.
- The pill shows the mode the vehicle *reports*, never the one asked for.
- Wanted: the open popover survives a change of bar variant. In the old file a longer mode name could switch the variant and close it (review GUI-2, note 11).

### 3.5 Pre-arm
From SYS_STATUS, bit 28 (`MAV_SYS_STATUS_PREARM_CHECK`, value 268435456):

| Condition | State |
|---|---|
| Not live | "—", neutral |
| Bit not in `sensorsPresent` | unknown ("?"), neutral. **SIM-8:** PX4 and older firmware do not report it; an amber "!" there was a false alarm |
| Present and in `sensorsHealthy` | OK, green |
| Present, not healthy | not OK, amber |

Keep the text of the unknown state as short as the others: a longer one pushed the whole bar into its compact form (SIM-8).
A tap works in every state. Set `AppNavigation.shared.requestedSetupPage` to `"prearm"`, then switch to Setup. The request is kept until Setup reads it, so it also works when Setup
does not exist yet. Do not write the launch hook key `MPSetupPage` for this (review GUI-1).

### 3.6 Pilot menu
- Voice alerts switch: only in the bar variant that has no voice button.
- Pilot level Novice or Pro, current one ticked. Sets `PilotSettings.shared.novice`.
- Beginner cap switch (`beginnerCap`), **only in Novice**; its text names the limits, 30 m and 5 m/s (`PilotSettings.capAltitude`, `capSpeed`). Other views enforce the cap; this is its only switch in the top bar.
- Appearance: dark, daylight, system; current one ticked.

### 3.7 Telemetry strip
- Fix names, short: types 0 and 1 no fix, 2 "2D", 3 "3D", 4 DGPS, 5 RTK float, 6 and above RTK. Amber below type 3.
- Battery colour by percent (**BUG-008:** low battery was only visible in a text list): 10 or less red, 20 or less amber, above green. With unknown percent (-1) show volts only, in the neutral text colour.
- Compact: satellites and volts only, without titles. VoiceOver still gets everything.

### 3.8 Launch hooks (debug builds only)
**AR-15 / FA-05** (App Review 2.5, no hidden features): a release build ignores all of them. Read them through `LaunchHook`, or inside `#if DEBUG`.

| Hook | Effect |
|---|---|
| `-MPScreen <name>` | Start screen, upper or lower case: `fly` or `data` = Fly; `plan`; `setup`; `params` or `config` = Params; `novice`. Unknown names are ignored |
| `-MPAutoConnect <kind>:<host>:<port>` | Exactly three parts, port 0...65535, and only when no link is active: connects at once. Kind `udp` = `.udpConnect`, `4g` = `.cellular4G`, anything else = `.tcp`. A malformed value is ignored and the normal launch order follows |
| `-MPBackupPort <port>` | With `MPAutoConnect`: adds `BackupLink(host: "127.0.0.1", port: <port>, localPort: 14550)`, a stand-in for the radio's Wi-Fi module |
| `-MPShowSafety YES` | Shows the safety notice in a debug build (if not accepted yet) |
| `-MPShowDiagnostics YES`, `-MPShowInspector YES` | Opens the Diagnostics sheet about 6 s after launch (the sheet itself then opens the inspector) |

### 3.9 Replay bar
- Visible exactly while `link.isReplaying`.
- Play/pause is disabled until the log is loaded.
- While the slider is dragged, the elapsed time shows the chosen moment and playback does not jump; seek **once**, on release. Then follow `position` again.
- Times as hours:minutes:seconds. Treat non-finite or negative values as 0 before converting to whole numbers (a trap would close the app).
- Speeds: a menu from 0.5× to 25× (range named in the README) that contains 1×. Values are passed to `ReplayController.speed`.
- Stop calls `link.disconnect()`. No confirmation is needed: no vehicle is connected during replay.
- **AR-02:** in the demo the badge replaces the file name for the whole demo, black on orange, so nobody takes the recorded flight for a real one.

## 4. Fixed names

Accessibility identifiers:

| Identifier | Element | Label | Value |
|---|---|---|---|
| `status.link` (TEST-031) | link pill, a button | `Link` while a link is active, else `Connect` | `state.description`; with a backup configured: `<state.description>. Backup: <backupStatus.text>` |
| `topbar.novice` | Novice badge | `Novice safe mode active` | |
| `topbar.mode` | mode pill, a button | `Flight mode` | `<vehicleTypeName>, <modeName>`, or `No vehicle` |
| `topbar.armed` | arm pill, one element | `ARMED`, `Disarmed`, or `—` | |
| `topbar.prearm` | pre-arm pill, a button | `Pre-arm OK`, `Pre-arm`, or `Pre-arm unknown` | |
| `screen.fly`, `screen.plan`, `screen.setup`, `screen.params`, `screen.novice` | screen buttons | `Fly`, `Plan`, `Setup`, `Params`, `Novice` (also when only a symbol is visible) | |
| `topbar.pilot` | pilot menu | `Pilot level: Novice` or `Pilot level: Pro` | |
| `replay.demoBadge` | demo badge | its text | |

Labels without identifier: `Voice alerts on` / `Voice alerts off`; `Diagnostics and feedback` (tapped by tests); `GPS` with value `<fix>, <n> satellites, HDOP <x.x>`; `Battery` with value
`<x.x> volts, <n> percent` or `<x.x> volts`; both `No vehicle` when not live; `Pause replay` / `Play replay`; `Replay position` (a real slider: `test_F5_replayBar` counts sliders).
A separator between values is hidden from VoiceOver.

Tests depend on: the value of `status.link` ending in `Backup: Ready` and containing `ExpressLRS backup` and `In use` after a takeover (`BackupLinkUITests`); not containing
`Disconnected` while connected (BUG-013); the mode name in `topbar.mode`; `ARMED` in the label of `topbar.armed` (`PiLinkUITests`).

Demo badge text, quoted in `docs/app-store/review_notes.md`: `DEMO · recorded simulator flight · no vehicle connected`. The Stop button is called `Stop` there too.

`UserDefaults` (AppStorage) keys:

| Key | Type, default | Meaning |
|---|---|---|
| `ui.theme` | String, `dark` | `dark`, `daylight`, `system`. The old value `light` means daylight and must also be ticked as such |
| `safety.ack.v1` | Bool, false | Safety notice accepted |

`pilot.novice`, `pilot.beginnerCap` and `speech.enabled` belong to `PilotSettings` and `SpeechAlerts`: use those objects, not the keys.

## 5. Window sizes, themes, redraw rules

**Window size (FA-01).** The window can have any size (Split View, Slide Over, Stage Manager), so nothing may assume a full-screen iPad.
- Measure the whole window here, once, and publish it as `\.gcsWindow` to everything inside. The size includes the top bar.
- Place `WindowSizeRestrictor` once in the background; it asks for the minimum window size and serves `-MPWindow`.
- While `isTooSmall`: `WindowTooSmallView` covers everything except the splash and takes all touches. No flight control below it may be reachable (`test_tooSmall_showsTheCoverAndNoControls`). The link and the current screen stay alive.
- The top bar is 52 pt high in every size (the screens' layouts count on it), its controls 36 pt.

The bar picks the richest variant that fits its real width, not one tied to a fixed window width, because mode names and the Novice badge change the needed space:
1. Full.
2. Compact: shorter labels, no HDOP, no battery percent, no vehicle family.
3. Tight: symbols only on the screen buttons and the pilot menu, only the symbol on the pre-arm pill and Novice badge, a short link pill, no telemetry strip; the voice switch moves into the pilot menu.
4. The tight bar, scrolling sideways, when even that is too wide (below about 650 pt). Never clip.

Check at 1366x1024, 1180x820, 980x740, 820x1100, 700x600 and 590x820: `topbar.mode` and `screen.fly` lie fully inside the window and can be tapped without scrolling.
The old bar needed about 1,280 pt and was clipped on both sides on an 11-inch iPad (review GUI-1).
The replay bar must keep play/pause, slider and Stop inside the window from 480 pt width on; the old one had no narrow form, so texts give way first.

**Themes.** Resolve `ui.theme` with the system colour scheme through `GCSTheme.resolve` and publish it as `\.gcsTheme`. Give it explicitly to every sheet, cover and popover opened here: a sheet does not reliably
inherit it (review GUI-2, note 13). Set the preferred colour scheme to match, and to none for *system*, so system controls follow. Both themes need readable contrast; use the theme's text accents (`greenText`, ...), not raw accents, for text.

**Redraw rules.** These keep menus usable and the processor load down; breaking them loses taps in flight.
- **BUG-040:** `RootView` receives `LinkManager` as a plain constant and must **not** observe it, nor `VehicleModel` or `FastTelemetry`. The link's byte counters change every second; when the root observed them, the whole app got its
  shared objects again, every open menu was rebuilt 1 to 2 times a second, and about 10 of 140 taps on the flight mode pickers were lost. The root may read the link inside actions only.
- **BUG-037:** no part of this file observes `FastTelemetry` (10 Hz). The bar as a whole observes neither vehicle nor link: each pill is its own small view that observes only what it shows. The replay bar's visibility also lives in its own small view.
- **Steady:** the pilot menu and the replay speed menu are system menus, so each is wrapped in `Steady(key:)` with `.equatable()`. The key holds *everything* the menu shows or captures: for the pilot menu Novice, cap, theme setting, bar variant, resolved
  dark/light, whether the voice switch is included, and speech on/off; for the speed menu the speed. A missing key entry shows an old tick.
- The arm pill's pulse exists only while armed. An invisible endless animation kept the screen redrawing while disarmed.
- **BUG-042 (safety):** every button here with the plain style needs its own `.contentShape(Rectangle())` on its label; without it iPadOS gave taps to the neighbouring button.

## 6. Sources
- MAVLink common messages: https://mavlink.io/en/messages/common.html (SYS_STATUS, `MAV_SYS_STATUS_PREARM_CHECK`, `GPS_FIX_TYPE`, `MAV_CMD_DO_SET_MODE`)
- ArduPilot, setting the mode: https://ardupilot.org/dev/docs/mavlink-get-set-flightmode.html ; pre-arm checks: https://ardupilot.org/copter/docs/common-prearm-safety-checks.html
- Apple: SwiftUI `ViewThatFits`, `Menu`, `popover`, `fullScreenCover`, `preferredColorScheme`; `UIWindowScene.sizeRestrictions`; Human Interface Guidelines, Multitasking (iPadOS)

## 7. Free choices
Visible wording, symbols, separators, spacing inside the bar, the look and size of the mode grid, wording and grouping of the pilot menu, how the telemetry strip separates its values, the pulse, the replay bar's look and the exact speed steps
(within 3.9). Which academy tab opens from the plain *Novice* button (default tab, or the one last asked for). How the variants and pills are built.

## Open points
1. **Mode change after a lost heartbeat.** If the grid is open when the heartbeat stops, its buttons still work while `commands.isAttached` is true. Specified as it was: a blind RTL may still get through on a one-way link. The lead may prefer to disable them.
2. **"System" theme on iOS 16.** Going back to *system* may not take effect until the next launch (known SwiftUI issue, review GUI-1 note 9, never checked). Test it.
3. Nothing dropped on purpose: all identifiers, labels, keys, hooks and the command of the old file are above.
