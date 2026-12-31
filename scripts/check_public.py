#!/usr/bin/env python3
"""Looks for things that must not be public: e-mail addresses, home folders, computer names, keys, packed archives, places in pictures.

  python3 scripts/check_public.py            # all files in git
Runs on every pull request (.github/workflows/ci.yml). A false alarm: add the exact text to ALLOWED, with the reason.
"""
import pathlib, re, struct, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RULES = {
    "e-mail address": rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?:com|org|net|de|gr|eu|io|me)\b",
    "home folder": rb"(?<![\w.}-])(?:/Users/|/home/|C:\\Users\\)(?!Shared\b)[A-Za-z][A-Za-z0-9._-]+[/\\]",
    "computer name": rb"[A-Za-z0-9-]*(?:MacBook|iMac|Mac-mini|DESKTOP-[A-Z0-9]{5,})[A-Za-z0-9-]*",
    "key": rb"-----BEGIN [A-Z ]*PRIVATE KEY|\bgh[pousr]_[A-Za-z0-9]{20,}|\bsk-ant-[A-Za-z0-9-]{10,}|\bAKIA[0-9A-Z]{16}\b|\bAIza[0-9A-Za-z_-]{30,}",
}
ALLOWED = {
    b"noreply@anthropic.com": "co-author line of the AI tool",
    b"testrealm@host.com": "example in RFC 2617, used by a test",
}
ARCHIVES = (".zip", ".xz", ".gz", ".tar", ".7z", ".ipa", ".dmg")


def has_position(data):
    """True if a picture says where it was taken. The position is stored as numbers, so a search for text does not find it."""
    if b"exif:GPSLatitude" in data:
        return True
    start = data.find(b"Exif\0\0") + 6
    if start < 6:
        start = data.find(b"eXIf") + 4  # PNG
    if start < 4:
        start = data.find(b"EXIF") + 8  # WebP
    exif = data[start:]
    order = {b"II": "<", b"MM": ">"}.get(exif[:2])
    if not order:
        return False
    try:
        first, = struct.unpack_from(order + "I", exif, 4)
        for k in range(struct.unpack_from(order + "H", exif, first)[0]):
            tag, _, _, gps = struct.unpack_from(order + "HHII", exif, first + 2 + 12 * k)
            if tag == 0x8825:  # the block for the position; it may be there without one
                count, = struct.unpack_from(order + "H", exif, gps)
                return any(struct.unpack_from(order + "H", exif, gps + 2 + 12 * j)[0] == 2 for j in range(count))
    except struct.error:
        pass
    return False


found = []
for name in subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout.decode().split("\0"):
    path = ROOT / name
    if not name or not path.is_file():
        continue
    if name.endswith(ARCHIVES):
        found.append(f"{name}: packed archive, nobody sees what is inside")
        continue
    data = path.read_bytes()
    for what, rule in RULES.items():
        if name == "scripts/check_public.py":
            continue
        for m in re.finditer(rule, data):
            if m.group(0) not in ALLOWED:
                line = data.count(b"\n", 0, m.start()) + 1
                found.append(f"{name}:{line}: {what}: {m.group(0)[:60].decode('utf-8', 'replace')}")
    if name.lower().endswith((".heic", ".heif")):
        found.append(f"{name}: photo format that cannot be checked here, save it as .jpg")
    if name.lower().endswith((".jpg", ".jpeg", ".png", ".webp")) and has_position(data):
        found.append(f"{name}: the picture says where it was taken")
print("\n".join(found) or "nothing private found")
sys.exit(1 if found else 0)
