#!/usr/bin/env python3
"""Share of a vehicle's parameters that ArduPilot's downloaded docs (apm.pdef.json) describe (LIC-03: nothing is bundled).
  python3 testing/tools/param_meta_coverage.py [FILE.param] [--firmware ArduCopter]
Default FILE = newest .param saved by the harness (testing/.build/home/Documents/params)."""
import glob, json, os, sys
root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
args = [a for a in sys.argv[1:] if not a.startswith("--")]
fw = sys.argv[sys.argv.index("--firmware") + 1] if "--firmware" in sys.argv else "ArduCopter"
f = args[0] if args else max(glob.glob(os.path.join(root, "testing/.build/home*/Documents/params/*.param")), key=os.path.getmtime)
folder = {"ArduRover": "Rover"}.get(fw, fw)
src = next((p for p in (os.path.join(root, "testing/.sitl/pdef", folder, "apm.pdef.json"),
                        os.path.join(root, "testing/.build/pdef", folder + ".apm.pdef.json")) if os.path.exists(p)), None)
groups = json.load(open(src)) if src else {}
meta = {n.split(":")[-1] for g in groups.values() if isinstance(g, dict) for n, v in g.items() if isinstance(v, dict)}
names = [l.split(",")[0].strip() for l in open(f) if "," in l and not l.startswith("#")]
miss = [n for n in names if n not in meta]
print(f"{f}: {len(names)} params, {len(names) - len(miss)} with metadata ({100 * (len(names) - len(miss)) / max(1, len(names)):.1f} %)")
print("missing (first 20):", ", ".join(miss[:20]))
