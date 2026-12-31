#!/usr/bin/env bash
# One-command repro: probe:nc_setup_finite_exprs (see testing/NEW_CODE_TESTS.md). Logs: testing/logs/probe_nc_setup_finite_exprs.*.log
exec python3 "$(dirname "$0")/run.py" "probe:nc_setup_finite_exprs" "$@"
