# Brief given to the spec writers (B-7, 2026-12-27)

Unchanged copy of the instructions for the spec side; paths are those of that day. The process is in `SCREENS-PROCESS.md`.

```text
# Brief for a spec writer (spec side of a clean-room rewrite)

Possum Pilot is a SwiftUI iPad ground station for ArduPilot vehicles (iOS 16+). Some screens were modelled on Mission Planner (GPLv3), so the
app cannot be sold. You write behaviour specs from which engineers who never see the old files write new ones.

Source tree (read only): /private/tmp/claude-501/s/662338741992/scratchpad/specsrc . Read docs/cleanroom/SCREENS-PROCESS.md there first: it defines what a spec contains and
what it must not contain. docs/cleanroom/App-VehicleModel.md is an example of the level of detail.

Write, and write nothing else anywhere:
1. docs/cleanroom/Screen-<FileNameWithoutSwift>.md for each target. Several very small targets may share one file.
2. /private/tmp/claude-501/s/662338741992/scratchpad/stubs/<same relative path as the target> : a stub that compiles in place of the target. Only the declarations that OTHER
   files use (grep App/, testing/ and Packages/ for each one), with trivial bodies (`EmptyView()`, `false`, no-op), correct imports, environment needs and
   initialisers. First line: `// Stub for the clean-room rewrite; see docs/cleanroom/Screen-<Name>.md`.

Rules
- Never copy code, code comments or pseudo-code into a spec. Describe results, not how the old file gets them. Do not name its private
  types, helpers or properties. Do not mention Mission Planner except in the sentence that names the target.
- This controls real aircraft. Do not lose a single safety rule: confirmations, disabled states, limits, finite-number checks, novice cap,
  what is refused in demo/replay mode, what happens when the heartbeat is lost, exact MAVLink command numbers and parameters, retry or
  send-once behaviour. Look up BUG-xx, SIM-xx, P-xx, NT-xx, CA-xx, FA-xx, RA-xx references from the comments in testing/*.md and
  TESTING_RESULTS.md, and write each one as a requirement with its reason.
- Quote exactly what must stay: accessibility identifiers and labels, UserDefaults keys, launch hooks, file names and formats, notification
  names, and every text that testing/sim/UITests/*.swift, testing/harness or scripts look for (grep them). For all other texts say what must be told,
  not the wording.
- Interfaces the new file may use (LinkManager, VehicleModel, MissionStore, Theme.swift, Steady, AdaptiveLayout, ...) are readable by the clean side.
  Name the members it needs, but do not repeat their documentation.
- Layout: describe it in terms of the app's own design (Theme.swift cards, pills, panels) and the window sizes in AdaptiveLayout.swift. Give
  sizes only where another view depends on them.
- Check at the end with a script that every accessibilityIdentifier, UserDefaults/AppStorage key, launch hook, MAVLink command and
  ArduPilot parameter name in the old file is in the spec, or listed as dropped on purpose with the reason.
- Do not start agents, use git, the network, builds, simulators or hardware. You cannot ask questions; state doubts in the spec under "Open points".

Final answer: at most 15 lines. Files written, how many identifiers/keys/commands the check covered, and open points the lead must decide.
```
