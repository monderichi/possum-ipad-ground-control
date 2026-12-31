#!/usr/bin/env bash
# Regenerates the README screenshots (docs/screenshots/*.png) from the iPad simulator.
# Run after ANY user-visible change (see CLAUDE.md "README screenshots"): builds the app for the simulator, starts the
# scriptable fake copter on 127.0.0.1, turns the iPad to landscape and saves each screen (UI test BreakTestUITestsReadme).
# Needs: Xcode + an iOS simulator runtime, xcodegen, python3. Never touches real hardware.
#   scripts/readme_screenshots.sh                 # default device "iPad Pro 13-inch (M5)"
#   DEVICE="iPad Air 11-inch (M4)" scripts/readme_screenshots.sh
#   scripts/readme_screenshots.sh mac             # no simulator: pictures of the app's window on this Mac (Mac Catalyst)
# The mac mode needs Screen Recording permission for the terminal, no UI automation. Its pictures are for the README only:
# FULL=1 (2752×2064, the size of a real 13" iPad) works with the simulator only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/docs/screenshots"; DEVICE="${DEVICE:-iPad Pro 13-inch (M5)}"; TMP="$ROOT/testing/.build/readme_shots"
mkdir -p "$OUT" "$ROOT/testing/logs"
if [[ "${1:-}" == mac ]]; then
  [[ "${FULL:-0}" == 0 ]] || { echo "FULL=1 needs the simulator"; exit 1; }
  "$ROOT/testing/sim/catalyst.sh" build
  APP="$ROOT/testing/.build/DerivedDataCatalyst/Build/Products/Debug-maccatalyst/PossumPilot.app/Contents/MacOS/PossumPilot"
  rm -rf "$TMP"; mkdir -p "$TMP/home/Documents"; swiftc -O "$ROOT/scripts/window_id.swift" -o "$TMP/window_id"
  DRONE=""; PID=""; trap 'kill $PID $DRONE 2>/dev/null || true' EXIT
  for shot in 01-fly:fly:14 02-plan:plan:12 03-setup:setup:10 04-params:params:12 05-novice:novice:8; do
    IFS=: read -r name screen wait <<<"$shot"
    python3 "$ROOT/testing/fake_drone/fake_drone.py" --tcp-server 5799 > "$ROOT/testing/logs/readme_drone.log" 2>&1 & DRONE=$!
    sleep 1
    CFFIXED_USER_HOME="$TMP/home" "$APP" -MPWindow "${WINDOW:-1366x980}" -ApplePersistenceIgnoreState YES \
      -MPAutoConnect tcp:127.0.0.1:5799 -MPScreen "$screen" -speech.enabled '<false/>' -camera.on NO \
      -MPResetAirspace YES -map.showNFZ NO -map.showHazards NO > "$ROOT/testing/logs/readme_app.log" 2>&1 & PID=$!
    sleep "$wait"
    kill -0 "$PID" || { echo "$name: app not running"; exit 1; }
    screencapture -x -o -l "$("$TMP/window_id" "$PID")" "$TMP/$name.png"
    kill "$PID" "$DRONE" 2>/dev/null || true; wait "$PID" "$DRONE" 2>/dev/null || true
  done
  for f in "$TMP"/0*.png; do
    sips -Z 1600 "$f" --out "$OUT/$(basename "$f")" >/dev/null; echo "saved docs/screenshots/$(basename "$f")"
  done
  exit 0
fi
"$ROOT/testing/sim/sim.sh" boot "$DEVICE"
grep -qF "$DEVICE (" "$ROOT/testing/logs/sim_device.txt" || { echo "simulator '$DEVICE' not found"; exit 1; }
UDID="$(cat "$ROOT/testing/.build/sim_udid")"
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 2>/dev/null || true
# xcodebuild hands TEST_RUNNER_* variables to the test without the prefix.
TEST_RUNNER_README_SHOTS=1 "$ROOT/testing/sim/sim.sh" uitest BreakTestUITestsReadme/test_readmeScreenshots
xcrun simctl status_bar "$UDID" clear 2>/dev/null || true
rm -rf "$TMP"; xcrun xcresulttool export attachments --path "$ROOT/testing/.build/uitest.xcresult" --output-path "$TMP" >/dev/null
python3 - "$TMP" <<'PY'
import json, os, sys
d = sys.argv[1]
for test in json.load(open(os.path.join(d, "manifest.json"))):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"]
        if name.startswith("README-"):
            os.rename(os.path.join(d, a["exportedFileName"]), os.path.join(d, name[7:].split("_")[0] + ".png"))
PY
for name in 01-fly 02-plan 03-setup 04-params 05-novice 06-actions; do
  f="$TMP/$name.png"; [[ -s "$f" ]] || { echo "missing picture: $name"; exit 1; }
  # The simulator's pixels stay portrait: turn the landscape app upright.
  w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}'); h=$(sips -g pixelHeight "$f" | awk '/pixelHeight/{print $2}')
  if (( h > w )); then sips -r 270 "$f" >/dev/null; fi
  # README copies are scaled to 1600 px wide (repo size); FULL=1 keeps 2752×2064 in build/screenshots (not in git).
  if [[ "${FULL:-0}" == 1 ]]; then mkdir -p "$ROOT/build/screenshots"; cp "$f" "$ROOT/build/screenshots/$name.png"; fi
  sips -Z 1600 "$f" --out "$OUT/$name.png" >/dev/null
  echo "saved docs/screenshots/$name.png"
done
