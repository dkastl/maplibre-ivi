#!/usr/bin/env python3
"""Download PLATEAU building CityGML (bldg) for a list of 1 km meshes.

Asks the PLATEAU data catalogue API which files cover each mesh (one per
city and mesh), downloads the bldg GML into the cache folder and writes
sources.json: city, year, spec and URL of every file, for attribution.

    python3 demo/plateau/fetch.py [--cache demo/plateau/cache] MESH...

Files already in the cache are not downloaded again.

Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.request
from pathlib import Path

API = "https://api.plateauview.mlit.go.jp/datacatalog/citygml/m:{mesh}"

# The meshes around the Imperial Palace loop
# (example/assets/routes/imperial-palace-loop.geojson).
DEFAULT_MESHES = [
    "53394509", "53394519", "53394529",
    "53394600", "53394610", "53394620",
    "53394601", "53394611", "53394621",
]


def meshes_in(west: float, south: float, east: float, north: float) -> list[str]:
    """The 1 km (3rd-order) mesh codes that cover a bounding box."""
    def code(lat: float, lon: float) -> tuple[int, int]:
        # Mesh rows are 30" of latitude, columns 45" of longitude.
        return int(lat * 120), int((lon - 100) * 80)

    (r0, c0), (r1, c1) = code(south, west), code(north, east)
    out = []
    for r in range(r0, r1 + 1):
        for c in range(c0, c1 + 1):
            p, q, rr = r // 80, (r % 80) // 10, r % 10
            u, v, w = c // 80, (c % 80) // 10, c % 10
            out.append(f"{p}{u:02d}{q}{v}{rr}{w}")
    return out


def catalogue(mesh: str) -> list[dict]:
    """The bldg files for [mesh], one entry per city, latest year only."""
    with urllib.request.urlopen(API.format(mesh=mesh), timeout=60) as r:
        data = json.load(r)
    latest: dict[str, dict] = {}
    for city in data.get("cities", []):
        if not city.get("files", {}).get("bldg"):
            continue
        code = city["cityCode"]
        if code not in latest or city["year"] > latest[code]["year"]:
            latest[code] = city
    # Tokyo publishes each mesh's file whole in every ward's dataset that
    # touches the mesh, so the same file comes once per ward: keep one, and
    # name all wards for attribution.
    files: dict[tuple, dict] = {}
    for city in sorted(latest.values(), key=lambda c: c["cityCode"]):
        for f in city["files"]["bldg"]:
            if f["code"] != mesh:
                continue
            key = (f["fileSize"], f["features"])
            if key in files:
                files[key]["cities"].append(city["cityName"])
                files[key]["cityCodes"].append(city["cityCode"])
                continue
            files[key] = {
                "mesh": mesh,
                "cityCodes": [city["cityCode"]],
                "cities": [city["cityName"]],
                "year": city["year"],
                "spec": city["spec"],
                "url": f["url"],
                "fileSize": f["fileSize"],
                "maxLod": f["maxLod"],
                "features": f["features"],
            }
    return list(files.values())


def download(url: str, dest: Path) -> int:
    """Downloads [url] to [dest] unless it is there; returns its size.

    The catalogue's fileSize can be a little off from the file served, so
    completeness is checked against the Content-Length, when sent, and the
    document's closing tag.
    """
    if dest.exists():
        print(f"  have {dest.name}")
        return dest.stat().st_size
    part = dest.with_suffix(dest.suffix + ".part")
    with urllib.request.urlopen(url, timeout=120) as r, open(part, "wb") as out:
        expected = int(r.headers.get("Content-Length", -1))
        print(f"  get  {dest.name}", flush=True)
        while chunk := r.read(1 << 20):
            out.write(chunk)
    size = part.stat().st_size
    if expected >= 0 and size != expected:
        raise RuntimeError(f"{dest.name}: got {size} bytes, expected {expected}")
    # Not always sent with a length: check that the document is whole.
    with open(part, "rb") as f:
        f.seek(max(0, size - 200))
        if b"</core:CityModel>" not in f.read():
            raise RuntimeError(f"{dest.name}: incomplete download")
    os.replace(part, dest)
    return size


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("meshes", nargs="*")
    ap.add_argument("--bbox", help="west,south,east,north: all meshes covering it")
    ap.add_argument("--cache", type=Path, default=Path(__file__).parent / "cache")
    ap.add_argument("--dry-run", action="store_true", help="list the files and sizes only")
    args = ap.parse_args()
    if args.bbox:
        box = [float(x) for x in args.bbox.split(",")]
        if len(box) != 4 or box[0] >= box[2] or box[1] >= box[3]:
            ap.error("--bbox: west,south,east,north")
        args.meshes += meshes_in(*box)
    args.meshes = list(dict.fromkeys(args.meshes)) or DEFAULT_MESHES

    files = []
    for mesh in args.meshes:
        files += catalogue(mesh)
    total = sum(f["fileSize"] for f in files)
    for f in files:
        print(f"{f['mesh']} {'/'.join(f['cities'])} {f['year']} "
              f"LOD{f['maxLod']} {f['features']:5d} buildings {f['fileSize'] / 1e6:6.0f} MB")
    print(f"{len(files)} files, {total / 1e9:.2f} GB")
    if args.dry_run:
        return 0

    args.cache.mkdir(parents=True, exist_ok=True)
    for f in files:
        # The same file name comes in every city's dataset: prefix the city.
        f["file"] = f"{f['cityCodes'][0]}_{Path(f['url']).name}"
        f["fileSize"] = download(f["url"], args.cache / f["file"])
    (args.cache / "sources.json").write_text(
        json.dumps(files, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
