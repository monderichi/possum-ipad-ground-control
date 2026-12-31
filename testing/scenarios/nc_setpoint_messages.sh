#!/usr/bin/env bash
# One-command repro: nc_setpoint_messages (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_setpoint_messages.*.log
exec python3 "$(dirname "$0")/run.py" "nc_setpoint_messages" "$@"
