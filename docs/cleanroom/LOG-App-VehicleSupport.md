# Clean-room log: App vehicle-support files

- Date: 2026-12-03
- Role / model: clean-side engineer, Claude Sonnet 5.5 (`claude-sonnet-5-5`). No Swift compiler available (Windows); files were re-read by hand only.

## Inputs read
- `docs/cleanroom/README.md` and the seven specs: `App-CalibrationStore.md`, `App-ParamMetadata.md`, `App-PlannerSettings.md`, `App-SpeechAlerts.md`, `App-TelemetryHistory.md`, `App-MessageInspector.md`, `App-ManualControl.md`.
- `docs/cleanroom/App-VehicleModel.md` (section 1 interface only).
- Workspace consumers/dependencies, for call sites and APIs only: `App/Vehicle/CommandCenter.swift` (signatures of `command`, `sendOnce`, `lastResult`), `App/Vehicle/ParamDocs.swift` (`ParamDocsConverter.convert`), `Packages/MAVLinkKit/Sources/.../ArduPilotConstants.swift` (`MAVType.firmware`, `MAVSeverity`), the generated `MAV.ManualControl` / `MAV.CommandLong` structs, `MAVLinkPacket`, `testing/harness/build_harness.sh`, `testing/harness/UIKitShim/UIKit.swift`, `testing/harness/Sources/Scenarios.swift` (ManualControl scenario).
- Public sources (from knowledge, no fetches): Apple Foundation / Combine / AVFoundation / GameController / UIKit docs, mavlink.io common.xml message and command definitions, ArduPilot wiki. No Mission Planner or other GCS source; no git; nothing under the original repository path.

## Implemented
`App/Vehicle/CalibrationStore.swift`, `ParamMetadata.swift`, `PlannerSettings.swift`, `SpeechAlerts.swift`, `TelemetryHistory.swift`, `MessageInspector.swift`, `App/Control/ManualControl.swift`, each with the required header, all section 1 declarations and the section 2 behaviour.

## Ambiguities and resolutions
1. Bool defaults with launch arguments (`-speech.enabled false`, `-manual.useGamepad NO`): the argument domain yields strings, so `object(forKey:) as? Bool` would wrongly fall back to the default. Used `object(forKey:) == nil ? default : bool(forKey:)`.
2. Battery announcement clock (SpeechAlerts): "at most once per 60 s regardless of changes" implemented with its own timestamp, consumed when the value is in range even if speech is disabled/muted (`say` returns nothing per the spec signature).
3. Spec says `init() // implicit` for SpeechAlerts; an explicit internal `init()` is needed to read the default, same signature.
4. ParamMetadataRepository.directory creates the directory for the override as well as the default.
5. `leakDetected` and `batteryRemaining` subscriptions do not drop the first value (initial values are false / -1 and silent); mode, armed and heartbeat drop it as specified.
6. MessageInspector publish rule: publish if dirty, or any rate non-zero, or any rate changed in this firing (so the transition to 0 is published).
7. ManualControl `gain` clamping is done in `didSet` (also guards NaN); the `didSet` re-assign does not recurse.
