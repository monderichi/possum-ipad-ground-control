#!/usr/bin/env bash
# Camera and telemetry together, for the bench test. Ctrl-C ends both.
cd "$(dirname "$0")"
python3 pi_usb_bridge.py & B=$!
trap 'kill $B 2>/dev/null' EXIT
sleep 2
if ! kill -0 "$B" 2>/dev/null; then
  echo "WARNING: the USB telemetry bridge (pi_usb_bridge.py) stopped right after start. Read the message above (port 5760 in use?). No telemetry over TCP. The camera may still run." >&2
fi
bash pi_camera.sh
