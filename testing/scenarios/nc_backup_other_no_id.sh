#!/usr/bin/env bash
# One-command repro: nc_backup_other_no_id (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/nc_backup_other_no_id.*.log
exec python3 "$(dirname "$0")/run.py" "nc_backup_other_no_id" "$@"
