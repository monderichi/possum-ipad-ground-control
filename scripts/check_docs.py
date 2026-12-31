#!/usr/bin/env python3
"""Checks the Markdown files: links and anchors that lead nowhere, pictures without a description, files and commands that do not exist,
and the version in the README.

  python3 scripts/check_docs.py
Runs on every change (.github/workflows/ci.yml). It does not open addresses on the internet.
"""
import pathlib, re, subprocess, sys, unicodedata
from urllib.parse import unquote

ROOT = pathlib.Path(__file__).resolve().parent.parent
LINK = re.compile(r"(!?)\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)")
TAG = re.compile(r"<(a|img)\b([^>]*)>", re.I)
ATTR = re.compile(r"(\w+)\s*=\s*\"([^\"]*)\"")
HEADING = re.compile(r"^#{1,6}\s+(.*?)\s*#*\s*$")
CODE = re.compile(r"`[^`]*`")
# A path of this project in a code span or a command, without placeholders.
PATH = re.compile(r"(?<![\w./<-])((?:App|Packages|testing|tools|scripts|website|docs|\.github)/[\w./-]*\w)(?![\w./-]*\*)")
# These name files of the past on purpose, or are records.
RECORDS = ("docs/cleanroom/", "docs/CLEANROOM_LOG.md", "docs/DESIGN_STATUS.md", "testing/", "TESTING_RESULTS.md", "gui.md", "prototype/")
MADE_LATER = ("testing/.", "testing/logs", "testing/artifacts")

tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.splitlines()
found = []


def slug(text):
    """The anchor GitHub makes from a heading."""
    text = re.sub(r"<[^>]+>|[`*~]", "", re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text))
    return "".join("-" if c in " -" else c for c in text.strip().lower() if c in " -_" or unicodedata.category(c)[0] in "LN")


def lines(path):
    """Number, line, and whether it is inside a code block."""
    fence = False
    for no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith(("```", "~~~")):
            fence = not fence
            continue
        yield no, line, fence


def anchors(path):
    seen, out = {}, set()
    for _, line, fence in lines(path):
        m = None if fence else HEADING.match(line)
        if m:
            s = slug(m.group(1))
            out.add(s if s not in seen else f"{s}-{seen[s]}")
            seen[s] = seen.get(s, 0) + 1
    return out


for name in (n for n in tracked if n.endswith(".md")):
    path = ROOT / name
    for no, line, fence in lines(path):
        say = lambda text: found.append(f"{name}:{no}: {text}")
        if not name.startswith(RECORDS):
            for p in PATH.findall(line if fence else " ".join(CODE.findall(line))):
                if not (ROOT / p).exists() and not p.startswith(MADE_LATER):
                    say(f"{p} does not exist")
        if fence:
            continue
        plain = CODE.sub("", line)
        targets = []
        for image, text, url in LINK.findall(plain):
            targets.append(url)
            if image and not text.strip():
                say(f"picture without a description: {url}")
        for tag, rest in TAG.findall(plain):
            a = dict(ATTR.findall(rest))
            targets.append(a.get("src") or a.get("href") or "")
            if tag.lower() == "img" and not a.get("alt", "").strip():
                say(f"picture without a description: {a.get('src')}")
        for url in targets:
            if not url or re.match(r"[a-z][a-z0-9+.-]*:", url, re.I):
                continue
            file, _, anchor = url.partition("#")
            target = (path.parent / unquote(file)).resolve() if file else path
            if not target.exists():
                say(f"dead link: {url}")
            elif anchor and target.suffix == ".md" and anchor.lower() not in anchors(target):
                say(f"no heading for {url}")

version = re.search(r'MARKETING_VERSION:\s*"([0-9.]+)"', (ROOT / "project.yml").read_text(encoding="utf-8")).group(1)
if f"Version {version} " not in (ROOT / "README.md").read_text(encoding="utf-8"):
    found.append(f"README.md: the chapter Status does not speak of version {version} (project.yml)")
if not re.search(rf"^## {re.escape(version)}\b", (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"), re.M):
    found.append(f"CHANGELOG.md: no chapter for version {version}")
print("\n".join(found) or "documents are fine")
sys.exit(1 if found else 0)
