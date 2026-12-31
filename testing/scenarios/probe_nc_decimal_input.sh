#!/usr/bin/env bash
# One-command repro: probe:nc_decimal_input (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_decimal_input.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_decimal_input" "$@"
