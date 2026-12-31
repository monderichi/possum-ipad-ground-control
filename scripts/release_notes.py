#!/usr/bin/env python3
"""Prints the section of the present version from CHANGELOG.md (--version: only the version from project.yml). Fails if there is none."""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
version = re.search(r'MARKETING_VERSION:\s*"([0-9.]+)"', (ROOT / "project.yml").read_text(encoding="utf-8")).group(1)
if "--version" in sys.argv:
    print(version)
    sys.exit()
log = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
m = re.search(rf"^## {re.escape(version)}\b[^\n]*\n(.*?)(?=^## |\Z)", log, re.S | re.M)
if not m or not m.group(1).strip():
    sys.exit(f"CHANGELOG.md has no text for version {version}")
print(m.group(1).strip())
print("\nInstall: [INSTALL.md](https://github.com/monderichi/possum-ipad-ground-control/blob/main/INSTALL.md)")
