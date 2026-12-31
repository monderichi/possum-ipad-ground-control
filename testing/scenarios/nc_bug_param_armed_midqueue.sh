#!/usr/bin/env bash
# One-command repro: nc_bug_param_armed_midqueue (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_bug_param_armed_midqueue.*.log
exec python3 "$(dirname "$0")/run.py" "nc_bug_param_armed_midqueue" "$@"
