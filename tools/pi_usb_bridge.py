#!/usr/bin/env python3
"""Raspberry Pi: passes a flight controller's USB port on to the iPad as tcp://<this Pi>:5760, for a test on the bench.
     python3 pi_usb_bridge.py            finds the ArduPilot USB port by itself
     DEVICE=/dev/ttyACM0 python3 pi_usb_bridge.py
   In the app: Connect > TCP, this Pi's address, port 5760. Needs nothing but Python. Ctrl-C ends it.
   MAVLink has no password: everybody on the same network can arm the drone while this runs. Propellers off, home network only.
   For a drone on 4G use mavlink-router inside a VPN instead (docs/CAMERA_SETUP.md)."""
import glob, os, select, signal, socket, sys, termios, time, tty


def find():
    if os.environ.get("DEVICE"):
        return os.environ["DEVICE"]
    ports = sorted(glob.glob("/dev/serial/by-id/usb-*rdu*ilot*")) + sorted(glob.glob("/dev/ttyACM*"))
    return ports[0] if ports else None


def open_serial(path):
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        tty.setraw(fd)
        a = termios.tcgetattr(fd)
        a[4] = a[5] = termios.B115200  # USB ignores the speed
        termios.tcsetattr(fd, termios.TCSANOW, a)
    except (OSError, termios.error) as e:  # a replugged port can fail here
        os.close(fd)
        raise OSError(str(e)) from e
    return fd


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    port = int(os.environ.get("PORT", "5760"))
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("", port))
    server.listen(4)
    fd, clients, told, total = None, [], False, 0

    def drop(c):
        clients.remove(c)
        c.close()
        print("telemetry: iPad disconnected", flush=True)

    while True:
        if fd is None:
            path = find()
            try:
                if path:
                    fd, told = open_serial(path), False
                    print(f"telemetry: {path} -> tcp port {port}", flush=True)
            except OSError as e:
                path = None
                if not told:
                    print(f"telemetry: cannot open the port: {e}", flush=True)
                    told = True
            if fd is None and not told:
                print("telemetry: no flight controller on USB yet, waiting", flush=True)
                told = True
        ready, _, _ = select.select([server] + clients + ([fd] if fd is not None else []), [], [], 1)
        for r in ready:
            if r is server:
                c, who = server.accept()
                c.settimeout(0.2)  # a client that stops reading is dropped quickly
                c.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                clients.append(c)
                print(f"telemetry: connected {who[0]}", flush=True)
            elif r == fd:
                try:
                    data = os.read(fd, 4096)
                    if not data:
                        raise OSError("closed")
                except BlockingIOError:
                    continue
                except OSError:
                    print("telemetry: flight controller unplugged", flush=True)
                    os.close(fd)
                    fd = None
                    time.sleep(1)
                    break
                if total == 0:
                    print("telemetry: the flight controller is sending", flush=True)
                total += len(data)
                for c in clients[:]:
                    try:
                        c.sendall(data)
                    except OSError:
                        drop(c)
            elif r in clients:
                try:
                    data = r.recv(4096)
                except OSError:
                    data = b""
                if not data:
                    drop(r)
                    continue
                deadline = time.monotonic() + 1.0  # a stuck controller must not stall everything
                while data and fd is not None:
                    try:
                        data = data[os.write(fd, data):]
                    except BlockingIOError:
                        if time.monotonic() > deadline:
                            print("telemetry: flight controller stopped taking data, reopening", flush=True)
                            os.close(fd)
                            fd = None
                            break
                        select.select([], [fd], [], 0.2)
                    except OSError:
                        break


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
