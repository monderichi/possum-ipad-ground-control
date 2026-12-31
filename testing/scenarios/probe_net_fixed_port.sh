#!/usr/bin/env bash
# One-command repro: net_fixed_port (network switch, no drone needed). Logs: testing/logs/probe_net_fixed_port.*.log
exec python3 "$(dirname "$0")/run.py" "probe:net_fixed_port" "$@"
