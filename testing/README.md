# testing/: break-test kit (see ../TESTING_RESULTS.md for results)

Needs only macOS + Command Line Tools (Swift 5.9+) + python3 (stdlib); the UI runs (`sim/`) also need Xcode. Nothing here touches real hardware:
every vehicle binds to 127.0.0.1.

| Path | What |
|---|---|
| `unit/run_unit_tests.sh` | Runs MAVLinkKit's XCTest suite + `unit/extra/*.swift` through an XCTest stand-in (CLT has no XCTest). |
| `harness/build_harness.sh` | Builds the headless GCS: the app's real `App/Link`, `App/Vehicle`, `App/Storage` + `harness/Sources`. |
| `fake_drone/fake_drone.py` | Scriptable fake ArduCopter with ~35 faults; runtime control over UDP 17001. `--help` lists them. |
| `fake_drone.py --backup-udp PORT` | A second link to the same drone (the ExpressLRS backpack beside 4G). `link main\|backup\|up off\|on` cuts one. Scenarios `nc_backup_*`, `UITests/BackupLinkUITests.swift`. |
| `fake_drone/fault_proxy.py` | UDP proxy: loss, latency, jitter, dup, reorder, corrupt, blackout. |
| `scenarios/run.py` | Starts drone/proxy/SITL + harness for a scenario, verdict PASS/FAIL/CRASH. `all`, `probes`, `sitl`, `--list`. |
| `scenarios/<name>.sh` | One-command repro per scenario (wraps run.py). |
| `sitl/build_sitl.sh` | Builds ArduCopter 4.7.3 SITL into `.sitl/` (~1.5 GB; delete afterwards). |
| `sim/sim.sh` | iPad Simulator build/boot/run/screenshot + `uitest` (needs Xcode + iOS runtime; not run yet). |
| `sim/fake_camera.py` | Test cameras for `CameraUITests` (RTSP, MJPEG, UDP; frozen, late, lossy, with login). `sim.sh uitest` starts it. |
| `sim/pi_link_phases.sh`, `UITests/PiLinkUITests.swift` | A flight over a companion computer whose network gets weak, drops out and returns. See below. |
| `sim/catalyst.sh` | Builds the unmodified app as a Mac Catalyst app and runs the XCUITests (`sim/UITests`) against the fake drone. Needs Xcode + xcodegen, no iOS runtime. |
| `tools/tlog_trace.py`, `tools/param_meta_coverage.py` | Message trace of a recorded .tlog; metadata coverage of a saved .param. |
| `evidence/` | Crash frames referenced by TESTING_RESULTS.md. The screenshots named there showed the app under an earlier name and were left out. |
| `scenarios/run.py -j N` | Parallel runs: each worker gets its own ports, SITL instance and Documents folder. |
| `logs/`, `artifacts/`, `.build/`, `.sitl/`, `.venv/` | Generated; safe to delete. |

The harness redirects the app's Documents folder to `testing/.build/home` (CFFIXED_USER_HOME) and disables speech.

## Stand-in Raspberry Pi

`PiLinkUITests` flies a simulated drone through a companion computer. Without a Pi, a Debian 13 virtual machine does (used on
2026-12-24: QEMU, 4 CPUs, 1.5 GB, official `debian-13-generic-amd64` cloud image):

1. Give the VM a second serial port that is a TCP client of SITL's telemetry port:
   `-chardev socket,id=fc,host=127.0.0.1,port=5763,reconnect-ms=2000 -serial chardev:fc`; start `arducopter ... --serial2 tcp:3`.
2. In the VM follow `docs/CAMERA_SETUP.md` (serial device `/dev/ttyS1`), then `sudo modprobe vivid n_devs=1 node_types=0x1` for a
   virtual USB camera and `bash pi_camera.sh usb`.
3. `TEST_RUNNER_PI_HOST=<VM address> TEST_RUNNER_PI_PHASES=1 testing/sim/sim.sh uitest BreakTestUITestsPiLink/test_flyOverThePi`.
   When its log says `PI-PHASES-START`, run `sudo bash pi_link_phases.sh` in the VM.

The drone at that address gets armed and takes off: **never point PI_HOST at a real vehicle.**
