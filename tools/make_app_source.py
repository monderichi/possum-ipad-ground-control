#!/usr/bin/env python3
"""Writes apps.json, the source file from which SideStore and AltStore Classic install and update the app.

Format: https://faq.altstore.io/developers/make-a-source. AltStore refuses an app whose permission texts differ from the
source, so they are read from the app file itself.
"""
import argparse, datetime, json, pathlib, plistlib, re, zipfile

ap = argparse.ArgumentParser()
ap.add_argument("ipa", type=pathlib.Path)
ap.add_argument("--url", required=True, help="address the app file is downloaded from")
ap.add_argument("--repo", required=True, help="owner/name on GitHub")
ap.add_argument("--notes", default="")
ap.add_argument("--out", type=pathlib.Path, required=True)
a = ap.parse_args()

with zipfile.ZipFile(a.ipa) as z:
    name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(z.read(name))

raw = f"https://raw.githubusercontent.com/{a.repo}/main"
shots = ["01-fly", "02-plan", "03-setup", "04-params", "05-novice", "06-actions"]
source = {
    "name": "Possum Pilot",
    "subtitle": "Free iPad ground station for ArduPilot vehicles",
    "website": f"https://github.com/{a.repo}",
    "iconURL": f"{raw}/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "tintColor": "#0A9BE0",
    "apps": [{
        "name": "Possum Pilot",
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": "The Possum Pilot authors",
        "subtitle": "Ground station for ArduPilot vehicles",
        "localizedDescription": "Fly, plan missions, set up and tune ArduPilot copters, rovers, boats and subs from an iPad. "
                                "Free and open source (GPLv3).\n\nYou fly at your own risk. The app can arm a real vehicle and start its motors.",
        "iconURL": f"{raw}/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
        "tintColor": "#0A9BE0",
        "category": "utilities",
        "screenshots": {"ipad": [{"imageURL": f"{raw}/docs/screenshots/{s}.png", "width": 1600, "height": 1200} for s in shots]},
        "versions": [{
            "version": info["CFBundleShortVersionString"],
            "buildVersion": info["CFBundleVersion"],
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": a.notes,
            "downloadURL": a.url,
            "size": a.ipa.stat().st_size,
            "minOSVersion": info["MinimumOSVersion"],
        }],
        "appPermissions": {
            "entitlements": [],
            "privacy": {k: v for k, v in sorted(info.items()) if k.endswith("UsageDescription")},
        },
    }],
    "news": [],
}
a.out.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
app = source["apps"][0]
print(app["bundleIdentifier"], app["versions"][0]["version"], app["versions"][0]["buildVersion"], "permissions:", ", ".join(app["appPermissions"]["privacy"]))
