#!/usr/bin/env bash
# One-command repro: net_params_resume (network switch, no drone needed). Logs: testing/logs/probe_net_params_resume.*.log
exec python3 "$(dirname "$0")/run.py" "probe:net_params_resume" "$@"
