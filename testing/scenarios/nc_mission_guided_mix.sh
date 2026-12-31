#!/usr/bin/env bash
# One-command repro: nc_mission_guided_mix (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_mission_guided_mix.*.log
exec python3 "$(dirname "$0")/run.py" "nc_mission_guided_mix" "$@"
