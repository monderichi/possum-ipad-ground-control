<p align="center">
  <img src="docs/images/icon.png" alt="Possum Pilot icon: a possum in a helmet riding a drone" height="96">
</p>

# Possum Pilot: iPad ground station for ArduPilot

Possum Pilot is a native iPad app for **copters, rovers, boats and subs** that run ArduPilot. You **fly** from a live map, **plan missions**, **calibrate and set up** the
vehicle and **change parameters**, over Wi-Fi, ExpressLRS, Bluetooth LE, or 4G inside a VPN.

It is **free and open source** (GPLv3): no price, no account, no ads, no tracking.

[![CI](https://github.com/monderichi/possum-ipad-ground-control/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/monderichi/possum-ipad-ground-control/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/monderichi/possum-ipad-ground-control?display_name=release&label=release)](https://github.com/monderichi/possum-ipad-ground-control/releases/latest)

<p align="center">
  <img src="docs/screenshots/01-fly.png" alt="Fly screen: satellite map with a mission, flight display, speed and altitude, and buttons for arming, take-off and return home" width="880">
  <br><em>The Fly screen, connected to a simulated copter that flies a mission</em>
</p>

> **You fly at your own risk.** The app has been tested on a real drone and with simulated copters, rovers and subs. It can arm a vehicle and start its motors: take the propellers off for
> the first tests, and keep your radio transmitter as the main control.

## Quick start

1. Download `PossumPilot-iPad-Sideloadly.ipa` from the [latest release](https://github.com/monderichi/possum-ipad-ground-control/releases/latest).
2. Connect the iPad to a Windows PC or a Mac, drag the file into [Sideloadly](https://sideloadly.io), enter your own free Apple Account and click **Start**. The icon appears on the iPad.
3. On the iPad, trust your account and switch on Developer Mode. [INSTALL.md](INSTALL.md) shows where, and helps if something goes wrong.
4. Open the app and tap **Try the demo**. It replays a recorded flight and sends nothing to any vehicle.

The app is not in the App Store. Apple lets apps from a free account run for **7 days**; then you do step 2 again, and your logs and settings stay. Renew it the day before you fly.

**Contents:** [What it does](#what-it-does) · [Screenshots](#screenshots) · [Connect to a vehicle](#connect-to-a-vehicle) · [Good to know](#good-to-know) ·
[Build it yourself](#build-it-yourself) · [Repository layout](#repository-layout) · [Documentation](#documentation) · [Status](#status) · [Help the project](#help-the-project) ·
[Credits and licence](#credits-and-licence)

## What it does

| Area | What you can do |
|---|---|
| **Fly** | Flight display, live map with trail and home, slide to arm, disarm or return home, take-off, loiter, land, fly to a point, set speed and altitude, spoken warnings |
| **Plan** | Missions, geofences, rally points and survey grids on the map. The app checks after writing that the vehicle has the same mission. Reads and writes `.waypoints` files |
| **Set up** | Pre-arm checks, calibration of accelerometer, compass and radio, flight modes, motor test, battery, failsafes, tuning, backups. Locked while the vehicle is armed |
| **Parameters** | All parameters with search, groups, descriptions and ranges. Save, load and compare `.param` files |
| **Before the flight** | GO, CAUTION or NO-GO from weather, Kp index and airspace. It says UNKNOWN when data is missing or old |
| **Zones and hazards** | No-fly zones with warnings on Fly and Plan, and power lines, railways and schools from OpenStreetMap. Both can be saved for use without internet |
| **Camera** | A live picture behind the horizon: network camera (RTSP, MJPEG), RTP video, or a USB video receiver on iPadOS 17 and later |
| **Learn** | Novice mode limits speed and altitude and explains each step. The academy has lessons and a quiz |
| **Look back** | Every connection is recorded and can be replayed. DataFlash logs can be downloaded and reviewed |
| **Ask Claude** | Optional and read only: Claude Code on your computer can look at status, parameters and logs, to answer "why does it not arm?" ([setup](docs/CLAUDE_ACCESS.md)) |

Zones, hazards and weather are advice only. The built-in airspace source covers the USA; elsewhere import a zone file or use your own openAIP key. Hazards need the address of an
Overpass server. The app asks once before it sends a place to any online service.

## Screenshots

<p align="center">
  <img src="docs/screenshots/02-plan.png" alt="Plan screen: a mission on the map and the list of its waypoints" width="400">
  &nbsp;
  <img src="docs/screenshots/03-setup.png" alt="Setup screen: pre-arm checks and the state of each sensor" width="400">
  <br><em>Plan · Setup</em>
</p>
<p align="center">
  <img src="docs/screenshots/04-params.png" alt="Parameter list with groups, search and values" width="400">
  &nbsp;
  <img src="docs/screenshots/05-novice.png" alt="Novice academy: the parts of a drone explained" width="400">
  <br><em>Parameters · Novice academy</em>
</p>

## Connect to a vehicle

Tap **Connect vehicle** at the top left and choose the link. The first time, iPadOS asks for **Local Network** (or Bluetooth): tap *Allow*, otherwise nothing is found.

| You have | Choose in the app |
|---|---|
| **ExpressLRS** with *Link Mode = MAVLink* and *Backpack Telemetry = WiFi* | Join the Wi-Fi `ExpressLRS TX Backpack ...` (password `expresslrs`), then **ExpressLRS WiFi**. The app reads the ports from the radio |
| **ESP8266 or ESP32** Wi-Fi telemetry | Join its Wi-Fi, then **UDP listen** 14550, or **UDP connect** 192.168.4.1:14550 |
| **Raspberry Pi** or other computer on the vehicle | **TCP**, its address, port 5760. With a camera: [docs/CAMERA_SETUP.md](docs/CAMERA_SETUP.md) |
| **4G** | **4G / Internet**, only inside a VPN such as Tailscale or WireGuard. ExpressLRS can take over when 4G fails (tested in simulation only) |
| **Bluetooth LE** telemetry | **Bluetooth LE**, then pick the device. Classic Bluetooth (SPP) does not work with iPad apps |
| **SITL or MAVProxy** on a computer | `--out udp:<iPad address>:14550` and **UDP listen**, or **TCP** with port 5760 |

MAVLink has no password. Everybody who reaches the port of your vehicle can control it, so never open it to the internet.

## Good to know

- **Change a setting:** open **Params** (Pro mode), wait for the download, tap **Save** for a backup, search for the parameter, type the value and tap **Write to vehicle**. The app then shows
  what the vehicle really stored.
- **Logs** are in the Files app under *On My iPad › Possum Pilot › logs*. They contain the positions of your flights: think before you share one.
- **Maps** come from Apple and need the internet. Offline tiles need your own licensed tile server.
- **Rovers and subs** can be driven with on-screen sticks or a game controller.
- **A narrow radio link is not flooded:** on ExpressLRS and Bluetooth the app asks for less data, and lost parameters and mission items are asked for again.

## Build it yourself

You need a Mac with Xcode and XcodeGen (`brew install xcodegen`), no paid Apple account. This builds the app file into `build/`:

```bash
scripts/package_ipa.sh
```

Every pull request is tested and built by GitHub, and the app file of each run can be downloaded there for 14 days. To run it from Xcode instead, see [INSTALL.md](INSTALL.md#way-3-xcode-for-people-who-change-the-code). Tests and the simulated drone are explained in [testing/README.md](testing/README.md).

## Repository layout

```text
App/                     the iPad app (SwiftUI): links, vehicle, map, video, screens
Packages/MAVLinkKit/     the MAVLink protocol, with unit tests; no user interface
testing/                 simulated drone, ArduPilot in simulation, screen tests
tools/                   code generators, helpers for a Raspberry Pi and the bench
scripts/                 build the app file, take the screenshots, check texts and website
website/                 the project's website
docs/                    guides, roadmap, specifications of the screens
project.yml              project description for XcodeGen (the .xcodeproj is generated)
```

## Documentation

| Document | What it covers |
|---|---|
| [INSTALL.md](INSTALL.md) | Installing and renewing with Sideloadly, SideStore or Xcode, and what to do when it fails |
| [docs/CAMERA_SETUP.md](docs/CAMERA_SETUP.md) | Camera, Raspberry Pi, 4G, and ExpressLRS as a backup |
| [docs/CLAUDE_ACCESS.md](docs/CLAUDE_ACCESS.md) | Read-only access for Claude Code |
| [docs/ROADMAP.md](docs/ROADMAP.md) | What is missing, and ideas |
| [TESTING.md](TESTING.md) | Test plan for a real iPad and a real vehicle |
| [testing/README.md](testing/README.md) | Test tools for developers |
| [docs/CLEANROOM_LOG.md](docs/CLEANROOM_LOG.md) | Where the code comes from |
| [CHANGELOG.md](CHANGELOG.md) | What is new in each version |
| [docs/OPEN_SOURCE.md](docs/OPEN_SOURCE.md) | Why the GPLv3, and how a release is made |

## Status

Version 1.0.0 is the first public version.

- **Tested in simulation:** unit tests, 143 scenarios against a faulty simulated drone, and ArduPilot's own simulator for Copter, Rover and Sub. Results: [testing/FIX_LOG.md](testing/FIX_LOG.md).
- **Tested on a real iPad and a real drone**, among others over ExpressLRS and a Raspberry Pi.
- **Not every function has been tried on a real vehicle yet.** Missing are for example 4G, and real rovers, boats and subs.
- **Not possible or not done:** firmware flashing and ESC calibration (they need USB), several vehicles at once, terrain following, screens of its own for ArduPlane.

## Help the project

Most wanted are **careful tests with real vehicles**, on other iPads, and with rovers, boats and subs. You do not have to be a programmer: [CONTRIBUTING.md](CONTRIBUTING.md) says how to test,
report, translate and write code. Questions go to [Discussions](https://github.com/monderichi/possum-ipad-ground-control/discussions), bugs to
[Issues](https://github.com/monderichi/possum-ipad-ground-control/issues), security problems [privately](SECURITY.md).

## Credits and licence

Made by [monderichi and EliaKr](AUTHORS.md), mostly with AI models under their direction. The app speaks MAVLink, from the project's MIT-licensed definitions, and works with ArduPilot. It is
independent: not affiliated with or endorsed by ArduPilot, Apple or any other ground station.

© 2026 the Possum Pilot authors. Licensed under the [GNU General Public License, version 3](LICENSE), without any warranty. As far as the law allows, the makers are not liable for injury,
damage, loss or fines that result from using the app. Material of others: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
