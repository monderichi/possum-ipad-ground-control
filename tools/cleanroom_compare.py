#!/usr/bin/env python3
"""Compare rewritten files with their old versions (clean-room record, docs/cleanroom/SCREENS-PROCESS.md).

  tools/cleanroom_compare.py OLD_ROOT NEW_ROOT FILE [FILE...]      similarity per file, longest identical blocks
  tools/cleanroom_compare.py --names OLD_ROOT NEW_ROOT FILE...     identifiers, defaults keys, hooks, commands and parameters
                                                                   that the old files have and the new tree lacks
"""
import difflib, os, re, sys

NAMES = {
    "identifier": r'accessibilityIdentifier\(\s*"((?:[^"\\]|\\.)*)"',
    "label": r'accessibilityLabel\(\s*"((?:[^"\\]|\\.)*)"',
    "defaults key": r'(?:AppStorage\(|forKey:\s*|Key\s*=\s*)"([\w.]+)"',
    "launch hook": r'"(MP[A-Z]\w+)"',
    "parameter": r'"([A-Z][A-Z0-9]{1,}_[A-Z0-9_]+)"',
    "command": r'(?:command|sendOnce)\(\s*(\d{2,5})',
}


def code_lines(path):
    """Source lines without comments and blank or trivial lines (braces, imports)."""
    out = []
    for line in open(path, encoding="utf-8").read().split("\n"):  # the app uses // comments only
        line = re.sub(r"(^|\s)//.*$", "", line).strip()
        if len(line) > 3 and not line.startswith(("import ", "@")):
            out.append(re.sub(r"\s+", " ", line))
    return out


def compare(old, new, files):
    print("| File | Old lines | New lines | Identical long lines (>= 40 characters) | Longest identical block |\n|---|---:|---:|---:|---:|")
    blocks = []
    for f in files:
        a, b = code_lines(os.path.join(old, f)), code_lines(os.path.join(new, f))
        long_b = [l for l in b if len(l) >= 40]
        known = {l for l in a if len(l) >= 40}
        same = sum(l in known for l in long_b)
        m = difflib.SequenceMatcher(None, a, b, autojunk=False).find_longest_match(0, len(a), 0, len(b))
        print(f"| `{f}` | {len(a)} | {len(b)} | {same} of {len(long_b)} ({100 * same // max(1, len(long_b))}%) | {m.size} |")
        blocks.append((m.size, f, b[m.b:m.b + m.size]))
    for size, f, lines in sorted(blocks, reverse=True)[:5]:
        print(f"\nLongest block in {f} ({size} lines):")
        for l in lines[:25]:
            print("    " + l[:150])


def names(old, new, files):
    tree = ""
    for root in ("App", "Packages/MAVLinkKit/Sources"):
        for d, _, fs in os.walk(os.path.join(new, root)):
            tree += "".join(open(os.path.join(d, f), encoding="utf-8").read() for f in fs
                            if f.endswith(".swift") and "Generated" not in d)
    missing = 0
    for f in files:
        text = open(os.path.join(old, f), encoding="utf-8").read()
        for kind, pattern in NAMES.items():
            for name in sorted(set(re.findall(pattern, text))):
                if name not in tree:
                    missing += 1
                    print(f"{f}: {kind} {name}")
    print(f"{missing} name(s) missing")


if __name__ == "__main__":
    args = sys.argv[1:]
    run = compare
    if args and args[0] == "--names":
        run, args = names, args[1:]
    if len(args) < 3:
        sys.exit(__doc__)
    run(args[0], args[1], args[2:])
