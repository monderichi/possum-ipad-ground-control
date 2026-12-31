#!/usr/bin/env bash
# One-command repro: probe:nc_initial_tune_ranges (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_initial_tune_ranges.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_initial_tune_ranges" "$@"
