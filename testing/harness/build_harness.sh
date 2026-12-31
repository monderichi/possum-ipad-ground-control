#!/usr/bin/env bash
# Builds the headless GCS: the app's real App/Link, App/Vehicle, App/Storage and App/ClaudeAccess sources (copied
# unmodified) + testing/harness/Sources/*.swift (driver + scenarios), for macOS, with CLT only.
# Output: testing/.build/harnesspkg/.build/debug/Harness (resources copied next to it).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PKG="$ROOT/testing/.build/harnesspkg"
mkdir -p "$ROOT/testing/logs"
rm -rf "$PKG/Sources"; mkdir -p "$PKG/Sources/Harness/App"
for d in Link Vehicle Storage ClaudeAccess; do cp "$ROOT"/App/$d/*.swift "$PKG/Sources/Harness/App/"; done
# App/Control: only the model (ManualControl); ControlView is SwiftUI. UIKit symbols come from UIKitShim.
[[ -f "$ROOT/App/Control/ManualControl.swift" ]] && cp "$ROOT/App/Control/ManualControl.swift" "$PKG/Sources/Harness/App/"
# App/UI/DecimalInput.swift: only its Foundation part (pure input / staging logic), cut before the SwiftUI view.
sed '/^#if canImport(SwiftUI)/,/^#endif/d' "$ROOT/App/UI/DecimalInput.swift" > "$PKG/Sources/Harness/App/DecimalInput.swift"
mkdir -p "$PKG/Sources/UIKit"; cp "$ROOT/testing/harness/UIKitShim/UIKit.swift" "$PKG/Sources/UIKit/"
cp "$ROOT"/testing/harness/Sources/*.swift "$PKG/Sources/Harness/"
cat > "$PKG/Package.swift" <<PKGEOF
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Harness", platforms: [.macOS(.v13)],
  dependencies: [.package(path: "$ROOT/Packages/MAVLinkKit")],
  targets: [.target(name: "UIKit", path: "Sources/UIKit"),
            .executableTarget(name: "Harness", dependencies: ["UIKit", .product(name: "MAVLinkKit", package: "MAVLinkKit")],
                              path: "Sources/Harness", swiftSettings: [.unsafeFlags(["-swift-version", "5",
                                 // test code only: CI's slower compiler gave up on long probe closures at the default 600 ms
                                 "-Xfrontend", "-solver-expression-time-threshold=3000"])])])
PKGEOF
cd "$PKG"
# HARNESS_SANITIZE=thread|address builds a sanitizer variant in its own scratch dir
SAN=()
if [[ -n "${HARNESS_SANITIZE:-}" ]]; then SAN=(--sanitize="$HARNESS_SANITIZE" --scratch-path "$PKG/.build-$HARNESS_SANITIZE"); fi
if ! swift build ${HARNESS_CONFIG:+-c $HARNESS_CONFIG} ${SAN[@]+"${SAN[@]}"} > "$ROOT/testing/logs/harness_build.log" 2>&1; then
  echo "HARNESS BUILD FAILED (testing/logs/harness_build.log):"; grep -E "error:" "$ROOT/testing/logs/harness_build.log" | sed 's/\x1b\[[0-9;]*m//g' | head -20; exit 2
fi
BIN="$(swift build ${HARNESS_CONFIG:+-c $HARNESS_CONFIG} ${SAN[@]+"${SAN[@]}"} --show-bin-path)"
cp "$ROOT/App/Resources/MissionCommands.json" "$BIN/"
# LIC-03: the app no longer bundles parameter descriptions; it downloads ArduPilot's apm.pdef.json on request. The
# harness reads them from $BIN/ParamDocs (ParamMetadataRepository.directoryOverride, set in main.swift): taken from
# testing/.sitl/pdef (made by param_parse.py at the SITL tag) or, failing that, downloaded once into testing/.build/pdef.
mkdir -p "$BIN/ParamDocs"
PDEF="${PDEF_DIR:-$ROOT/testing/.sitl/pdef}"
for pair in ArduCopter:ArduCopter Rover:ArduRover ArduSub:ArduSub ArduPlane:ArduPlane AntennaTracker:AntennaTracker; do
  folder="${pair%%:*}"; fw="${pair##*:}"
  src="$PDEF/$folder/apm.pdef.json"
  if [[ ! -s "$src" ]]; then
    src="$ROOT/testing/.build/pdef/$folder.apm.pdef.json"
    if [[ ! -s "$src" ]]; then
      mkdir -p "$ROOT/testing/.build/pdef"
      curl -sfL -m 120 -o "$src" "https://autotest.ardupilot.org/Parameters/$folder/apm.pdef.json" || rm -f "$src"
    fi
  fi
  [[ -s "$src" ]] && cp "$src" "$BIN/ParamDocs/$fw.pdef.json"
done
echo "$BIN/Harness"
