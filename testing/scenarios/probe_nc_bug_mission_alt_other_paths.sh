#!/usr/bin/env bash
# One-command repro: probe:nc_bug_mission_alt_other_paths (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_bug_mission_alt_other_paths.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_bug_mission_alt_other_paths" "$@"
