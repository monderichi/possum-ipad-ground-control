# Notes for AI agents

Possum Pilot is a SwiftUI iPad ground station for ArduPilot (Copter, Rover, Sub), with **MAVLinkKit**, its own MAVLink package. Read `README.md` first, then `CONTRIBUTING.md`.
This file has the rules and the things that were learned the hard way. Keep it short, and change it when something here stops being true.

## Rules

- **Safety.** The app can arm real vehicles. Never connect to real hardware (flight controller, serial port, radio, ExpressLRS backpack) unless the person you work for asks for exactly that.
  Test vehicles listen on `127.0.0.1` only.
- **This repository is public.** No names, private addresses, computer names, keys, or positions of real flights, also not in logs, pictures and test data.
- **Licence:** GPLv3 (`docs/OPEN_SOURCE.md`). Code of others only under a licence that fits, with source, author and licence in the file and in `THIRD_PARTY_NOTICES.md`. Ask a maintainer
  before you take code from another ground station.
- **Never put ArduPilot's parameter descriptions into the app.** They are downloaded on request (`App/Vehicle/ParamDocs.swift`).
- Do not hide a failure from the pilot: a lost link, an unconfirmed command and an unverified upload are said in plain words.
- One branch and one pull request per topic. A fix gets a line in `testing/FIX_LOG.md` and a test that failed before.
- After a visible change: `scripts/readme_screenshots.sh` (or `... mac` without a simulator). Never edit pictures by hand.

## Build and test (Mac with Xcode, `brew install xcodegen`)

```bash
testing/unit/typecheck_app.sh                       # whole app, about 20 seconds
testing/unit/run_unit_tests.sh                      # MAVLinkKit
B=$(testing/harness/build_harness.sh | tail -1)     # the app's real link and vehicle code, without a screen
HARNESS_BIN=$B python3 testing/scenarios/run.py -j 4 all
testing/sim/catalyst.sh build && testing/sim/catalyst.sh uitest "Class/test"   # real screens on the Mac
scripts/package_ipa.sh                              # the app file
```

`testing/README.md` explains the kit: fake drone with about 40 faults, ArduPilot in simulation (`run.py sitl`), Thread Sanitizer (`HARNESS_SANITIZE=thread`). Never build beside a
running screen test, the tests time out. macOS has to allow UI automation once; if it does not, ask, do not loop.

GitHub runs the same checks on every pull request (`.github/workflows/ci.yml`; *CI passed* sums them up). For texts: `scripts/check_docs.py`, `scripts/check_public.py`,
`scripts/check_website.py`. A release is a tag, see `docs/OPEN_SOURCE.md`; never make one without a maintainer's yes.

## Limits of the platform

- iOS 16 APIs only. The app is signed with a free Apple ID: no special entitlements, so **no UDP broadcast or multicast** and no USB serial. Every link is unicast.
- Bluetooth LE only, never classic Bluetooth (SPP).

## How the links work

- One heartbeat a second. Only a heartbeat of a real autopilot counts as a vehicle.
- **ExpressLRS:** the TX Backpack listens on one port and answers to the *other* port of the last sender's address. So the app binds a fixed local port. The ports differ from radio to
  radio: `ELRSBackpack.swift` reads them from `http://10.0.0.1/mavlink`. Never hard-code them. The link is narrow: use `.narrowLink` and low stream rates.
- Calibration and motor test are sent once (`CommandCenter.sendOnce`); a repeat would start them again. Other commands are repeated until the vehicle answers.
- A TCP link that does not answer is dropped with everything in it, so that an old ARM cannot arrive later.
- ArduPilot 4.7 renamed parameters (`SRn_*` to `MAVn_*`, some with other units) and answers a duplicate last mission item with an error. The app handles both versions.

## Screens

- Most screens have a behaviour specification in `docs/cleanroom/Screen-*.md`. Read it before you change one: rules with BUG, SIM, P, NT, FA or CA numbers have a reason
  (`testing/FIX_LOG.md`, `TESTING_RESULTS.md`).
- Layout follows the window, not the device (`App/UI/AdaptiveLayout.swift`), from 700 x 600 points. `-MPWindow 700x600` opens the Mac app in that size (debug builds).
- An open panel never covers ARM and RTL, nor the Apple Maps logo and its "Legal" link.
- `project.yml` is the project; the `.xcodeproj` is generated and not in git.

## Data and services

- **Every request that carries a place or a position** goes through `LookupConsent.shared.ask()` and stands in `website/privacy.html`. A new built-in service needs a new key number there.
- A result of Apple's place search is shown only on an Apple map, and neither its name nor its position is stored.
- Map tiles are cached only from the user's own server and after their confirmation. Hazards come from a server that the user enters.
- Keys and passwords go to the Keychain (`SecretStore`).

## Texts that have to match

The safety points stand in `SafetyNoticeView`, `website/safety.html` and `website/terms.html`: change them together, give the notice a new `safety.ack.vN`, and run
`scripts/check_website.py`. The app links to /privacy, /terms and /support of the website, so these addresses never change. `INSTALL.md` and `website/install.html` say the same.
