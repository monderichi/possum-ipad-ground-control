#!/usr/bin/env bash
# One-command repro: nc_restore_filter_47 (nc_restore_filter with ArduCopter 4.7 parameter names). Logs: testing/logs/nc_restore_filter_47.*.log
exec python3 "$(dirname "$0")/run.py" "nc_restore_filter_47" "$@"
