#!/usr/bin/env bash
# One-command repro: nc_statustext_burst (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_statustext_burst.*.log
exec python3 "$(dirname "$0")/run.py" "nc_statustext_burst" "$@"
