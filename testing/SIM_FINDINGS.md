# iPad simulator findings (iPad Pro 13-inch M5, iOS 27.2, landscape, fake copter TCP 5810)
- SIM-1 Fly: Speed & Altitude card clips "Apply altitude" button at the bottom.
- SIM-2 Fly: "Follow: ON", ARM, TAKEOFF, RTL dock buttons render faded/low-contrast text (unreadable).
- SIM-3 Fly: PFD card covers Apple Maps logo + "Legal" link (bottom-left); MapKit attribution must stay visible.
- SIM-4 Params: action column wraps "REBOOT" badge and "Write" button mid-word on reboot-required rows.
- SIM-5 Plan: "+ Takeoff" / "+ Grid" buttons wrap mid-word ("Takeof f").
- SIM-6 HUD: pitch-ladder lines run through "DISARMED"/"Stabilize" text (cosmetic); heading-tape edge labels clipped (NE->"E", SE->"S").
- OK: Setup (pre-arm & sensors), Params (400 synced), Novice Academy, Plan render and connect.
- SIM-2 cause: DockButtonBody fills tinted buttons with tint.opacity(0.22) only (no opaque base) -> unreadable over bright satellite map; DISARM is the worst case (safety). FlyDock.swift:204.
- SIM-7 Setup armed banner "Disarm…" opens its confirmationDialog as a popover anchored mid-left, far from the button (cosmetic).
- SIM-8 "! Pre-Arm" pill stays amber while ARMED (stale state?) - check.
- OK G9: armed banner + write controls disabled; Disarm asks for confirmation.
- OK arm via slide-to-confirm; "Arm/disarm: accepted".
- SIM-8 detail: PrearmPill (`App/UI/RootView.swift:~400`) shows "!" (amber) whenever bit 28 (MAV_SYS_STATUS_PREARM_CHECK) is not healthy, even when the
  bit is not *present* (PX4, older firmware, the fake drone): show a neutral "Pre-Arm ?" state when `sensorsPresent & (1<<28) == 0`.
- SIM-3 detail: on the Fly screen the HUD card (bottom-left) covers MKMapView's Apple Maps logo + "Legal" link. Move it with
  MKMapView.layoutMargins (left = HUD card width + 12 when the HUD card is shown, bottom above the Fly tab bar), keep it visible.

## Status after the fixes (branch prod_fixes, re-checked in the iPad Pro 13" simulator)
| ID | Status |
|---|---|
| SIM-1 | FIXED: full card incl. "Apply altitude" + "sent in GUIDED only" note visible |
| SIM-2 | FIXED: ARM/DISARM, TAKEOFF, RTL, Follow readable over satellite imagery (opaque panel base under the tint) |
| SIM-3 | FIXED: Apple Maps logo + Legal visible right of the HUD card (MKMapView.layoutMargins) |
| SIM-4 | FIXED: REBOOT badge + Write on one line |
| SIM-5 | FIXED: Plan generators never truncate/wrap; two-row fallback with Clear on its own line |
| SIM-6 | FIXED: state/mode text on dark capsules; clipped heading-tape edge labels skipped |
| SIM-7 | OPEN (cosmetic): confirmationDialog popover anchor on the Setup armed banner |
| SIM-8 | FIXED: neutral "? Pre-Arm" when bit 28 is not reported; label kept short so the top bar keeps its full layout |
| SIM-9 | FIXED: "Modifying state during view update" (logged once per launch in every UI test): MapCanvas regionDidChange wrote the parent @State synchronously during updateUIView (Follow recentre on connect). Callback deferred to the next main-loop turn; 2 → 0 warnings per connected launch, 0 on a full tab walk |
| SIM-10 | FIXED (`App/UI/DecimalInput.swift`, all 14 numeric fields; sim: "1.64" stays 1.64): numeric TextFields parse with the device locale (`format: .number`): with a locale whose grouping separator is "." (e.g. Greek), "1.64" typed on a hardware keyboard becomes 164 (100x). BUG-018's confirmation caught it on the battery page, most fields have no such guard. Fix: one shared locale-tolerant decimal format (accept "," or "." as the decimal mark, reject grouping) for every numeric field |
| Z6 UI test | test issue: on Catalyst the BUG-018 alert is not reported as `alerts`/`sheets`; the alert works on iPad (sim, "+904 %"). Test should look for the "Large calibration change" title |
| longSession UI test | at the end of 30 min the window was unreachable (no crash report); likely display sleep during the idle run. Re-run with the display awake |
| G1 | NOT RUN: the 11-inch (1180×820) simulator needs the user's device-access approval |
