# Third-party notices

Possum Pilot uses the third-party material below. The in-app **About & legal** screen
(`App/UI/AboutLegalView.swift`, reachable from Diagnostics ⓘ and Planner settings) shows the same list;
keep the two in step. Possum Pilot itself is under the GNU GPL, version 3 (`LICENSE`).

## MAVLink message definitions (MIT)

- **What:** message, enum and `MAV_CMD` definitions from `message_definitions/v1.0/common.xml` and
  `ardupilotmega.xml` (and their includes), used to generate the message code and
  `App/Resources/MissionCommands.json` (`tools/gen_mission_cmds_xml.py`).
- **Source:** the MAVLink definitions as shipped in ArduPilot's `modules/mavlink` submodule
  (https://github.com/ArduPilot/mavlink), commit `288b907c384a892c8519bfe271682424b1e1a3a0`
  (2026-04-06), the revision used by the ArduPilot 4.7.3 SITL checkout in `testing/.sitl/ardupilot`.
- **Licence:** the MAVLink project states that "the message definition XML files and the generated
  C-language version of MAVLink ... are made available under the MIT-licence"
  (https://mavlink.io/en/#license). The repository's `COPYING` file describes the generator as
  (L)GPLv3 with an MIT licence for generator output embedded in a product; no generator code is used
  in the app. The repository's MIT text names no copyright holder.
- **MIT licence text:**

  > Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
  > associated documentation files (the "Software"), to deal in the Software without restriction,
  > including without limitation the rights to use, copy, modify, merge, publish, distribute,
  > sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
  > furnished to do so, subject to the following conditions:
  >
  > The above copyright notice and this permission notice shall be included in all copies or
  > substantial portions of the Software.
  >
  > THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT
  > NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
  > NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES
  > OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
  > CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## ArduPilot parameter documentation (GPLv3, downloaded at runtime, not bundled)

- The app does **not** contain ArduPilot's parameter descriptions. When the user taps
  *Download parameter descriptions (from ArduPilot)*, it downloads `apm.pdef.json` from
  `https://autotest.ardupilot.org/Parameters/<ArduCopter|Rover|ArduSub|ArduPlane|AntennaTracker>/apm.pdef.json`,
  stores the file unchanged on the device (Application Support/ParamDocs) and converts it in memory
  (`App/Vehicle/ParamDocs.swift`, own code).
- Wherever descriptions are shown the app says: "Descriptions © ArduPilot contributors, GPLv3,
  downloaded from autotest.ardupilot.org".
- Licence: GNU General Public License v3, https://www.gnu.org/licenses/gpl-3.0.html.

## Mission Planner (GPLv3, development files only)

- `tools/mavlink_defs.json` was extracted from the MAVLink library of Mission Planner (https://github.com/ArduPilot/MissionPlanner, © its authors, GNU GPL version 3);
  `tools/mavlink_ref.py` reads it. `gui.md` and `prototype/ipad-gcs-ui.html` take the starting values for tuning from Mission Planner's `ConfigInitialParams.cs`.
- None of these files is part of the app. Early versions of the app contained code derived from Mission Planner. It was rewritten in December 2026 from written descriptions of
  the behaviour (`docs/CLEANROOM_LOG.md`), by AI models that may know Mission Planner from their training. So we name it here as a source: thank you to Michael Oborne and everybody
  who wrote it.

## Apple MapKit

- The only built-in maps are Apple Maps (standard, satellite, hybrid) through MapKit, under the Apple
  Developer Program License Agreement and MapKit terms. MapKit draws Apple's own attribution and
  "Legal" link on every map; the app keeps it visible and never caches Apple map tiles.

## Custom tile server (user-supplied)

- Users can add their own tile server (URL template, attribution text, optional API key). The user is
  responsible for having a licence for that server and for following its terms. The app shows the
  user's attribution on the Fly and Plan maps, and stores tiles or saves offline areas only after the
  user turns on *I have the right to cache these tiles*.

## MET Norway Weather API (CC BY 4.0)

- **What:** pre-flight surface wind, gusts, direction, temperature and precipitation forecasts via
  Locationforecast 2.0 (`https://api.met.no/weatherapi/locationforecast/2.0/complete`).
- **Licence:** Creative Commons Attribution 4.0 International (CC BY 4.0),
  https://api.met.no/doc/License. Based on data from MET Norway (Norwegian Meteorological Institute). Changes: units converted; wind at 80 m and 120 m is the app's own estimate.

## NOAA SWPC Space Weather (Public Domain)

- **What:** planetary geomagnetic Kp index (`https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json`).
- **Licence:** US Government work, Public Domain (`https://www.swpc.noaa.gov/`).

## FAA Open Data Airspace (Public Domain)

- **What:** default United States Class & Special Use Airspace zones via FAA ArcGIS Open Data
  (`https://adds-faa.opendata.arcgis.com/`). Advisory only; verify official local NOTAMs / CAA maps.
- **Licence:** US Government work, Public Domain.

## OpenStreetMap ground hazards (ODbL 1.0)

- **What:** power lines, substations, railways, main roads, schools, hospitals, pedestrian areas and tall structures,
  loaded on request from an Overpass server and stored on the iPad (`App/Map/GroundHazardService.swift`).
- **Licence:** data © OpenStreetMap contributors, Open Database License 1.0
  (https://www.openstreetmap.org/copyright). Credited on the map and in About. No map tiles are used.
- **Server:** none is built in. The user enters the address of an Overpass server they run or may use (Setup > Conditions &
  NFZ) and is responsible for its rules; the public `overpass-api.de` excludes commercial apps. A database made from this data must be offered under ODbL too.

## openAIP airspace (CC BY-NC 4.0, only with the user's own key)

- **What:** airspace of the country around a place, from `https://api.core.openaip.net`, if the user chooses it and enters a key. Only the zones near the place are shown.
- **Licence:** Creative Commons Attribution-NonCommercial 4.0 International, https://creativecommons.org/licenses/by-nc/4.0/. openaip.net says that third parties may ship the data with paid
  applications if they do not sell the data on its own (read on 2026-12-30). Possum Pilot is free.

## Custom weather & airspace providers (user-supplied)

- Users can optionally switch Flight Conditions to a custom Open-Meteo endpoint (note: Open-Meteo's
  hosted free endpoint is non-commercial; commercial use requires a paid plan or self-hosted server),
  or switch airspace to OpenAIP (CC BY-NC 4.0; with the user's own API key and license confirmation), a custom
  GeoJSON URL template, or local GeoJSON / OpenAir (`.txt`) files. The user is responsible for
  complying with the chosen provider's licence and attribution terms.

## SF Symbols

- Icons are Apple SF Symbols, used as system-provided symbols under Apple's terms for SF Symbols.

## Trademarks

ArduPilot, MAVLink, PX4, ExpressLRS, Mission Planner, QGroundControl, Raspberry Pi, Claude, Anthropic, openAIP, OpenStreetMap, Apple and iPad are names or trademarks of their owners. ArduPilot is a registered trademark in the United States. Possum Pilot works with ArduPilot vehicles. It is an independent product, not affiliated with, sponsored or endorsed by any of them.

## Not third-party material

- The app icon and logo (`App/Assets.xcassets`, `possum-pilot-logo.jpg`): made by the authors with an AI image tool.
