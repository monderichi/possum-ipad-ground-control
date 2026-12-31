# Clean-room reimplementation from public specifications (docs/cleanroom/Messages.md section 5, MAVLink XML at
# ArduPilot/mavlink 288b907c384a892c8519bfe271682424b1e1a3a0); see docs/CLEANROOM_LOG.md. Not derived from Mission
# Planner.
"""Build Tests/MAVLinkKitTests/Fixtures/mavlink_packets.json with pymavlink as an external encoding oracle,
and cross-check the generated message table (tools/gen_messages.py) against pymavlink's XML parser.

Usage:
    python3 -I tools/make_fixtures.py [--pymavlink-parent DIR] [--xml-dir DIR] [--out FILE] [--seed N]

pymavlink is only *executed* (LGPL, test oracle). Nothing from it is copied into shipped sources.
--pymavlink-parent is the directory that contains the `pymavlink` package (default: oracle/).
The generated pymavlink dialect goes to testing/.oracle/ (scratch, not shipped).
"""

import argparse
import importlib
import json
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import gen_messages  # noqa: E402  (own generator: table cross-check)

INT_RANGES = {
    "uint8_t": (0, 0xFF), "int8_t": (-0x80, 0x7F), "char": (0, 0xFF),
    "uint16_t": (0, 0xFFFF), "int16_t": (-0x8000, 0x7FFF),
    "uint32_t": (0, 0xFFFFFFFF), "int32_t": (-0x80000000, 0x7FFFFFFF),
    "uint64_t": (0, 0xFFFFFFFFFFFFFFFF), "int64_t": (-0x8000000000000000, 0x7FFFFFFFFFFFFFFF),
}


def oracle_dialect(xml_dir, out_dir):
    from pymavlink.generator import mavgen
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, "oracle_all.py")
    opts = mavgen.Opts(out, wire_protocol="2.0", language="Python3", validate=False)
    if not mavgen.mavgen(opts, [os.path.join(xml_dir, "all.xml")]):
        raise SystemExit("pymavlink mavgen failed")
    sys.path.insert(0, out_dir)
    return importlib.import_module("oracle_all")


def cross_check(xml_dir, table):
    """Our table vs pymavlink's mavparse of the same XML (Messages.md section 6.1)."""
    from pymavlink.generator import mavparse
    files, _ = gen_messages.load_messages(xml_dir, "all.xml")
    theirs = {}
    for f in files:
        x = mavparse.MAVXML(os.path.join(xml_dir, f), wire_protocol_version="2.0")
        for m in x.message:
            theirs[m.id] = m
    errors = []
    if set(theirs) != {m["id"] for m in table}:
        errors.append("id sets differ: only pymavlink %s, only ours %s" % (
            sorted(set(theirs) - {m["id"] for m in table}), sorted({m["id"] for m in table} - set(theirs))))
    for m in table:
        t = theirs.get(m["id"])
        if t is None:
            continue
        if (t.name, t.crc_extra, t.wire_min_length, t.wire_length) != (
                m["name"], m["crc_extra"], m["min_length"], m["length"]):
            errors.append("%s: table (%s,%s,%s,%s) vs pymavlink (%s,%s,%s,%s)" % (
                m["name"], m["name"], m["crc_extra"], m["min_length"], m["length"],
                t.name, t.crc_extra, t.wire_min_length, t.wire_length))
        ours = [(f["name"], f["offset"], f["array"], f["type"]) for f in m["ordered"]]
        base = lambda ty: "uint8_t" if ty == "uint8_t_mavlink_version" else ty  # noqa: E731
        their = [(f.name, f.wire_offset, f.array_length, base(f.type)) for f in t.ordered_fields]
        if ours != their:
            errors.append("%s: field layout differs\n  ours   %s\n  theirs %s" % (m["name"], ours, their))
    return errors


def random_value(rng, f, zero):
    ty, n = f["type"], f["array"]

    def one():
        if zero:
            return 0
        if ty in ("float", "double"):
            return rng.randint(-80000, 80000) / 8.0
        lo, hi = INT_RANGES[ty]
        return rng.randint(lo, hi)

    if n:
        if ty == "char":
            return bytes(0 if zero else rng.randint(0, 255) for _ in range(n))
        return [one() for _ in range(n)]
    if ty == "char":
        return bytes([one()])
    return one()


def text_of(f, v):
    """JSON form: integers in decimal, floats in shortest round-trip text, char[N] as a list of byte values."""
    def scalar(x):
        if f["type"] in ("float", "double"):
            return repr(float(x))
        return str(int(x))
    if f["array"]:
        return [str(b) for b in v] if f["type"] == "char" else [scalar(x) for x in v]
    if f["type"] == "char":
        return str(v[0])
    return scalar(v)


def build(table, dialect, seed):
    rng = random.Random(seed)
    fixtures = []
    k = 0
    for m in table:
        cls = dialect.mavlink_map[m["id"]]
        # constructor argument order = XML field order (pymavlink's fieldnames)
        for variant in (0, 1):
            values = {}
            for i, f in enumerate(m["ordered"]):
                values[f["name"]] = random_value(rng, f, zero=(variant == 1 and i > 0))
            sysid, compid, seq = 1 + (k % 250), 1 + ((7 * k) % 250), k % 256
            entry = {"id": m["id"], "name": m["name"], "variant": variant, "sysid": sysid, "compid": compid,
                     "seq": seq, "fields": {f["name"]: text_of(f, values[f["name"]]) for f in m["ordered"]}}
            for ver in ("v2", "v1"):
                if ver == "v1" and m["id"] >= 256:
                    continue
                mav = dialect.MAVLink(None, srcSystem=sysid, srcComponent=compid)
                mav.seq = seq
                if ver == "v1":
                    mav.WIRE_PROTOCOL_VERSION = "1.0"
                msg = cls(*[values[n] for n in cls.fieldnames])
                buf = msg.pack(mav, force_mavlink1=(ver == "v1"))
                entry[ver] = bytes(buf).hex().upper()
            fixtures.append(entry)
            k += 1
    return fixtures


def self_check(table, fixtures, dialect):
    """Decode every fixture back with pymavlink; the header fields must match."""
    errors = []
    for fx in fixtures:
        for ver in ("v2", "v1"):
            if ver not in fx:
                continue
            mav = dialect.MAVLink(None)
            mav.robust_parsing = False
            raw = bytes.fromhex(fx[ver])
            msgs = mav.parse_buffer(raw) or []
            if len(msgs) != 1 or msgs[0].get_msgId() != fx["id"]:
                errors.append("%s %s variant %d: oracle re-parse gave %r" % (fx["name"], ver, fx["variant"], msgs))
                continue
            h = msgs[0].get_header()
            if (h.srcSystem, h.srcComponent, h.seq) != (fx["sysid"], fx["compid"], fx["seq"]):
                errors.append("%s %s: header mismatch" % (fx["name"], ver))
            if (raw[0] == 0xFE) != (ver == "v1"):
                errors.append("%s %s: wrong STX %02X" % (fx["name"], ver, raw[0]))
    return errors


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--pymavlink-parent", default=os.path.join(ROOT, "oracle"))
    ap.add_argument("--xml-dir", default=gen_messages.DEFAULT_XML_DIR)
    ap.add_argument("--out", default=os.path.join(ROOT, "Packages", "MAVLinkKit", "Tests", "MAVLinkKitTests",
                                                  "Fixtures", "mavlink_packets.json"))
    ap.add_argument("--seed", type=int, default=20261202)
    a = ap.parse_args(argv)
    sys.path.insert(0, os.path.abspath(a.pymavlink_parent))

    _, table = gen_messages.generate(a.xml_dir, "all.xml")
    errors = cross_check(a.xml_dir, table)
    if errors:
        print("TABLE CROSS-CHECK FAILED:\n" + "\n".join(errors))
        return 1
    print("table cross-check vs pymavlink mavparse: %d messages identical" % len(table))

    dialect = oracle_dialect(a.xml_dir, os.path.join(ROOT, "testing", ".oracle"))
    fixtures = build(table, dialect, a.seed)
    errors = self_check(table, fixtures, dialect)
    if errors:
        print("FIXTURE SELF-CHECK FAILED:\n" + "\n".join(errors[:20]))
        return 1
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w", newline="\n") as fh:
        json.dump(fixtures, fh, indent=1)
        fh.write("\n")
    n1 = sum(1 for f in fixtures if "v1" in f)
    print("fixtures: %d entries, %d v2 + %d v1 frames -> %s" % (len(fixtures), len(fixtures), n1, a.out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
