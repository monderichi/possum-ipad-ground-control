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

GitHub does the work (`.github/workflows/release.yml`); it is free for public repositories.

1. Raise `MARKETING_VERSION` in `project.yml`, write a chapter for the version in `CHANGELOG.md`, and change the version in the *Status* chapter of the README. Merge to `main`.
2. Push a tag with the same number, or choose *Actions > Release > Run workflow*:

   ```bash
   git switch main && git pull && git tag v1.0.1 && git push origin v1.0.1
   ```
3. All tests run again. Then GitHub builds the app and publishes it with its checksum and `apps.json`, from which SideStore and AltStore offer the update. If a test fails, or the version,
   the tag and `CHANGELOG.md` do not fit, nothing is published.
4. Install it on an iPad from the release page, once, before you tell people.
5. If the website changed: *Actions > Website > Run workflow* (`docs/site/WEBSITE.md`).

Anybody can check that GitHub built a file from this source:

```bash
gh attestation verify PossumPilot-iPad-Sideloadly.ipa --repo monderichi/possum-ipad-ground-control
```

The app file is not signed. Signing it for everybody (TestFlight, App Store) needs a paid Apple account and is not planned. The tag of a release has to stay on the source it was built from:
the GPLv3 asks for the source of every published app file.
