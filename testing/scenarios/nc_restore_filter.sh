#!/usr/bin/env bash
# One-command repro: nc_restore_filter (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_restore_filter.*.log
exec python3 "$(dirname "$0")/run.py" "nc_restore_filter" "$@"
