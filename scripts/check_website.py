#!/usr/bin/env python3
"""Checks website/ before it goes online: links, leftover [PLACEHOLDERS], scripts, and texts that must match the app."""
import html, pathlib, re, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
SITE = ROOT / "website"
BASE = "https://monderichi.github.io/possum-ipad-ground-control/"
problems, open_fields = [], []
pages = {p.stem: p.read_text(encoding="utf-8") for p in sorted(SITE.glob("*.html"))}
for need in ("index", "install", "privacy", "support", "terms", "safety", "credits", "404"):
    if need not in pages:
        problems.append(f"{need}.html is missing")
for name, text in pages.items():
    for link in re.findall(r'(?:href|src)="([^"]*)"', text):
        if link.startswith("/"):
            problems.append(f"{name}: {link} starts with /, so it breaks under {BASE}")
        if link.startswith(BASE):
            link = link[len(BASE):] or "index.html"
        elif re.match(r"https://|data:", link):
            continue
        path, _, anchor = link.partition("#")
        page = path.removesuffix(".html") or name
        if page not in pages and not (SITE / path).is_file():
            problems.append(f"{name}: dead link {link}")
        elif anchor and f'id="{anchor}"' not in pages.get(page, ""):
            problems.append(f"{name}: no such place {link}")
    if re.search(r"<script|<iframe|<form|http://", text):
        problems.append(f"{name}: script, frame, form or http link")
    open_fields += [f"{name}: {f}" for f in re.findall(r"\[[A-Z][^\]]*\]", text)]
app = (ROOT / "App/UI/AboutLegalView.swift").read_text(encoding="utf-8")
own = re.search(r'ownRisk = """\n(.*?)\n    """', app, re.S).group(1)
own = re.sub(r"\s*\\\n\s*", " ", own).strip()
for name in ("index", "safety", "terms"):
    if own not in html.unescape(pages.get(name, "")):
        problems.append(f"{name}: the own-risk text differs from the app")
trademarks = re.search(r'trademarks = """\n\s*(.*?)\n    """', app, re.S).group(1)
if trademarks not in html.unescape(pages.get("credits", "")) or trademarks not in (ROOT / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8"):
    problems.append("the trademark text differs between the app, credits.html and THIRD_PARTY_NOTICES.md")
if "YOUR USE OF THIS REAL TIME ROUTE GUIDANCE APPLICATION IS AT YOUR SOLE RISK. LOCATION DATA MAY NOT BE ACCURATE." not in pages.get("terms", ""):
    problems.append("terms: the notice from Apple's developer agreement 3.3.3(F)(iii) is missing")
for url in re.findall(re.escape(BASE) + r"(\w+)", app):
    if url not in pages:
        problems.append(f"the app links to /{url}, which does not exist")
if "safety.ack.v4" not in (ROOT / "App/UI/RootView.swift").read_text(encoding="utf-8"):
    print("NOTE the safety notice has a new version: compare SafetyNoticeView with safety.html")
for p in problems:
    print("PROBLEM", p)
for f in open_fields:
    print("TO FILL IN", f)
print("ready to publish" if not problems and not open_fields else "NOT ready to publish")
sys.exit(0 if not problems and not open_fields else 1)
