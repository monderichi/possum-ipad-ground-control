#!/usr/bin/env bash
# Type-checks the whole app (App/ + MAVLinkKit) for Mac Catalyst without building it. Seconds instead of minutes; needs Xcode.
#   testing/unit/typecheck_app.sh            # errors only
#   WARN=1 testing/unit/typecheck_app.sh     # warnings too
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; OUT="$ROOT/testing/.build/typecheck"; mkdir -p "$OUT"
SDK="$(xcrun --sdk macosx --show-sdk-path)"; IOS="$SDK/System/iOSSupport"
ARGS=(-target "$(uname -m)-apple-ios16.0-macabi" -sdk "$SDK" -swift-version 5 -D DEBUG
      -Fsystem "$IOS/System/Library/Frameworks" -I "$IOS/usr/lib/swift" -module-cache-path "$OUT/cache")
KIT="$ROOT/Packages/MAVLinkKit/Sources/MAVLinkKit"
# The protocol package only when it changed.
if [[ ! -f "$OUT/MAVLinkKit.swiftmodule" || -n "$(find "$KIT" -name '*.swift' -newer "$OUT/MAVLinkKit.swiftmodule" | head -1)" ]]; then
  find "$KIT" -name '*.swift' -print0 | xargs -0 xcrun swiftc "${ARGS[@]}" -emit-module -module-name MAVLinkKit \
    -emit-module-path "$OUT/MAVLinkKit.swiftmodule" -parse-as-library -wmo -Onone 2>&1 | grep -E "error:" && exit 1 || true
fi
find "$ROOT/App" -name '*.swift' -print0 | xargs -0 xcrun swiftc "${ARGS[@]}" -typecheck -parse-as-library -module-name PossumPilot -I "$OUT" \
  > "$OUT/log.txt" 2>&1 && rc=0 || rc=$?
grep -E "error:$([[ -n "${WARN:-}" ]] && echo '|warning:')|error: " "$OUT/log.txt" | sed "s|$ROOT/||" | sort -u | head -60 || true
[[ $rc == 0 ]] && echo "typecheck OK" || { echo "typecheck FAILED (full log: testing/.build/typecheck/log.txt)"; exit 1; }
