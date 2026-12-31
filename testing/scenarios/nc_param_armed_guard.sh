#!/usr/bin/env bash
# One-command repro: nc_param_armed_guard (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_param_armed_guard.*.log
exec python3 "$(dirname "$0")/run.py" "nc_param_armed_guard" "$@"
