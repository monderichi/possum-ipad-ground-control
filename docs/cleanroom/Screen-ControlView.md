# B-7 Tools: App/Control/ControlView.swift and App/UI/JoystickView.swift

The *Control* drawer: drive an ArduSub or ArduRover vehicle with a game controller or with two on-screen sticks. The old files cited Mission Planner; this spec replaces them.
All sending, shaping and safety logic is in `ManualControl` ([App-ManualControl.md](App-ManualControl.md)); these files are only its screen.

## 1. Interface
```
struct ControlView: View { init() }      // FlyDrawer.swift, inside a vertical ScrollView with 14 pt side padding
struct JoystickPad: View {               // JoystickView.swift; only ControlView uses it
    init(value: Binding<CGPoint>, title: String, size: CGFloat = 150)
}
```
Environment: `ManualControl`, `VehicleModel`. Members used: `enabled`, `setEnabled(_:)`, `gain`, `leftStick`, `rightStick`, `gamepadName`, `useGamepad`, `usingGamepad`, `frame`, `ManualControl.kind(vehicleType:)`.

## 2. Purpose and content
- Vehicle is neither Sub nor Rover/Boat (`kind` = `.unsupported`): only a text that manual control is for ArduSub and ArduRover. **No switch, no sticks**: a copter or plane is never driven from here.
- Otherwise:
  1. the switch that turns manual control on, and a line that says whether frames are being sent. While on, the line has a warning colour and says that it turns off by itself when the link drops;
     while off, it says that nothing is sent and that it must be switched on in every session;
  2. if a game controller is connected: its name and a switch to use it or the on-screen sticks; and which source is active now;
  3. the gain, 10 % to 100 %, shown in percent;
  4. live bars for the axes, and 16 button indicators;
  5. the two sticks, only while the on-screen source is active.

## 3. Behaviour
### 3.1 Switch
- Turn on and off only with `manual.setEnabled`; show `manual.enabled`. If the request is refused, the switch shows off again.
- Turning on is disabled while `vehicle.heartbeatAlive` is false. Turning off is never blocked.
- Opt-in per session: never store it, never switch it on automatically, also not after the link returns. `ManualControl` turns it off on loss of heartbeat or link, change of vehicle type, Disconnect
  and when the app leaves the foreground, and sends one neutral frame. The screen must show that at once.
- In demo and replay `ManualControl` refuses (the link does not count as active). Say so instead of a switch that does nothing.
- What goes out is MANUAL_CONTROL (message 69) at 10 Hz (`ManualControl.rate`). This screen itself sends nothing.

### 3.2 Axes (from `manual.frame`, values as sent)
| Vehicle | Bars |
|---|---|
| Sub | x forward, y lateral, r yaw: -1000 to 1000, centre 0. z heave: 0 to 1000, **centre 500** |
| Rover, Boat | z throttle, y steering: -1000 to 1000, centre 0 |

A bar starts in the middle and shows sign and size, with the number beside it, no grouping separator. It must not draw outside its track for any value. The bars move also while control is off, so that the pilot can
check sticks and gain first. Button indicator n is lit when bit n of `frame.buttons` is set (0 to 15).

### 3.3 Sticks
- Left stick writes `manual.leftStick`: Sub up/down and yaw, Rover throttle. Right stick writes `manual.rightStick`: Sub forward and lateral, Rover steering. Titles say so.
- Value: x to the right and **y up** are positive, each -1 to 1, limited to the unit circle (outside the circle: same direction, length 1). Always finite, also for a size of 0.
- The value follows the finger from the first touch, relative to the centre of the pad. **On release it is (0, 0) at once.**
- It must also be (0, 0) when the touch is cancelled, and when the pad leaves the screen (drawer closed, source changed, vehicle changed). Otherwise `ManualControl` goes on sending the last deflection 10 times a
  second with nobody touching the stick.
- Both sticks work at the same time, and dragging a stick never scrolls the drawer.
- `size` is the diameter; the knob stays inside the circle.

### 3.4 Gain and source
`manual.gain` 0.1 to 1.0; `ManualControl` clamps and stores it. `manual.useGamepad` is stored there too.

## 4. Fixed names
- UserDefaults, written by `ManualControl` only: `manual.gain`, `manual.useGamepad`. Tests and screenshots start the app with `-manual.useGamepad NO`; the sticks must then be visible.
- `-MPTab control` opens the drawer (`FlyScreen`). No launch hook and no identifier in these files.
- The number of a value must be readable by VoiceOver (bar title and value as one element). The sticks need labels.

## 5. Window sizes, theme, redraw
- As low as possible, so that the map stays visible (user feedback, 2026-12-29): sticks of 120 pt, the values between them in a wide window.
- 310 pt width up: if two sticks don't fit side by side, make them smaller; never put one below the other, because they are used with two thumbs. The 16 indicators may wrap.
- The switch must be reachable without scrolling when the drawer opens (it is 160 to 420 pt high).
- `frame` changes 10 times a second. Observing `ManualControl` is right here; do not observe `FastTelemetry`.
- Both themes from `\.gcsTheme`.

## 6. Sources
`https://mavlink.io/en/messages/common.html#MANUAL_CONTROL`; ArduSub documentation on joystick control; ArduRover documentation; Apple: `DragGesture`, `GestureState`, GameController.

## 7. Tests
UI `test_SR5_roverControlTab`; harness `manual_control_rover`, `manual_control_sub`, `manual_control_copter`, `sitl_rover_manual`, `sitl_sub_manual`. Screenshots `34-rover-control`, `41-sub-control`.

## 8. Free choices
Look of the sticks, bars and indicators, wording, order below the switch.

## 9. Open points
1. New against the old files: the stick goes to the centre when the pad disappears or the touch is cancelled. The old pad did it only at a normal release.
2. Control stays on when the drawer is closed (useful with a game controller), and nothing outside the drawer shows it. Decide: a sign on the Fly screen, or switch off when the drawer closes with on-screen sticks.
3. Never tried on a real rover or submarine.
