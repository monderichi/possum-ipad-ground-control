#!/usr/bin/env bash
# One-command repro: nc_tcp_stall (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_tcp_stall.*.log
exec python3 "$(dirname "$0")/run.py" "nc_tcp_stall" "$@"
