# B-7 Display: App/UI/HUDView.swift

The target is a flight display that was modelled on Mission Planner's; this spec describes a new one from general aviation practice.

Role: a pure drawing view. It gets numbers and flags, shows attitude, heading, speeds, height, state and warnings, and owns no state,
no telemetry objects and no timers. [Screen-HUDCard.md](Screen-HUDCard.md) feeds it with live data.

## 1. Interface

| Declaration | Used by |
|---|---|
| `HUDView(roll:pitch:heading:airspeed:groundspeed:altitude:climbRate:armed:mode:linkAlive:)`: seven `Double`, `Bool`, `String`, `Bool`, in this order, internal access | `App/UI/NoviceAcademyView.swift` (horizon trainer, all speeds and heights 0, `mode: "STABILIZE"`, `linkAlive: true`, framed 240 pt high and as wide as the page) |

Everything below that is not in this call (attitude stale, sub mode and depth, leak, warning and its severity, corner radius, camera
behind) is passed only by `HUDCardBody`, which the same engineer writes. These inputs must be **optional with safe defaults**, so that
the call above keeps compiling. Defaults: not stale, not a sub, no leak, no warning, nothing behind the display, and a moderately
rounded corner (the trainer relies on the default; the card clips its own corners and wants none).

Units and signs of the inputs:

| Input | Unit | Sign |
|---|---|---|
| roll | degrees | positive = right wing down |
| pitch | degrees | positive = nose up |
| heading | degrees | 0 = north, clockwise |
| airspeed, ground speed | m/s | |
| altitude | m | relative to home, positive up |
| climb rate | m/s | positive up |
| depth | m | **positive down**, 0 at the surface |

The view reads no environment object and must work without any.

## 2. What the pilot sees

An electronic attitude indicator as in light aircraft, seen from the cockpit:

- **Artificial horizon.** The aircraft symbol stays fixed in the centre; the world moves. Nose up moves the horizon line down, nose down
  moves it up, by an amount proportional to pitch. In a right bank the horizon turns counter-clockwise on the screen (its right end
  goes up). Pitch displacement is measured at right angles to the horizon line, also in a bank.
- **Sky blue above, ground brown below.** The trainer text in the Academy names these two colours.
- **Pitch ladder**: lines parallel to the horizon with their angle in degrees at regular intervals, nose-up and nose-down side
  distinguishable, moving with the horizon. It covers the whole -90...90 range, so that a steep attitude still shows a number when the
  horizon has left the display.
- **Bank scale** with an index from which the bank angle and its side can be read, up to at least 60 degrees each way.
  Scale and index must agree with the horizon. Beyond the end of the scale the horizon keeps turning (inverted flight shows inverted).
- **Heading tape** with cardinal points, plus the current heading as a three-digit number 000...359.
- **Ground speed** (main value) and **airspeed**, in m/s, one decimal, each clearly named.
- **Altitude** in m with one decimal, and **vertical speed** in m/s with one decimal and an explicit + or - sign.
- **Armed or disarmed**, and the **flight mode name**. Armed is the alarming one of the two.
- **Banners** (section 4).

### Sub mode
The height value becomes the depth and is named as depth, so it cannot be mistaken for altitude. It is shown as a height relative to
the surface: **negative under water** (depth 3.4 m reads `-3.4`), positive when the vehicle is above the surface. Do not force the sign: a sub
lifted out of the water must not look submerged. Below 5 cm show `0.0`, never `-0.0`.

## 3. Bad and extreme numbers

BUG-003: one ATTITUDE packet with NaN crashed the app in flight, because a floating-point value was turned into an integer in this view.
`VehicleModel` now drops such values, but the display must be safe on its own:

- No value of any input may trap: NaN, infinities, 1e40, negative and larger than 360 degree headings. This covers drawing (geometry, tape and ladder
  ranges, rotation) as well as text. Work per redraw must be bounded whatever the input is.
- Never build geometry or a rotation from a non-finite number.
- Reduce the heading to 0..<360 before use, **after rounding too** (359.7 reads 000, not 360).
- Never print "nan" or "inf": use a dash for that value.
- Numbers are machine values: `.` as decimal mark, no grouping separators (BUG-036: "1.500" was read as 1.5).

## 4. Warnings

| Condition | Shown | Accessibility |
|---|---|---|
| link not alive | `NO HEARTBEAT`, red | identifier `banner.noHeartbeat`, label `NO HEARTBEAT` |
| link alive, attitude stale | that there is no attitude data, so the horizon is not live; amber or orange | identifier `banner.noAttitude`, label `NO ATTITUDE DATA` |
| a warning text is given | the text, unchanged; red when critical, amber or orange when not | identifier `banner.warning`, label = the text |
| leak detected (sub) | that a leak was detected, red | readable by VoiceOver; the map has its own `banner.leak` with the Clear button |

- **NO HEARTBEAT and the attitude warning exclude each other**; the lost heartbeat wins. Reason for the first (BUG-001): after a failed link the
  last attitude, mode and armed state stay in the model and look live. The old values may remain visible (also dimmed) only together with
  this banner. The caller decides what "alive" means; this view shows no heartbeat warning in the trainer.
- **Reason for the second**: heartbeats can arrive while ATTITUDE does not (seen on narrow links); a frozen level horizon is the most dangerous
  picture this display can show. Do not freeze silently, do not extrapolate, do not return to level.
- **BUG-008**: low battery, failsafe, fence and EKF warnings must be visible with speech switched off. The text can be a whole STATUSTEXT in capitals
  (50 characters or more): wrap or shrink it, do not cut it to an unreadable stub.
- TEST-031: text drawn inside a `Canvas` is invisible to VoiceOver and XCUITest. The three identifiers must be on **real, separate accessibility elements**
  that exist only while their condition holds. `testing/sim/UITests/PiLinkUITests.swift` treats the mere existence of
  `banner.noHeartbeat` as a lost link, and `test_BUG008_criticalBatteryVisible` looks for the warning's words in any label.
- All banners that can occur together (heartbeat or attitude, warning, leak) stay legible at once, inside the display, at 348 x 150 pt too. None may hide
  another or the armed state.

## 5. Over the camera picture

`App/UI/CameraViews.swift` (`CameraHUD`, not a target) stacks: black, the video, this display, then its own overlays. While the picture is
live the display is told so. Then:

- No sky, no ground, no opaque background: the video shows through. Everything else stays: horizon line, ladder, scales, numbers, banners.
- A light overall shade is allowed so that light lines stay readable over a bright sky, at most about 20 % black. `CameraUITests` measures the screen: with a test
  picture that is half green, half magenta, each colour must still be found, clearly saturated, on more than 20 % of the display. Keep the opaque parts small.
- Lines and text must be readable over any picture, bright or dark (outline, shadow or a dark plate).
- When the picture stops or is over 2 s late, the caller withdraws the flag and the drawn sky and ground are back at once, without a transition that leaves
  the display empty.
- Without a picture, less than 5 % of the display may be clearly green or clearly magenta (same tests, "no picture on screen").
- The camera overlays cover two corners: a status chip bottom left (8 pt inset, about 110 x 25 pt) and a 44 x 36 pt button bottom right (6 pt inset).
  Put nothing there that the pilot needs.
- A lost heartbeat does not stop the video, which can come over another path. The banner must therefore be as visible over live video as over the drawn horizon.

## 6. Sizes and readability

- Must work at 348 x 206 pt (Fly card), 348 x 150 pt (window lower than 700 pt) and about 500...1000 x 240 pt (trainer). Fill the frame that is given; clip to it.
- SIM-6, two readability findings: ladder lines ran through the armed and mode text, so that text needs a dark plate or a zone the ladder does not enter; and
  tape labels were cut at the edge ("NE" read as "E", which is a wrong heading), so a label that does not fit completely is left out.
- The horizon and ladder must not run through the heading tape.
- Long mode names shrink or are shortened instead of leaving their plate.
- The display keeps its own cockpit colours in both app themes; it does not follow the daylight theme.

## 7. Accessibility

The drawing itself is one element labelled `Artificial horizon: roll R, pitch P, heading H` with whole degrees (rounded, limited to
±1,000,000, non-finite as 0; the harness probes `hud_label_nan` and `hud_label_huge` mirror this arithmetic). The label must be on the
drawing only, so that it does not swallow the banner elements.

## 8. Redraw rules

- Inputs change at up to 10 Hz (4 Hz on narrow links). Redraw only when an input changes: no timeline, timer, or animation that keeps
  running (BUG-037: 48 % CPU, mostly redraws; a pulse animation elsewhere kept the screen redrawing while invisible).
- One drawing pass (for instance a SwiftUI `Canvas`) instead of a view per line.

## 9. Sources
FAA Instrument Flying Handbook and Pilot's Handbook of Aeronautical Knowledge (attitude indicator, bank scale, heading indicator);
MAVLink common.xml ATTITUDE and VFR_HUD (mavlink.io/en/messages/common.html); Apple: SwiftUI `Canvas`, accessibility modifiers.

## 10. Free choices
Degrees per point, ladder, tape and bank tick spacing, line lengths and weights, the shape of the aircraft symbol and of the bank index (sky or ground
pointer), whether speed and height are tapes or boxes and where they sit, where armed state, mode and banners sit, exact shades, fonts, plates, and all wording not fixed above.
Design these from the sources; do not try to reproduce another ground station.

## Open points
- `NoviceAcademyView` (not a target of this group) says "If the horizon line tilts right, the drone is banking right". On a conventional horizon the line's right end goes *up* in
  a right bank. The display is right; the lead should reword the sentence.
- Before the first vehicle the caller has "not armed" and mode "—". Showing DISARMED for no vehicle is a claim the app cannot make. A neutral state is recommended; it needs one more optional input.
