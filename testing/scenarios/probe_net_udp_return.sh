#!/usr/bin/env bash
# One-command repro: net_udp_return (network switch, no drone needed). Logs: testing/logs/probe_net_udp_return.*.log
exec python3 "$(dirname "$0")/run.py" "probe:net_udp_return" "$@"
