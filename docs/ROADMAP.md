# What is missing, and ideas

Checked against the code of 1.0.0 on 2026-12-31. The order is a proposal; the size is a rough guess (S small, M medium, L large). Want to do one? Open an issue first.

## 1. Most important

| What | Why | Size |
|---|---|---|
| **More real flights**, step by step: bench, hover, mission, return home | the app has been tested on one real drone; every other vehicle can show something new | S, needs pilots |
| **Reports about writing settings and missions to real vehicles** | tested most in simulation | S, needs a vehicle |
| **Tests by others**: other iPads, rovers, boats, subs, 4G | one copter and one iPad are not enough | ongoing |
| **Installing with SideStore**, tried once from start to finish | it renews the app on the iPad itself | S |

## 2. Quick wins

| Idea | For whom | Size |
|---|---|---|
| Bring back the button for the public hazard server, with its rule "light use" | everybody; it was removed while the app was going to be paid | S |
| Reminder "this copy expires in 2 days" in the app | everybody with a free Apple ID, so that nobody stands at the field with a dead app | S |
| Translations: the texts are fixed in the code today. Greek first | beginners | M |
| KML import and export for missions and fences | survey, search and rescue | S |
| Read `.plan` files of QGroundControl | people who switch | S |
| Larger text sizes, and VoiceOver on all screens | people with weak eyes, and everybody in bright sun | M |
| Short videos: install, connect ExpressLRS, first mission | beginners | S |

## 3. Bigger things that pilots will ask for

| Idea | Why | Size |
|---|---|---|
| **ArduPlane and VTOL**: the app knows the name of a plane but has no own setup and flight screens for it | probably the largest missing group of users | L |
| **Offline maps from a file** (MBTiles or PMTiles) | maps at the field without internet and without an own map server | M |
| **MAVFTP**: load parameters and logs as files | much faster than one by one | M |
| **RTK corrections** (NTRIP) sent to the vehicle | centimetre positions for survey and farming | M |
| **MAVLink signing** | protects against strangers who send commands on the same link | M |
| **Terrain**: height profile under a mission, and following the ground | hills are dangerous for missions with a fixed height | L |
| **Log check**: vibration, compass, battery and GPS explained in plain words after a flight | beginners cannot read graphs | M |
| **Remote ID status** | required for many drones in the EU and USA | M |
| **Official European drone zones** from the member states | openAIP needs a key and shows aviation airspace, not all drone zones | L |
| **iPhone version**, reduced to flying and status | many people have no iPad | L |
| **Several vehicles** at once | swarms, boat plus drone | L |

## 4. What makes this app special: build on it

- **Novice mode and academy.** Add lessons with the demo flight: "what happens when the battery gets low?"
- **ExpressLRS straight to the iPad**, without a computer. Write a good guide with pictures for it.
- **A bad link is handled well** (simulated with 25 to 30 % loss). Show the link quality more openly in the flight screen.
- **Claude access** (read only). Next: a report after each flight. It must stay read only.

## 5. Not possible on an iPad

Firmware flashing, ESC calibration and a drone on the iPad's USB port; classic Bluetooth modules; receiving UDP broadcast without a special permission from Apple.

## 6. Known gaps in the code

- With openAIP, a country that only touches the edge of the search area can be missed (the page says so).
- The change from 4G to ExpressLRS was only tested in simulation.
- Split View and Stage Manager were not tried on a real iPad.
- The test tools `tools/mavlink_ref.py` and `tools/mavlink_defs.json` go back to Mission Planner's MAVLink library. The GPLv3 allows it and `THIRD_PARTY_NOTICES.md` names it, but
  they could be built from the official definitions with `tools/gen_messages.py --dump-json`.
