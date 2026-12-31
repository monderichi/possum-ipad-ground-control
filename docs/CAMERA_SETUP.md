# Camera feed: how to connect a camera

Open **Fly**, tap the camera button in the bottom right corner of the flight display, choose the source, tap **Connect**. The
picture appears behind the horizon. If it stops for 2 seconds, or arrives more than 2 seconds late, the drawn horizon comes back.
MJPEG has no clock: there the app notices a stopped picture, but not a late one.

| Camera or link | Source in the app | What to enter |
|---|---|---|
| Raspberry Pi with `tools/pi_camera.sh` | Address | `rtsp://<Pi address>:8554/cam` |
| SIYI A8 mini, ZR10 | Address | `rtsp://192.168.144.25:8554/main.264` |
| SIYI ZT6 | Address | `rtsp://192.168.144.25:8554/video1` |
| Herelink hotspot | Address | `rtsp://192.168.43.1:8554/fpv_stream` |
| Links that send RTP H.264 / H.265 (QGroundControl's "UDP h.264 / h.265") | UDP | port 5600; the sender needs the iPad's address |
| A camera that announces itself over MAVLink | *From the vehicle* | tap it in the list |
| FPV receiver or capture stick with a USB camera (UVC) output | USB receiver | nothing; iPadOS 17 or later |

The SIYI addresses are from ArduPilot's camera pages; the Herelink one is from user reports. Neither was tried on the real devices.

Not supported: MPEG-TS, SRT, WebRTC, RTSP cameras that offer UDP only, broadcast and multicast video.

## Raspberry Pi, camera only

The Pi only sends the picture. Do not run YOLO or other picture recognition on it (owner's decision, 2026-12-25).

1. Raspberry Pi OS Bookworm or Trixie, camera connected, Pi and iPad on the **same Wi-Fi**.
2. Copy `tools/pi_camera.sh` to the Pi and run `bash pi_camera.sh` (a USB camera: `bash pi_camera.sh usb`).
3. It prints the address for the app. Leave the window open; Ctrl-C ends the stream.

While the iPad is on the ExpressLRS backpack's hotspot it is not on your home Wi-Fi: the Pi has to join that hotspot too, or
the video needs another way in (USB receiver). The stream has no password: anyone on the network can watch it.

## Raspberry Pi on the drone: telemetry and camera, by Wi-Fi or 4G

```
flight controller --serial, MAVLink--> Raspberry Pi: mavlink-router, port 5760  --\
camera ------------ribbon or USB-----> Raspberry Pi: pi_camera.sh,   port 8554  ----> Wi-Fi or 4G + VPN --> iPad
```

MAVLink carries telemetry, commands, missions and parameters. The video never goes through MAVLink: it is a stream of its own next
to it. MAVLink can only *announce* the video's address (*From the vehicle* in the camera sheet).
Tried on 2026-12-24 with a stand-in: a Debian 13 virtual machine (Raspberry Pi OS Trixie is based on it) with a virtual USB camera,
wired to the ArduPilot simulator. Not tried yet: a real Pi, its serial pins, a ribbon camera, Tailscale. **Propellers off.**

1. **Wiring** (3.3 V serial): flight controller TX to Pi RX (pin 10), RX to Pi TX (pin 8), GND to GND (pin 6). Power the Pi from its
   own 5 V supply, not from the TELEM port.
2. **Flight controller**, for the port you used (TELEM2 is often SERIAL2): `SERIAL2_PROTOCOL = 2`, `SERIAL2_BAUD = 921`.
3. **Pi serial port:** `sudo raspi-config` > Interface Options > Serial: login shell **no**, serial hardware **yes**. Reboot.
4. **4G only: VPN and firewall, before anything else.** MAVLink has no password: whoever reaches port 5760 can arm and fly the
   drone. Install [Tailscale](https://tailscale.com/download/linux) on the Pi and on the iPad, same account. Then, on the Pi:

   ```bash
   sudo apt install ufw
   sudo ufw default deny incoming
   sudo ufw allow in on tailscale0 to any port 22 proto tcp
   sudo ufw allow in on wlan0 to any port 22 proto tcp
   sudo ufw allow in on tailscale0 to any port 5760 proto tcp
   sudo ufw allow in on tailscale0 to any port 14550 proto udp
   sudo ufw allow in on tailscale0 to any port 8554 proto tcp
   sudo ufw enable
   ```

   The two lines with port 22 keep SSH open over the VPN and your Wi-Fi. After step 6, check from a phone on mobile data with
   the VPN off: the ports 5760 and 8554 must not answer. (With this firewall the iPad needs the VPN on your own Wi-Fi too.)
5. **mavlink-router:** save the text of the app's *Connect > 4G / Internet > Copy RPi mavlink-router config* as
   `/etc/mavlink-router/main.conf`, then build it (its [README](https://github.com/mavlink-router/mavlink-router) leaves out
   `systemd-dev`, without which it doesn't build on Trixie; leave that package out if Bookworm doesn't know it):

   ```bash
   sudo apt install git meson ninja-build pkg-config gcc g++ systemd systemd-dev
   git clone https://github.com/mavlink-router/mavlink-router && cd mavlink-router
   git submodule update --init --recursive
   meson setup build . && ninja -C build && sudo ninja -C build install
   sudo systemctl daemon-reload && sudo systemctl enable --now mavlink-router
   ```
6. **Camera:** `bash pi_camera.sh`; on 4G `LOW=1 bash pi_camera.sh`.
7. **iPad:** *Connect > 4G / Internet* (same Wi-Fi: *TCP*), the Pi's address, port 5760. Then camera button >
   *Raspberry Pi on the drone*.

What the stand-in showed while the simulated drone hovered (delay 60 to 90 ms, some loss):

| Network | Normal picture (2 Mbit/s) | `LOW=1` (0.7 Mbit/s) | Telemetry |
|---|---|---|---|
| 4 Mbit/s | live | live | fine |
| 1.2 Mbit/s | comes and goes, "arrives too late" | live | fine |
| none for 15 s | drawn horizon | drawn horizon | NO HEARTBEAT, flight buttons off |
| back | live after about 8 s | live after about 7 s | back |

4G has gaps and delay. Keep the RC radio as the primary control and set the failsafes. If telemetry stutters, turn the video off
first: both share the same connection.

## On the bench: flight controller on the Pi's USB port

The quickest way to try both on the same Wi-Fi. **Propellers off, home network only:** the telemetry port has no password, so everybody
on the network can arm the drone while it runs. For flying use mavlink-router and the VPN above.

1. Flight controller to the Pi with a USB data cable.
2. Copy `tools/pi_camera.sh`, `tools/pi_usb_bridge.py` and `tools/pi_bench.sh` to the Pi and run `bash pi_bench.sh`. Ctrl-C ends both.
3. iPad on the same Wi-Fi: *Connect > TCP*, the Pi's address, port 5760. Then camera button > *Raspberry Pi on the drone*.

Tried on 2026-12-30 with a Pi 5, its ribbon camera, a real copter (ArduCopter 4.7.3) and a real iPad: picture live behind the horizon,
attitude 10 times a second.

## ExpressLRS as the backup of 4G

*Connect > 4G / Internet > ExpressLRS takes over when 4G fails.* The app then keeps both links open. 4G carries the traffic; over
ExpressLRS the app sends only its heartbeat and listens for the vehicle's.

| What happens | What the app does |
|---|---|
| No heartbeat over 4G for 4 s | Telemetry and commands go over ExpressLRS. A command that still waits for its answer is repeated there. |
| Two tries of a command stay without an answer (about 6 s), telemetry still arrives | The same, and it stays on ExpressLRS for at least 30 s (60 s the next time, up to 4 min). |
| 4G steady for 10 s | Back to 4G, but not during a command or a mission transfer. |
| ExpressLRS out of range | Stays on 4G. If both are gone: NO HEARTBEAT, as before. |

The link button at the top shows a shield while the backup is ready, a struck shield while it is not, and arrows while it is in
use; the app also says every change aloud when speech is on. What the switch does not do:

- **Video stays on 4G.** ExpressLRS is far too slow for it, so the drawn horizon comes back.
- **A mission transfer** that was running may have to be started again.
- **It reaches only as far as your radio.**

What you need:

1. An **iPad with mobile data**. Its Wi-Fi is joined to the hotspot of the transmitter's backpack (`ExpressLRS TX Backpack ...`), its
   internet and VPN run over mobile data. If iPadOS offers to leave a Wi-Fi without internet, keep it.
2. A flight controller with **two MAVLink ports**: the companion computer (`SERIAL2` in the steps above) and an ExpressLRS receiver
   in MAVLink mode, with `SERIALx_PROTOCOL = 2`.
3. In the ExpressLRS Lua: *Link Mode = MAVLink*, *Backpack Telemetry = WiFi*. The app reads the ports from the backpack.

Give every vehicle its own `SYSID_THISMAV` (`MAV_SYSID` in 4.7): with the default 1, two vehicles of the same type look alike. The
app compares the board IDs of both links and does not use a backup that leads to another vehicle. Firmware that reports no board ID can only
be told apart by its mode and armed state, so two such vehicles in the same state are not noticed.

**On the bench first, propellers off:**

1. Join the backpack's Wi-Fi and connect: does telemetry come in over 4G, and does the shield show "ready"?
2. Do the sticks still work? Some setups pause the radio link (RC) while the backpack's Wi-Fi is active.
3. Switch off the Pi or its modem: the app has to change over within about 5 s, and arm / disarm has to work.

This has been tested against simulated drones only, not yet with a real 4G modem and backpack.
