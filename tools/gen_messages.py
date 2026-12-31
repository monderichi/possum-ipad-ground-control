# Clean-room reimplementation from public specifications (mavlink.io "Serialization" and "Message Definitions",
# MAVLink XML at ArduPilot/mavlink 288b907c384a892c8519bfe271682424b1e1a3a0, docs/cleanroom/Messages.md);
# see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.
"""Generate MAVLinkKit's Swift message table from the upstream MAVLink XML.

Usage:
    python3 -I tools/gen_messages.py [--xml-dir DIR] [--root all.xml] [--out FILE] [--dump-json FILE]

Standard library only. Reads <root> (default all.xml) and follows <include> recursively, each file once.
Field wire order, CRC_EXTRA and payload lengths follow mavlink.io "Serialization".
"""

import argparse
import json
import os
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEFAULT_XML_DIR = os.path.join(ROOT, "upstream", "message_definitions", "v1.0")
DEFAULT_OUT = os.path.join(ROOT, "Packages", "MAVLinkKit", "Sources", "MAVLinkKit", "Generated",
                           "MAVLinkMessages.swift")
XML_REPO = "https://github.com/ArduPilot/mavlink"
COMMIT_FILE = os.path.join(ROOT, "upstream", "MAVLINK_COMMIT.txt")

# base type -> (size in bytes, Swift type, reader accessor)
TYPES = {
    "uint8_t": (1, "UInt8", "uint8"),
    "int8_t": (1, "Int8", "int8"),
    "char": (1, "UInt8", "uint8"),
    "uint16_t": (2, "UInt16", "uint16"),
    "int16_t": (2, "Int16", "int16"),
    "uint32_t": (4, "UInt32", "uint32"),
    "int32_t": (4, "Int32", "int32"),
    "float": (4, "Float", "float"),
    "uint64_t": (8, "UInt64", "uint64"),
    "int64_t": (8, "Int64", "int64"),
    "double": (8, "Double", "double"),
}

SWIFT_KEYWORDS = set("""associatedtype class deinit enum extension fileprivate func import init inout internal let open
operator private protocol public rethrows static struct subscript typealias var break case continue default defer do
else fallthrough for guard if in repeat return switch where while as catch false is nil super self Self throw throws
true try Type Protocol any some""".split())


class GenError(Exception):
    pass


def x25(data, crc=0xFFFF):
    """CRC-16/MCRF4XX ("X.25" in MAVLink terms): reflected poly 0x8408, no final XOR."""
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0x8408 if crc & 1 else crc >> 1
    return crc & 0xFFFF


def parse_type(text):
    """'uint16_t[4]' -> ('uint16_t', 4); 'float' -> ('float', 0); 'uint8_t_mavlink_version' -> ('uint8_t', 0)."""
    t = text.strip()
    n = 0
    if "[" in t:
        base, rest = t.split("[", 1)
        if not rest.endswith("]"):
            raise GenError("bad array type %r" % text)
        n = int(rest[:-1])
        if n < 1:
            raise GenError("bad array length in %r" % text)
        t = base.strip()
    if t == "uint8_t_mavlink_version":
        t = "uint8_t"
    if t not in TYPES:
        raise GenError("unknown field type %r" % text)
    return t, n


def load_messages(xml_dir, root_file):
    """Returns the list of messages from root_file and everything it includes (each file once)."""
    seen_files = []
    messages = []

    def visit(fname):
        if fname in seen_files:
            return
        seen_files.append(fname)
        path = os.path.join(xml_dir, fname)
        tree = ET.parse(path)
        top = tree.getroot()
        for inc in top.findall("include"):
            visit(inc.text.strip())
        msgs = top.find("messages")
        if msgs is None:
            return
        for m in msgs.findall("message"):
            fields = []
            in_ext = False
            for child in m:
                if child.tag == "extensions":
                    in_ext = True
                elif child.tag == "field":
                    base, n = parse_type(child.get("type"))
                    fields.append({"name": child.get("name"), "type": base, "array": n, "ext": in_ext})
            messages.append({"id": int(m.get("id")), "name": m.get("name"), "file": fname, "fields": fields})

    visit(root_file)
    return seen_files, messages


def layout(msg):
    base = [f for f in msg["fields"] if not f["ext"]]
    ext = [f for f in msg["fields"] if f["ext"]]
    ordered = sorted(base, key=lambda f: -TYPES[f["type"]][0]) + ext  # sorted() is stable
    off = 0
    for f in ordered:
        f["offset"] = off
        off += TYPES[f["type"]][0] * max(1, f["array"])
    msg["ordered"] = ordered
    msg["length"] = off
    msg["min_length"] = sum(TYPES[f["type"]][0] * max(1, f["array"]) for f in base)
    if msg["length"] > 255:
        raise GenError("%s: payload %d > 255 bytes" % (msg["name"], msg["length"]))
    text = bytearray((msg["name"] + " ").encode("ascii"))
    for f in ordered:
        if f["ext"]:
            continue
        text += (f["type"] + " ").encode("ascii")
        text += (f["name"] + " ").encode("ascii")
        if f["array"]:
            text.append(f["array"])
    crc = x25(text)
    msg["crc_extra"] = (crc & 0xFF) ^ (crc >> 8)


def type_name(msg_name):
    return "".join(p[:1].upper() + p[1:].lower() for p in msg_name.split("_") if p)


def prop_name(field_name):
    parts = [p for p in field_name.split("_") if p]
    if not parts:
        raise GenError("empty field name")
    return parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])


def ident(name):
    return "`%s`" % name if name in SWIFT_KEYWORDS else name


def swift_field_type(f):
    t = TYPES[f["type"]][1]
    return "[%s]" % t if f["array"] else t


def default_value(f):
    if f["array"]:
        return "[%s](repeating: 0, count: %d)" % (TYPES[f["type"]][1], f["array"])
    return "0"


def emit_struct(msg, out):
    tn = msg["swift"]
    out.append("    public struct %s: MAVLinkMessage, Equatable {" % tn)
    out.append('        public static let mavInfo = MAVMessageInfo(id: %d, name: "%s", crcExtra: %d, minLength: %d, '
               'length: %d)' % (msg["id"], msg["name"], msg["crc_extra"], msg["min_length"], msg["length"]))
    out.append("")
    for f in msg["ordered"]:
        line = "        public var %s: %s" % (ident(f["prop"]), swift_field_type(f))
        if f["ext"]:
            line += "  // extension field"
        out.append(line)
    out.append("")
    params = ["%s: %s = %s" % (ident(f["prop"]), swift_field_type(f), default_value(f)) for f in msg["ordered"]]
    out.append("        public init(")
    for i, p in enumerate(params):
        out.append("            " + p + ("," if i < len(params) - 1 else ""))
    out.append("        ) {")
    for f in msg["ordered"]:
        out.append("            self.%s = %s" % (ident(f["prop"]), ident(f["prop"])))
    out.append("        }")
    out.append("")
    out.append("        public init(payload p: MAVLinkPayloadReader) {")
    for f in msg["ordered"]:
        size, _, acc = TYPES[f["type"]]
        if f["array"]:
            out.append("            self.%s = (0..<%d).map { p.%s(%d + $0 * %d) }"
                       % (ident(f["prop"]), f["array"], acc, f["offset"], size))
        else:
            out.append("            self.%s = p.%s(%d)" % (ident(f["prop"]), acc, f["offset"]))
    out.append("        }")
    out.append("")
    out.append("        public func encode(into w: inout MAVLinkPayloadWriter) {")
    for f in msg["ordered"]:
        size = TYPES[f["type"]][0]
        if f["array"]:
            out.append("            for i in 0..<Swift.min(%d, self.%s.count) { w.put(self.%s[i], %d + i * %d) }"
                       % (f["array"], ident(f["prop"]), ident(f["prop"]), f["offset"], size))
        else:
            out.append("            w.put(self.%s, %d)" % (ident(f["prop"]), f["offset"]))
    out.append("        }")
    out.append("    }")


def generate(xml_dir, root_file):
    files, messages = load_messages(xml_dir, root_file)
    by_id = {}
    for m in messages:
        if m["id"] in by_id:
            raise GenError("duplicate message id %d: %s (%s) and %s (%s)" % (
                m["id"], by_id[m["id"]]["name"], by_id[m["id"]]["file"], m["name"], m["file"]))
        by_id[m["id"]] = m
    names = {}
    for m in messages:
        layout(m)
        m["swift"] = type_name(m["name"])
        if m["swift"] in names:
            raise GenError("duplicate Swift type name %s (%s, %s)" % (m["swift"], names[m["swift"]], m["name"]))
        names[m["swift"]] = m["name"]
        props = set()
        for f in m["fields"]:
            f["prop"] = prop_name(f["name"])
            if f["prop"] in props:
                raise GenError("%s: duplicate property %s" % (m["name"], f["prop"]))
            props.add(f["prop"])
    return files, sorted(messages, key=lambda m: m["id"])


def render(files, messages, commit, root_file):
    out = []
    out.append("// Clean-room reimplementation from public specifications (mavlink.io \"Serialization\" and \"Message "
               "Definitions\",")
    out.append("// MAVLink XML at %s commit %s); see docs/CLEANROOM_LOG.md. Not derived from Mission Planner." %
               (XML_REPO, commit))
    out.append("//")
    out.append("// GENERATED FILE - do not edit.")
    out.append("// Regenerate with: python3 -I tools/gen_messages.py")
    out.append("// Source: %s, message_definitions/v1.0/%s at commit %s" % (XML_REPO, root_file, commit))
    out.append("// Files: %s" % ", ".join(files))
    out.append("// Messages: %d (%d with id < 256)" % (len(messages), sum(1 for m in messages if m["id"] < 256)))
    out.append("// swiftlint:disable all")
    out.append("")
    out.append("/// Namespace for the generated MAVLink message structs.")
    out.append("public enum MAV {}")
    out.append("")
    out.append("public enum MAVLinkMessages {")
    out.append("    /// Table entry for a message id, nil if the id is not in the generated set.")
    out.append("    public static func info(for id: UInt32) -> MAVMessageInfo? {")
    out.append("        switch id {")
    for m in messages:
        out.append("        case %d: return MAV.%s.mavInfo" % (m["id"], m["swift"]))
    out.append("        default: return nil")
    out.append("        }")
    out.append("    }")
    out.append("")
    out.append("    /// Decodes a payload (zero-extended to the message's full length), nil for unknown ids.")
    out.append("    public static func decode(id: UInt32, payload: [UInt8]) -> MAVLinkMessage? {")
    out.append("        switch id {")
    for m in messages:
        out.append("        case %d: return MAV.%s(payload: MAVLinkPayloadReader(payload, length: %d))"
                   % (m["id"], m["swift"], m["length"]))
    out.append("        default: return nil")
    out.append("        }")
    out.append("    }")
    out.append("}")
    out.append("")
    out.append("extension MAV {")
    for i, m in enumerate(messages):
        if i:
            out.append("")
        out.append("    // %s (id %d, %s)" % (m["name"], m["id"], m["file"]))
        emit_struct(m, out)
    out.append("}")
    out.append("")
    return "\n".join(out)


def dump(messages):
    return [{
        "id": m["id"], "name": m["name"], "swift": m["swift"], "crc_extra": m["crc_extra"],
        "min_length": m["min_length"], "length": m["length"],
        "fields": [{"name": f["name"], "prop": f["prop"], "type": f["type"], "swift_type": swift_field_type(f),
                    "array_length": f["array"], "offset": f["offset"], "extension": f["ext"]}
                   for f in m["ordered"]],
    } for m in messages]


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--xml-dir", default=DEFAULT_XML_DIR)
    ap.add_argument("--root", default="all.xml")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--commit", default=None, help="XML commit to record (default: upstream/MAVLINK_COMMIT.txt)")
    ap.add_argument("--dump-json", default=None)
    a = ap.parse_args(argv)
    commit = a.commit
    if commit is None:
        with open(COMMIT_FILE) as fh:
            commit = fh.read().strip()
    try:
        files, messages = generate(a.xml_dir, a.root)
    except GenError as e:
        sys.stderr.write("gen_messages: error: %s\n" % e)
        return 1
    text = render(files, messages, commit, a.root)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "w", newline="\n") as fh:
        fh.write(text)
    if a.dump_json:
        with open(a.dump_json, "w", newline="\n") as fh:
            json.dump(dump(messages), fh, indent=1, sort_keys=True)
            fh.write("\n")
    print("gen_messages: %d messages (%d with id < 256), max payload %d, files: %s -> %s" % (
        len(messages), sum(1 for m in messages if m["id"] < 256), max(m["length"] for m in messages),
        " ".join(files), a.out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
