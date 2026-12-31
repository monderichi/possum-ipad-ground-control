#!/usr/bin/env bash
# On the (stand-in) Pi, as root: changes the outgoing network in the rhythm of PiLinkUITests. Start it when the test logs PI-PHASES-START.
I="${1:-$(ip route show default | awk '{print $5; exit}')}"
q() { tc qdisc replace dev "$I" root netem "$@"; echo "$(date +%T) $*"; }
trap 'tc qdisc del dev "$I" root 2>/dev/null' EXIT
sleep 20; q delay 60ms 20ms loss 0.5% rate 4mbit limit 2000     # 4G
sleep 30; q delay 90ms 30ms loss 1% rate 1200kbit limit 2000    # weak 4G: less than the 2 Mbit/s of the normal picture
sleep 35; q loss 100%                                           # no network
sleep 15; q delay 60ms 20ms loss 0.5% rate 4mbit limit 2000     # 4G again
sleep 60
