#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy", "shapely>=2"]
# ///
"""Turn PLATEAU building CityGML into GeoJSON blocks for fill-extrusion.

MapLibre Native draws 3D buildings only as flat-topped blocks. To come close
to PLATEAU's LOD2 shapes, every roof face of a building becomes a block from
the ground to the height of that face; faces of one building at about the
same height are merged first. Podiums, setbacks and towers keep their shape;
sloped and curved roofs become steps (--step sets their size).

Buildings without LOD2 roofs fall back to the LOD1 block, then to the LOD0
outline with the measured height.

Heights are metres above the building's lowest point. They go into the same
properties OpenMapTiles uses (render_height, render_min_height), so a style's
building layer works on these tiles unchanged.

    uv run demo/plateau/convert.py --sources demo/plateau/cache/sources.json \
        -o demo/plateau/out/buildings.geojsonl

Output: one GeoJSON feature per line (for tippecanoe).

Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

import numpy as np
from shapely import make_valid, unary_union
from shapely.geometry import MultiPolygon, Polygon, mapping

NS = {
    "core": "http://www.opengis.net/citygml/2.0",
    "bldg": "http://www.opengis.net/citygml/building/2.0",
    "gml": "http://www.opengis.net/gml",
}
CITY_OBJECT_MEMBER = f"{{{NS['core']}}}cityObjectMember"
BUILDING = f"{{{NS['bldg']}}}Building"
POS_LIST = f"{{{NS['gml']}}}posList"
GML_ID = f"{{{NS['gml']}}}id"

# Roof faces smaller than this (seen from above) are left out.
MIN_FACE_AREA_M2 = 0.5
# Degrees to metres at Tokyo's latitude, for areas only.
M_PER_DEG_LAT = 110_950.0


def rings(elem: ET.Element) -> list[list[tuple[float, float, float]]]:
    """The exterior rings of all polygons under [elem], as (lon, lat, z)."""
    out = []
    for poly in elem.iter(f"{{{NS['gml']}}}Polygon"):
        ext = poly.find("gml:exterior//gml:posList", NS)
        if ext is None or not ext.text:
            continue
        v = [float(x) for x in ext.text.split()]
        # EPSG:6697: latitude, longitude, height.
        out.append([(v[i + 1], v[i], v[i + 2]) for i in range(0, len(v) - 2, 3)])
    return out


def interiors(poly: ET.Element) -> list[list[tuple[float, float]]]:
    holes = []
    for pl in poly.findall("gml:interior//gml:posList", NS):
        v = [float(x) for x in pl.text.split()]
        holes.append([(v[i + 1], v[i]) for i in range(0, len(v) - 2, 3)])
    return holes


def area_m2(p: Polygon | MultiPolygon, lat: float) -> float:
    return p.area * M_PER_DEG_LAT * M_PER_DEG_LAT * math.cos(math.radians(lat))


def roof_faces(building: ET.Element, lod: int) -> list[tuple[Polygon, list]]:
    """Roof faces of the building and its parts: 2D polygon and 3D corners."""
    faces = []
    tag = f"{{{NS['bldg']}}}lod{lod}MultiSurface"
    for roof in building.iter(f"{{{NS['bldg']}}}RoofSurface"):
        for ms in roof.iter(tag):
            for poly in ms.iter(f"{{{NS['gml']}}}Polygon"):
                ext = poly.find("gml:exterior//gml:posList", NS)
                if ext is None or not ext.text:
                    continue
                v = [float(x) for x in ext.text.split()]
                pts = [(v[i + 1], v[i], v[i + 2]) for i in range(0, len(v) - 2, 3)]
                if len(pts) < 4:
                    continue
                p = Polygon([(x, y) for x, y, _ in pts], interiors(poly))
                if not p.is_valid:
                    p = make_valid(p)
                if p.is_empty or area_m2(p, pts[0][1]) < MIN_FACE_AREA_M2:
                    continue
                faces.append((p, pts))
    return faces


def ground_z(building: ET.Element) -> float | None:
    """The building's lowest point: its ground surfaces, else its lowest vertex."""
    zs = [z for el in building.iter(f"{{{NS['bldg']}}}GroundSurface")
          for r in rings(el) for _, _, z in r]
    if not zs:
        zs = [z for el in building.iter(f"{{{NS['bldg']}}}lod1Solid")
              for r in rings(el) for _, _, z in r]
    if not zs:
        zs = [z for r in rings(building) for _, _, z in r]
    return min(zs) if zs else None


def polygons(geom) -> list[Polygon]:
    if isinstance(geom, Polygon):
        return [geom]
    return [g for g in getattr(geom, "geoms", []) if isinstance(g, Polygon)]


def blocks(building: ET.Element, step: float) -> tuple[int, list[tuple[object, float]]]:
    """(LOD used, [(2D geometry, height above ground)]) for one building."""
    ground = ground_z(building)
    if ground is None:
        return 0, []

    for lod in (2, 3):
        faces = roof_faces(building, lod)
        if not faces:
            continue
        # A flat face keeps its height (to 0.1 m, so equal heights merge).
        # A sloped one is cut into bands [step] m high, each a block at its
        # upper edge: steps, not a box.
        by_height: dict[float, list] = defaultdict(list)
        for poly, pts in faces:
            zs = [z for *_, z in pts]
            lo, hi = min(zs) - ground, max(zs) - ground
            if hi - lo <= step:
                by_height[round(hi, 1)].append(poly)
                continue
            for band, h in _bands(poly, pts, ground, step):
                by_height[h].append(band)
        out = []
        for h, polys in sorted(by_height.items()):
            if h <= 0:
                continue
            merged = unary_union(polys).buffer(0)
            if not merged.is_empty:
                out.append((merged, h))
        if out:
            return lod, out

    # LOD1: one block, from the solid's outline to its top.
    solid = building.find(".//bldg:lod1Solid", NS)
    if solid is not None:
        rs = rings(solid)
        # The solid's own bottom: its heights are rounded to 0.1 m, so they
        # need not match the LOD2 ground exactly.
        bottom = min(z for r in rs for _, _, z in r)
        top = max(z for r in rs for _, _, z in r) - bottom
        low = [r for r in rs if max(z for *_, z in r) - min(z for *_, z in r) < 0.01
               and abs(r[0][2] - bottom) < 0.01]
        if low and top > 0:
            return 1, [(Polygon([(x, y) for x, y, _ in low[0]]).buffer(0), top)]

    # LOD0: outline and measured height (-9999 means unknown).
    h = building.findtext("bldg:measuredHeight", namespaces=NS)
    if not h or float(h) <= 0:
        return 0, []
    for tag in ("lod0RoofEdge", "lod0FootPrint"):
        el = building.find(f"bldg:{tag}", NS)
        if el is not None:
            rs = rings(el)
            if rs:
                return 0, [(Polygon([(x, y) for x, y, _ in rs[0]]).buffer(0), float(h))]
    return 0, []


def _bands(poly, pts, ground: float, step: float):
    """Cuts a sloped roof face into bands [step] m high: (band, height).

    Each band becomes a block at the height of its upper edge, so a sloped
    roof turns into stairs instead of one box at the ridge height.
    """
    x = np.array([p[0] for p in pts])
    y = np.array([p[1] for p in pts])
    z = np.array([p[2] for p in pts]) - ground
    # The face's plane, z = a*x + b*y + c (roof faces are planar).
    (a, b, c), *_ = np.linalg.lstsq(np.c_[x, y, np.ones_like(x)], z, rcond=None)
    g2 = a * a + b * b
    if g2 == 0:
        yield poly, round(float(z.max()), 1)
        return
    cx, cy = poly.centroid.x, poly.centroid.y
    zc = a * cx + b * cy + c
    reach = max(np.ptp(x), np.ptp(y)) * 2 + 1e-6  # past the face's extent
    dx, dy = -b / math.sqrt(g2) * reach, a / math.sqrt(g2) * reach

    def on_level(level: float) -> tuple[float, float]:
        t = (level - zc) / g2
        return cx + a * t, cy + b * t

    level = math.floor(z.min() / step) * step
    while level < z.max():
        (x0, y0), (x1, y1) = on_level(level), on_level(level + step)
        strip = Polygon([(x0 - dx, y0 - dy), (x0 + dx, y0 + dy),
                         (x1 + dx, y1 + dy), (x1 - dx, y1 - dy)])
        band = poly.intersection(strip)
        if not band.is_empty and band.area > 0:
            yield band, min(round(level + step, 2), round(float(z.max()), 1))
        level += step


def convert(path: Path, out, step: float, stats: dict) -> None:
    root = None
    for event, elem in ET.iterparse(path, events=("start", "end")):
        if root is None:
            root = elem
        if event != "end":
            continue
        if elem.tag != CITY_OBJECT_MEMBER:
            # Textures (appearanceMember) and the like: drop them when done.
            if elem.tag.endswith("appearanceMember"):
                root.clear()
            continue
        building = elem.find("bldg:Building", NS)
        if building is not None:
            bid = building.get(GML_ID, "")
            lod, parts = blocks(building, step)
            key = f"LOD{lod}" if parts else "none"
            stats[key] = stats.get(key, 0) + 1
            for geom, h in parts:
                for p in polygons(geom):
                    out.write(json.dumps({
                        "type": "Feature",
                        "properties": {
                            "id": bid,
                            "lod": lod,
                            "render_height": round(h, 1),
                            "render_min_height": 0,
                        },
                        "geometry": mapping(p.simplify(0.0000005)),
                    }, separators=(",", ":")) + "\n")
        # Done with this building: free it and the root's hold on it.
        root.clear()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("gml", nargs="*", type=Path)
    ap.add_argument("--sources", type=Path,
                    help="sources.json from fetch.py: convert the files it lists")
    ap.add_argument("-o", "--output", type=Path, required=True)
    ap.add_argument("--step", type=float, default=1.0,
                    help="height step in metres for merging faces (default 1)")
    args = ap.parse_args()
    if args.sources:
        files = json.loads(args.sources.read_text(encoding="utf-8"))
        args.gml += [args.sources.parent / f["file"] for f in files]
    if not args.gml:
        ap.error("no GML files: give them or --sources")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    stats: dict[str, int] = {}
    with open(args.output, "w", encoding="utf-8") as out:
        for path in args.gml:
            print(f"{path.name}", file=sys.stderr, flush=True)
            convert(path, out, args.step, stats)
    print("buildings by LOD used: " + ", ".join(
        f"{k} {v}" for k, v in sorted(stats.items())), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
