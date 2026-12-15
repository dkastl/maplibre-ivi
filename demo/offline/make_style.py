#!/usr/bin/env python3
"""Make the offline data folder's style, with its fonts and icons.

Downloads the online base style (OpenFreeMap "liberty" by default), its
sprites and the glyphs of every font it names, into the data folder, and
writes style.json with all URLs pointing into the folder:
`{data}/...`, which the app replaces with the folder's location when it
loads the style (example/lib/offline.dart). Layers that need other online
sources (shaded relief) are left out.

    python3 demo/offline/make_style.py DATA_DIR [--style URL]

Already downloaded fonts and sprites are kept. Only the glyph ranges for
Japanese and English labels are kept (GLYPH_RANGES); the others are empty
files, also in a folder built before.

Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

DEFAULT_STYLE = "https://tiles.openfreemap.org/styles/liberty"
USER_AGENT = "maplibre-ivi offline data builder"
TILES = "{data}/openmaptiles.pmtiles"

# The glyph ranges kept, as (first, last) code points: what Japanese and
# English labels need. The rest (Hangul, CJK Extension A, Cyrillic, Arabic,
# Indic and other scripts) is about half of the fonts' size.
GLYPH_RANGES = [
    (0x0000, 0x03FF),  # Latin, Latin-1, Latin Extended A/B, IPA, Greek
    (0x1E00, 0x1EFF),  # Latin Extended Additional
    (0x2000, 0x2FFF),  # punctuation, symbols, dingbats, CJK and Kangxi radicals
    (0x3000, 0x33FF),  # CJK symbols, hiragana, katakana, enclosed CJK
    (0x4E00, 0x9FFF),  # CJK unified ideographs
    (0xF900, 0xFAFF),  # CJK compatibility ideographs
    (0xFE00, 0xFFFF),  # variation selectors, CJK forms, full and half width
]


def kept(start: int) -> bool:
    """Whether the 256 code points from [start] meet a kept range."""
    return any(first <= start + 255 and start <= last
               for first, last in GLYPH_RANGES)


def get(url: str) -> bytes | None:
    """The body of [url]; None for 404 (a glyph range the font hasn't)."""
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            if attempt == 2:
                raise
        except urllib.error.URLError:
            if attempt == 2:
                raise
        time.sleep(2 * (attempt + 1))
    return None


def fontstacks(style: dict) -> set[str]:
    """Every text-font list in the style, as MapLibre joins them: "A,B"."""
    stacks = set()
    for layer in style["layers"]:
        font = layer.get("layout", {}).get("text-font")
        if isinstance(font, list) and all(isinstance(f, str) for f in font):
            stacks.add(",".join(font))
        elif font is not None:
            # An expression: take the font lists in its ["literal", [...]].
            def walk(x):
                if isinstance(x, list):
                    if (len(x) == 2 and x[0] == "literal" and isinstance(x[1], list)
                            and all(isinstance(f, str) for f in x[1])):
                        stacks.add(",".join(x[1]))
                    for y in x:
                        walk(y)
            walk(font)
    return stacks


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("data", type=Path)
    ap.add_argument("--style", default=DEFAULT_STYLE)
    args = ap.parse_args()
    data: Path = args.data
    data.mkdir(parents=True, exist_ok=True)

    body = get(args.style)
    if body is None:
        raise SystemExit(f"style {args.style} not found")
    style = json.loads(body)

    # Sources: the OpenMapTiles vector tiles from the folder; nothing else.
    vector = [k for k, s in style["sources"].items() if s.get("type") == "vector"]
    if len(vector) != 1:
        raise SystemExit(f"expected one vector source, found {vector}")
    style["sources"] = {vector[0]: {
        "type": "vector",
        "url": f"pmtiles://{TILES}",
        "attribution": "© OpenMapTiles © OpenStreetMap contributors",
    }}
    dropped = [layer["id"] for layer in style["layers"]
               if "source" in layer and layer["source"] != vector[0]]
    style["layers"] = [layer for layer in style["layers"]
                       if "source" not in layer or layer["source"] == vector[0]]
    if dropped:
        print(f"left out (other sources): {', '.join(dropped)}")

    # Sprites: the 1x and 2x sheets and their indexes.
    sprite = style.get("sprite")
    if sprite is not None and not isinstance(sprite, str):
        raise SystemExit("styles with several sprites are not supported")
    if isinstance(sprite, str):
        (data / "sprites").mkdir(exist_ok=True)
        name = sprite.rstrip("/").rsplit("/", 1)[-1]
        for suffix in (".json", ".png", "@2x.json", "@2x.png"):
            dest = data / "sprites" / f"{name}{suffix}"
            if not dest.exists():
                body = get(sprite + suffix)
                if body is None:
                    raise SystemExit(f"sprite {sprite + suffix} not found")
                dest.write_bytes(body)
        style["sprite"] = f"{{data}}/sprites/{name}"

    # Glyphs: the kept ranges of every font stack the style uses. The others,
    # and ranges the font doesn't have, are empty files, so MapLibre needn't
    # ask again (a label in another script shows without those characters).
    glyphs = style["glyphs"]
    for stack in sorted(fontstacks(style)):
        folder = data / "fonts" / stack
        folder.mkdir(parents=True, exist_ok=True)
        have = wanted = 0
        for start in range(0, 65536, 256):
            rng = f"{start}-{start + 255}"
            dest = folder / f"{rng}.pbf"
            if not kept(start):
                if not dest.exists() or dest.stat().st_size > 0:
                    dest.write_bytes(b"")
                continue
            wanted += 1
            # Also an empty file: a range kept now but left out before.
            if not dest.exists() or dest.stat().st_size == 0:
                url = (glyphs.replace("{fontstack}", urllib.parse.quote(stack))
                       .replace("{range}", rng))
                dest.write_bytes(get(url) or b"")
            have += dest.stat().st_size > 0
        print(f"font {stack}: {have} of {wanted} kept ranges have glyphs "
              f"(of 256)")
    style["glyphs"] = "{data}/fonts/{fontstack}/{range}.pbf"

    (data / "style.json").write_text(
        json.dumps(style, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"wrote {data / 'style.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
