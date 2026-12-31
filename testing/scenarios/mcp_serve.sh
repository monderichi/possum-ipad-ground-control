#!/usr/bin/env bash
# The fake drone plus the headless app with Claude access switched on, for a real MCP client. Ctrl-C stops both.
#   testing/scenarios/mcp_serve.sh [PORT] [CODE]     (default port 8765, a new random code)
# DRONE_PORT=5977 DRONE_CTRL=17977 keep the simulated drone away from the ports that run.py uses.
# Then, on this machine:  claude mcp add --transport http possum http://127.0.0.1:PORT/mcp --header "Authorization: Bearer CODE"
# From another machine use an SSH tunnel (ssh -L 8765:127.0.0.1:8765 ...). Simulated drone only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="${HARNESS_BIN:-$("$ROOT/testing/harness/build_harness.sh" | tail -1)}"
export CFFIXED_USER_HOME="$ROOT/testing/.build/home_mcp"
mkdir -p "$CFFIXED_USER_HOME/Documents"
python3 "$ROOT/testing/fake_drone/fake_drone.py" --tcp-server "${DRONE_PORT:-5799}" --control-port "${DRONE_CTRL:-17001}" > "$ROOT/testing/logs/mcp_serve.drone.log" 2>&1 &
DRONE=$!
trap 'kill $DRONE 2>/dev/null' EXIT
sleep 1
"$BIN" mcp_serve --kind tcp --port "${DRONE_PORT:-5799}" --ctrl "${DRONE_CTRL:-17001}" --mcp-port "${1:-8765}" ${2:+--mcp-token "$2"} -speech.enabled '<false/>'
