#!/usr/bin/env bash
# One-command repro: nc_param_huge_setup (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_param_huge_setup.*.log
exec python3 "$(dirname "$0")/run.py" "nc_param_huge_setup" "$@"
