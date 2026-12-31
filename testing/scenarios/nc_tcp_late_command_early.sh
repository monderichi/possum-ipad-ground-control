#!/usr/bin/env bash
# One-command repro: nc_tcp_late_command_early (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_tcp_late_command_early.*.log
exec python3 "$(dirname "$0")/run.py" "nc_tcp_late_command_early" "$@"
