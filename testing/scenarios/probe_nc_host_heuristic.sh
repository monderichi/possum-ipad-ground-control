#!/usr/bin/env bash
# One-command repro: probe:nc_host_heuristic (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_host_heuristic.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_host_heuristic" "$@"
