# Design reference: the HTML prototype

`ipad-gcs-ui.html` is the interactive mockup the app's look and layout is built from. `../gui.md` is its written
specification. Neither is shipped in the app; they show testers and developers **what was asked for**.
What was actually built, and what wasn't, is in [`../docs/DESIGN_STATUS.md`](../docs/DESIGN_STATUS.md).

## Open it

1. Download or clone the repo, then open `prototype/ipad-gcs-ui.html` in Chrome, Edge or Safari (double-click works;
   no server needed). It draws a 1366 × 1024 iPad frame; use the top buttons to switch iPad size, theme, Novice/Pro and
   vehicle (Copter/Rover/Sub).
2. **Map imagery is not in the repo.** The cached tiles are third-party imagery (Esri/OSM) that may not be
   redistributed, so `prototype/tiles/` is git-ignored. Without them the map area is a plain dark grid; every panel,
   button and screen still works. To see imagery on your own machine:
   ```bash
   python prototype/fetch_tiles.py                      # default area
   python prototype/fetch_tiles.py --lat 37.98 --lon 23.73
   ```
   This downloads a small set of tiles for personal viewing only. Don't commit them.

## Note

The prototype predates later decisions, so where it and the app differ on purpose, `docs/DESIGN_STATUS.md` says why
(for example: the app uses Apple Maps only, and has no Esri/OSM layers or Altitude Angel airspace).
