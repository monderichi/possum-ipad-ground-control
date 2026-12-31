#!/usr/bin/env bash
# Raspberry Pi: sends a camera as rtsp://<this Pi>:8554/cam, for Possum Pilot, QGroundControl or VLC.
#   bash pi_camera.sh          ribbon (CSI) camera if there is one, otherwise a USB camera
#   bash pi_camera.sh usb      USB camera (/dev/video0, or VIDEO=/dev/videoN)
#   LOW=1 bash pi_camera.sh    small picture (640x360, 20 a second, 700 kbit/s) for a drone on 4G
# Needs Raspberry Pi OS Bookworm or Trixie. Runs in this window until Ctrl-C; installs nothing except ffmpeg for a USB camera.
# Anyone on the same network can watch the stream (it has no password); only this Pi can publish it.
set -euo pipefail
V=v1.23.0
case "$(dpkg --print-architecture)" in
  arm64) A=arm64 ;;
  amd64) A=amd64 ;; # a Debian PC, for testing without a Pi
  armhf) if [[ "$(uname -m)" == armv6l ]]; then A=armv6; else A=armv7; fi ;;
  *) echo "Not a Raspberry Pi OS that this script knows."; exit 1 ;;
esac
mkdir -p "$HOME/possum-camera"; cd "$HOME/possum-camera"
F="mediamtx_${V}_linux_${A}.tar.gz"
if [[ ! -x mediamtx ]]; then
  URL="https://github.com/bluenviron/mediamtx/releases/download/$V"
  curl -fLO "$URL/$F"
  curl -fL "$URL/checksums.sha256" | grep -F "$F" | sha256sum -c -
  tar xzf "$F" mediamtx
fi
KIND="${1:-}"
if [[ -z "$KIND" ]]; then
  if (rpicam-hello --list-cameras 2>/dev/null || true) | grep -q "^0 :"; then KIND=csi; else KIND=usb; fi
fi
if [[ -n "${LOW:-}" ]]; then W=640 H=360 FPS=20 KBIT=700; else W=1280 H=720 FPS=30 KBIT=2000; fi
# Only RTSP over TCP, which the app uses; the server's other services stay closed.
cat > cam.yml <<Y
rtspTransports: [tcp]
rtmp: no
hls: no
webrtc: no
srt: no
moq: no
authInternalUsers:
  - user: any
    permissions:
      - action: read
  - user: any
    ips: ["127.0.0.1", "::1"]
    permissions:
      - action: publish
Y
if [[ "$KIND" == csi ]]; then
  # A keyframe every second, so the picture is back quickly after a lost packet.
  cat >> cam.yml <<Y
paths:
  cam:
    source: rpiCamera
    rpiCameraWidth: $W
    rpiCameraHeight: $H
    rpiCameraFPS: $FPS
    rpiCameraIDRPeriod: $FPS
    rpiCameraBitrate: ${KBIT}000
Y
else
  command -v ffmpeg >/dev/null || sudo apt-get install -y ffmpeg
  VIDEO="${VIDEO:-/dev/video0}"
  # Most USB cameras reach 30 pictures a second at 720p only as MJPEG.
  IN=""
  if (ffmpeg -hide_banner -f v4l2 -list_formats all -i "$VIDEO" 2>&1 || true) | grep -qi mjpeg; then IN="-input_format mjpeg"; fi
  cat >> cam.yml <<Y
paths:
  cam:
    overridePublisher: no
    runOnInit: ffmpeg -loglevel warning -nostats -f v4l2 $IN -framerate 30 -video_size 1280x720 -i $VIDEO -vf scale=$W:$H -r $FPS -c:v libx264 -pix_fmt yuv420p -preset ultrafast -tune zerolatency -g $FPS -b:v ${KBIT}k -maxrate ${KBIT}k -bufsize ${KBIT}k -f rtsp -rtsp_transport tcp rtsp://localhost:8554/cam
    runOnInitRestart: yes
Y
fi
echo
echo "Camera type: $KIND"
echo "Address for Possum Pilot:   rtsp://$(hostname -I | awk '{print $1}'):8554/cam"
VPN="$(tailscale ip -4 2>/dev/null | head -1 || true)"
if [[ -n "$VPN" ]]; then echo "The same over 4G (Tailscale):   rtsp://$VPN:8554/cam"; fi
echo
exec ./mediamtx cam.yml
