#!/usr/bin/env bash
# One-command repro: net_elrs_ports (network switch, no drone needed). Logs: testing/logs/probe_net_elrs_ports.*.log
exec python3 "$(dirname "$0")/run.py" "probe:net_elrs_ports" "$@"
