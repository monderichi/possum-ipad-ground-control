# Contributing

Thank you for helping. You do not have to be a programmer: a careful test on a real iPad with a real vehicle is worth more than most code.

## Ways to help

- **Test.** Follow `TESTING.md` and open an issue with the result, also when everything worked. Say which iPad, iPadOS, vehicle, ArduPilot version and link you used.
- **Report a bug.** Use the bug form. A `.tlog` helps a lot, but **it contains the GPS positions of your flight**: attach it only if you do not mind that everybody sees them.
- **Suggest something.** First look at `docs/ROADMAP.md`, then open an idea.
- **Write code, texts or translations.** For anything larger than a small fix, open an issue first, so that two people do not do the same work.

## Safety comes first

This app moves real vehicles. A change that can arm, start motors, move a vehicle or write settings needs a test against the simulated drone, and the pull request says what
was tested. Never test with propellers on. Failing safe is more important than a nice screen.

## Set up

You need a Mac with Xcode and XcodeGen (`brew install xcodegen`). No paid Apple account is needed.

```bash
testing/unit/run_unit_tests.sh             # protocol tests
testing/unit/typecheck_app.sh              # type-checks the whole app in about 20 seconds
python3 testing/scenarios/run.py -j 4 ci   # the app's real link and vehicle code against a faulty fake drone
scripts/package_ipa.sh                     # builds the app file
```

`testing/README.md` explains the test kit. Python tools and the fake drone also run on Windows and Linux.

## Pull requests

1. Branch from `main`; one topic per pull request.
2. Say what changed, why, and how you tested it. "Not tested on a real iPad" is a good answer, silence is not.
3. Add a line to `testing/FIX_LOG.md` for a fix, and one to `CHANGELOG.md` under *Unreleased* if users notice the change. After a visible change, take the README pictures again (`scripts/readme_screenshots.sh`).
4. GitHub tests every pull request (*CI*): texts and links, website, unit tests, the simulated drone, and an app file you can download from the run. It has to be green.
5. One of the maintainers reviews and merges.

## Licence of your contribution

The project is under the GNU GPL, version 3 (`LICENSE`). By sending a contribution you say that you wrote it or have the right to pass it on, and that it may be published under
this licence. You keep your copyright.

- **Code of others:** only with a licence that fits the GPLv3, and always with the source, the author and the licence written in the file and in `THIRD_PARTY_NOTICES.md`.
- **AI tools** are fine. You are responsible for what you send: read it, test it, and say that you used one.
- **Never** commit keys, passwords, private addresses, or logs with positions of real flights.
