#!/usr/bin/env bash
# One-command repro: nc_4g_udp_stall (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_4g_udp_stall.*.log
exec python3 "$(dirname "$0")/run.py" "nc_4g_udp_stall" "$@"
