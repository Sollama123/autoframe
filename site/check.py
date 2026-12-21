#!/usr/bin/env python3
"""Static checks for the AutoFrame website (no dependencies, no network).

    python3 site/check.py

Verifies local asset references, in-page anchors, icon sprite ids, duplicate ids
and that pages load no third-party resources.
"""
from __future__ import annotations

import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit

SITE = Path(__file__).resolve().parent
PAGES = ("index.html", "404.html")


class Page(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.ids: list[str] = []
        self.anchors: list[str] = []
        self.local_refs: list[str] = []
        self.external_loads: list[str] = []
        self.symbols: set[str] = set()
        self.uses: list[str] = []
        self._in_symbol = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        a = {k: v or "" for k, v in attrs}
        if a.get("id"):
            self.ids.append(a["id"])
        if tag in ("a", "area") and a.get("href"):
            href = a["href"]
            if href.startswith("#"):
                self.anchors.append(href[1:])
            elif not urlsplit(href).scheme:
                self.local_refs.append(href)
        if tag == "use" and a.get("href"):
            self.uses.append(a["href"])
        if tag == "symbol" and a.get("id"):
            self.symbols.add(a["id"])
        for attr in ("src", "poster"):
            if attr in a and a[attr]:
                (self.external_loads if urlsplit(a[attr]).scheme in ("http", "https", "//")
                 else self.local_refs).append(a[attr])
        if tag == "link" and a.get("rel") == "stylesheet" and a.get("href"):
            self.local_refs.append(a["href"])
        if tag == "script" and a.get("src"):
            self.local_refs.append(a["src"])


def check_page(name: str) -> list[str]:
    path = SITE / name
    if not path.exists():
        return [f"{name}: missing"]
    parser = Page()
    parser.feed(path.read_text(encoding="utf-8"))
    errors: list[str] = []

    dupes = sorted({i for i in parser.ids if parser.ids.count(i) > 1})
    if dupes:
        errors.append(f"{name}: duplicate ids {dupes}")

    for ref in parser.local_refs:
        clean = urlsplit(ref).path
        if not clean:
            continue
        if not (SITE / clean).exists():
            errors.append(f"{name}: missing local file {ref}")

    for target in parser.anchors:
        if target and target not in parser.ids:
            errors.append(f"{name}: anchor #{target} has no matching id")

    for use in parser.uses:
        if use.startswith("#") and use[1:] not in parser.symbols:
            errors.append(f"{name}: icon {use} is not defined in the sprite")

    for url in parser.external_loads:
        errors.append(f"{name}: third-party resource loaded: {url}")

    return errors


def main() -> int:
    errors: list[str] = []
    for page in PAGES:
        errors.extend(check_page(page))

    css = SITE / "styles.css"
    if css.exists():
        text = css.read_text(encoding="utf-8")
        if re.search(r"@import\s|url\(\s*['\"]?https?:", text):
            errors.append("styles.css: external CSS resource")
    else:
        errors.append("styles.css: missing")

    for asset in ("app.js", "favicon.svg", "assets/demo.mp4", "assets/poster.jpg",
                  "assets/aspect-16x9.jpg", "assets/aspect-4x5.jpg",
                  "assets/aspect-9x16.jpg", "assets/aspect-1x1.jpg", "assets/og.png"):
        if not (SITE / asset).exists():
            errors.append(f"missing asset {asset}")

    if errors:
        print("site check failed:")
        for error in errors:
            print("  -", error)
        return 1
    print(f"site check passed ({len(PAGES)} pages)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
