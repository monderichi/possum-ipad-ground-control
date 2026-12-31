#!/usr/bin/env bash
# One-command repro: probe:nc_mission_alt (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_mission_alt.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_mission_alt" "$@"
