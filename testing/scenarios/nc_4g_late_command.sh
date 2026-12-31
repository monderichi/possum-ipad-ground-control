#!/usr/bin/env bash
# One-command repro: nc_4g_late_command (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_4g_late_command.*.log
exec python3 "$(dirname "$0")/run.py" "nc_4g_late_command" "$@"
