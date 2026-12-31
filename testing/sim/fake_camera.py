#!/usr/bin/env python3
"""Fake network camera for testing/sim/UITests/CameraUITests.swift. Pictures come from make_test_video.swift.

  python3 fake_camera.py DIR       (127.0.0.1 only)
  rtsp://127.0.0.1:5797/live       H.264, RTP over the RTSP connection
  rtsp://127.0.0.1:5797/hevc       H.265
  rtsp://127.0.0.1:5797/secure     H.264, Digest login pilot / test pass
  rtsp://127.0.0.1:5797/freeze     sends for 6 s, then stays connected and silent
  rtsp://127.0.0.1:5797/slow       2 s normal, then half as fast as its timestamps say (a link that is too slow)
  rtsp://127.0.0.1:5797/lossy      drops every 40th packet
  rtsp://127.0.0.1:8554/cam        like /live: the address of tools/pi_camera.sh
  any other path                   404
  http://127.0.0.1:5796/viewers    number of RTSP streams running now
  RTP over UDP to 127.0.0.1:5600 (H.264) and :5601 (H.265), all the time, whether anybody listens or not
  http://127.0.0.1:5796/mjpeg      MJPEG with Content-Length;  /plain without;  other paths 404
"""
import base64
import hashlib
import socket
import socketserver
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FPS = 20
VIEWERS = set()


def load(path):
    try:
        raw = open(path, "rb").read()
    except OSError:
        return []
    out, i = [], 0
    while i + 5 <= len(raw):
        n = struct.unpack(">I", raw[i + 1:i + 5])[0]
        out.append((raw[i], raw[i + 5:i + 5 + n]))
        i += 5 + n
    return out


DIR = sys.argv[1] if len(sys.argv) > 1 else "."
VIDEO = {k: load(f"{DIR}/{k}.bin") for k in ("h264", "hevc", "mjpeg")}


def nals(sample):
    i = 0
    while i + 4 <= len(sample):
        n = struct.unpack(">I", sample[i:i + 4])[0]
        yield sample[i + 4:i + 4 + n]
        i += 4 + n


def payloads(nal, hevc, mtu=1200):
    """RFC 6184 / 7798: a small unit as it is, a large one in fragments."""
    if len(nal) <= mtu:
        return [nal]
    head = 2 if hevc else 1
    kind = (nal[0] >> 1) & 0x3F if hevc else nal[0] & 0x1F
    first = bytes([(nal[0] & 0x81) | (49 << 1), nal[1]]) if hevc else bytes([(nal[0] & 0xE0) | 28])
    body, out = nal[head:], []
    for i in range(0, len(body), mtu):
        s, e = i == 0, i + mtu >= len(body)
        out.append(first + bytes([(0x80 if s else 0) | (0x40 if e else 0) | kind]) + body[i:i + mtu])
    return out


class RTSP(socketserver.StreamRequestHandler):
    def reply(self, cseq, status="200 OK", headers=(), body=b""):
        lines = [f"RTSP/1.0 {status}", f"CSeq: {cseq}", *headers]
        if body:
            lines.append(f"Content-Length: {len(body)}")
        with self.lock:
            self.wfile.write(("\r\n".join(lines) + "\r\n\r\n").encode() + body)

    def handle(self):
        self.lock, self.playing = threading.Lock(), False
        try:
            while self.one():
                pass
        except OSError:
            pass
        self.playing = False

    def one(self):
        line = self.rfile.readline().decode(errors="replace").split()
        if len(line) < 3:
            return False
        method, url, head = line[0], line[1], {}
        while True:
            h = self.rfile.readline().decode(errors="replace").strip()
            if not h:
                break
            k, _, v = h.partition(":")
            head[k.lower()] = v.strip()
        cseq = head.get("cseq", "0")
        print(method, url, flush=True)
        name = url.split("://")[-1].split("/", 1)[-1].split("/")[0]
        name = "live" if name == "cam" else name
        codec = "hevc" if name == "hevc" else "h264"
        if method == "OPTIONS":
            self.reply(cseq, headers=["Public: OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN, GET_PARAMETER"])
        elif name not in ("live", "hevc", "secure", "freeze", "lossy", "slow") or not VIDEO[codec]:
            self.reply(cseq, "404 Not Found")
        elif name == "secure" and not self.authorised(method, head.get("authorization", "")):
            self.reply(cseq, "401 Unauthorized", ['WWW-Authenticate: Digest realm="cam", nonce="abc123"'])
        elif method == "DESCRIBE":
            sets = [base64.b64encode(d).decode() for k, d in VIDEO[codec] if k == 0]
            fmtp = ("packetization-mode=1;sprop-parameter-sets=" + ",".join(sets) if codec == "h264" else
                    "sprop-vps={};sprop-sps={};sprop-pps={}".format(*sets))
            enc = "H264" if codec == "h264" else "H265"
            sdp = (f"v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=fake\r\nt=0 0\r\na=control:*\r\nm=audio 0 RTP/AVP 0\r\na=control:track0\r\n"
                   f"m=video 0 RTP/AVP 96\r\na=rtpmap:96 {enc}/90000\r\na=fmtp:96 {fmtp}\r\na=control:track1\r\n")
            self.reply(cseq, headers=[f"Content-Base: {url}/", "Content-Type: application/sdp"], body=sdp.encode())
        elif method == "SETUP":
            ok = url.endswith("track1")
            self.reply(cseq, "200 OK" if ok else "404 Not Found",
                       ["Transport: RTP/AVP/TCP;unicast;interleaved=2-3", "Session: 77;timeout=60"])
        elif method == "PLAY":
            self.reply(cseq, headers=["Session: 77", "Range: npt=0.000-"])
            self.playing = True
            threading.Thread(target=self.stream, args=(codec, name), daemon=True).start()
        elif method == "TEARDOWN":
            self.reply(cseq)
            return False
        else:
            self.reply(cseq)
        return True

    @staticmethod
    def authorised(method, line):
        f = {k.strip(): v.strip(' "') for k, _, v in (p.partition("=") for p in line.replace("Digest ", "", 1).split(","))}
        md5 = lambda s: hashlib.md5(s.encode()).hexdigest()
        want = md5(f"{md5('pilot:cam:test pass')}:abc123:{md5(method + ':' + f.get('uri', ''))}")
        return f.get("response") == want

    def stream(self, codec, name):
        VIEWERS.add(self)
        try:
            self.send_pictures(codec, name)
        finally:
            VIEWERS.discard(self)

    def send_pictures(self, codec, name):
        hevc, seq, ts, count, start = codec == "hevc", 65500, 0xFFFF0000, 0, time.time()
        frames = [(k, d) for k, d in VIDEO[codec] if k]
        due = time.time()
        while self.playing:
            for _, sample in frames:
                parts = [p for n in nals(sample) for p in payloads(n, hevc)]
                for i, p in enumerate(parts):
                    count += 1
                    packet = struct.pack(">BBHII", 0x80, 96 | (0x80 if i == len(parts) - 1 else 0), seq, ts, 1234) + p
                    seq = (seq + 1) & 0xFFFF
                    if name == "lossy" and count % 40 == 0:
                        continue
                    try:
                        with self.lock:
                            self.wfile.write(struct.pack(">cBH", b"$", 2, len(packet)) + packet)
                    except OSError:
                        return
                ts = (ts + 90000 // FPS) & 0xFFFFFFFF
                due += (2 if name == "slow" and time.time() - start > 2 else 1) / FPS
                time.sleep(max(0, due - time.time()))
                if not self.playing or (name == "freeze" and time.time() - start > 6):
                    return


def udp(codec, port):
    """The same pictures with the parameter sets in front of every keyframe, as real UDP senders do."""
    s, seq, ts, due = socket.socket(socket.AF_INET, socket.SOCK_DGRAM), 0, 0, time.time()
    sets = [d for k, d in VIDEO[codec] if k == 0]
    while VIDEO[codec]:
        for kind, sample in [f for f in VIDEO[codec] if f[0]]:
            parts = [p for n in (sets if kind == 1 else []) + list(nals(sample)) for p in payloads(n, codec == "hevc")]
            for i, p in enumerate(parts):
                head = struct.pack(">BBHII", 0x80, 96 | (0x80 if i == len(parts) - 1 else 0), seq, ts, 77)
                seq = (seq + 1) & 0xFFFF
                try:
                    s.sendto(head + p, ("127.0.0.1", port))
                except OSError:
                    pass
            ts = (ts + 90000 // FPS) & 0xFFFFFFFF
            due += 1 / FPS
            time.sleep(max(0, due - time.time()))


class HTTP(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path == "/viewers":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(str(len(VIEWERS)).encode())
            return
        if self.path not in ("/mjpeg", "/plain"):
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=pic")
        self.end_headers()
        try:
            while True:
                for _, jpeg in VIDEO["mjpeg"]:
                    size = f"Content-Length: {len(jpeg)}\r\n" if self.path == "/mjpeg" else ""
                    self.wfile.write(f"--pic\r\nContent-Type: image/jpeg\r\n{size}\r\n".encode() + jpeg + b"\r\n")
                    time.sleep(1 / FPS)
        except OSError:
            pass


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    print({k: len(v) for k, v in VIDEO.items()}, flush=True)
    threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", 5796), HTTP).serve_forever, daemon=True).start()
    for job in (("h264", 5600), ("hevc", 5601)):
        threading.Thread(target=udp, args=job, daemon=True).start()
    threading.Thread(target=Server(("127.0.0.1", 8554), RTSP).serve_forever, daemon=True).start()
    Server(("127.0.0.1", 5797), RTSP).serve_forever()
