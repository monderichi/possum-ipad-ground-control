# Licence and publishing

Possum Pilot is free software under the **GNU General Public License, version 3** (`LICENSE`), like ArduPilot and Mission Planner. You may use, study, change and share it. Whoever passes it
on, changed or not, passes on the source code and the same rights.

## Why the GPLv3

- Code can be shared with ArduPilot and other projects under the same licence.
- Nobody can turn it into a closed product.
- Early versions contained code derived from Mission Planner (GPLv3). It was rewritten (`docs/CLEANROOM_LOG.md`), and the common licence keeps the question of its origin simple.

## Why not the App Store

The App Store's terms add limits that the GPLv3 does not allow ([FSF](https://www.fsf.org/news/2010-05-app-store-compliance)), and it needs a paid Apple account. So the app comes from
GitHub, and everybody signs it with their own free Apple ID: `INSTALL.md`.

## Making a release

1. Update `MARKETING_VERSION` in `project.yml` and merge to `main`.
2. *Actions > Release > Run workflow*, with one or two sentences about what is new. It runs the unit tests, builds the app and publishes it with `apps.json`, the source file for SideStore
   and AltStore.
3. Install it on an iPad from the release page.
4. If the website changed: *Actions > Website > Run workflow* (`docs/site/WEBSITE.md`).

The tag of a release has to stay on the source it was built from: the GPLv3 asks for the source of every published app file.
