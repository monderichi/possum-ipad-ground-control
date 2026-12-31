#!/usr/bin/env bash
# One-command repro: probe:nc_cli_parse (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_cli_parse.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_cli_parse" "$@"
