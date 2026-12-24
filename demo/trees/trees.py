#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = ["shapely>=2"]
# ///
"""Trees for the demo area, from OpenStreetMap: points and low-poly models.

Mapped trees and tree rows stand where OpenStreetMap has them. Woods, parks
and grass are filled with invented trees on an irregular grid, dense in
woods and sparse on grass; never on water, roads or buildings. The same
input always gives the same trees.

    uv run demo/trees/trees.py --bbox=WEST,SOUTH,EAST,NORTH \
        --cache demo/trees/cache --out demo/trees/out

Output: trees.geojsonl (one point per line, for tippecanoe) with the
properties `kind` (broad or conifer), `height` (metres), `turn` (degrees)
and `mapped` (false for invented trees), and one .glb model per kind, one
metre high, so that the height is the model's scale.

Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import random
import struct
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path

from shapely import STRtree, make_valid, unary_union
from shapely.geometry import LineString, Point, Polygon
from shapely.ops import polygonize

OVERPASS = "https://overpass-api.de/api/interpreter"
QUERY = """[out:json][timeout:50];(
node[natural=tree]({b});way[natural=tree_row]({b});
wr[natural~"^(wood|scrub|water)$"]({b});wr[landuse~"^(forest|grass)$"]({b});
wr[leisure~"^(park|garden|pitch)$"]({b});
way[highway]({b});way[railway=rail]({b});wr[building]({b});
);out geom;"""

# Grid spacing in metres, and the share of grid cells with a tree.
CELL = 9.0
DENSITY = {"wood": 0.75, "park": 0.12, "grass": 0.06}
ROW_SPACING = 8.0
# Half the width kept free around roads, in metres.
ROAD = {"motorway": 9, "trunk": 11, "primary": 10, "secondary": 8,
        "tertiary": 6, "residential": 4, "unclassified": 4, "service": 3}
ROAD_DEFAULT = 1.5  # paths
CONIFERS = {"Abies", "Cedrus", "Chamaecyparis", "Cryptomeria", "Juniperus",
            "Metasequoia", "Picea", "Pinus", "Podocarpus", "Taxodium", "Taxus"}


def fetch(bbox: str, cache: Path) -> dict:
    west, south, east, north = bbox.split(",")
    query = QUERY.format(b=f"{south},{west},{north},{east}")
    file = cache / f"osm-{hashlib.sha256(query.encode()).hexdigest()[:12]}.json"
    if not file.exists():
        request = urllib.request.Request(
            OVERPASS, urllib.parse.urlencode({"data": query}).encode(),
            {"User-Agent": "maplibre-ivi demo data build"})
        with urllib.request.urlopen(request, timeout=90) as response:
            data = json.load(response)
        # Overpass reports a timeout as a remark in a normal answer.
        if "remark" in data:
            raise SystemExit(f"Overpass: {data['remark']}")
        cache.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps(data))
    return json.loads(file.read_text())


class Area:
    """Metres around the middle of the bbox; fine for a few kilometres."""

    def __init__(self, bbox: str):
        west, south, east, north = map(float, bbox.split(","))
        self.lon, self.lat = (west + east) / 2, (south + north) / 2
        self.y = 110_950.0
        self.x = 111_320.0 * math.cos(math.radians(self.lat))
        self.box = Polygon([self.to(west, south), self.to(east, south),
                            self.to(east, north), self.to(west, north)])

    def to(self, lon: float, lat: float) -> tuple[float, float]:
        return (lon - self.lon) * self.x, (lat - self.lat) * self.y

    def back(self, x: float, y: float) -> list[float]:
        return [round(self.lon + x / self.x, 7), round(self.lat + y / self.y, 7)]

    def line(self, geometry: list) -> list[tuple[float, float]]:
        return [self.to(p["lon"], p["lat"]) for p in geometry if p]


def shape(element: dict, area: Area):
    """The element as a polygon, or None."""
    if element["type"] == "way":
        points = area.line(element["geometry"])
        if len(points) < 4 or points[0] != points[-1]:
            return None
        return make_valid(Polygon(points))
    if "members" not in element:
        raise SystemExit(f"relation {element.get('id')} came without its members")
    rings = {"outer": [], "inner": []}
    for member in element["members"]:
        points = area.line(member.get("geometry") or [])
        if len(points) > 1 and member.get("role") in ("outer", "inner"):
            rings[member["role"]].append(LineString(points))
    outer = unary_union(list(polygonize(unary_union(rings["outer"]))))
    if outer.is_empty:
        return None
    return outer.difference(unary_union(list(polygonize(unary_union(rings["inner"])))))


def conifer(tags: dict) -> bool:
    if "leaf_type" in tags:
        return tags["leaf_type"] == "needleleaved"
    genus = tags.get("genus") or tags.get("species", "").partition(" ")[0]
    return genus in CONIFERS


def trees(data: dict, area: Area) -> list[dict]:
    mapped, rows, blocked = [], [], []
    ground = {"wood": [], "park": [], "grass": []}
    for e in data["elements"]:
        t = e.get("tags", {})
        if e["type"] == "node":
            mapped.append((area.to(e["lon"], e["lat"]), conifer(t)))
            continue
        if t.get("natural") == "tree_row":
            rows.append((LineString(area.line(e["geometry"])), conifer(t)))
            continue
        if "highway" in t or t.get("railway") == "rail":
            if t.get("tunnel", "no") != "no" or e["type"] != "way":
                continue
            line = area.line(e["geometry"])
            if len(line) > 1:
                width = 3 if "railway" in t else ROAD.get(
                    t["highway"].removesuffix("_link"), ROAD_DEFAULT)
                blocked.append(LineString(line).buffer(width, quad_segs=2))
            continue
        polygon = shape(e, area)
        if polygon is None:
            continue
        if "building" in t or t.get("natural") == "water" or t.get("leisure") == "pitch":
            blocked.append(polygon.buffer(2, quad_segs=1))
        elif t.get("natural") == "wood" or t.get("landuse") == "forest":
            ground["wood"].append((polygon, conifer(t)))
        elif t.get("landuse") == "grass" or t.get("natural") == "scrub":
            ground["grass"].append((polygon, False))
        elif "leisure" in t:
            ground["park"].append((polygon, False))

    taken: set[tuple[int, int]] = set()
    out = []

    def add(x: float, y: float, needles: bool, real: bool) -> None:
        cell = (math.floor(x / CELL), math.floor(y / CELL))
        if not area.box.contains(Point(x, y)):
            return
        # Seeded by place, so that a tree stays the same between builds.
        rng = random.Random(f"{x:.1f},{y:.1f}")
        taken.add(cell)
        out.append({
            "type": "Feature",
            "geometry": {"type": "Point", "coordinates": area.back(x, y)},
            "properties": {
                "kind": "conifer" if needles else "broad",
                "height": round(rng.uniform(9, 15) if needles else rng.uniform(7, 13), 1),
                "turn": rng.randrange(360), "mapped": real,
            },
        })

    for (x, y), needles in mapped:
        add(x, y, needles, True)
    for line, needles in rows:
        for i in range(int(line.length // ROW_SPACING) + 1):
            p = line.interpolate(i * ROW_SPACING)
            add(p.x, p.y, needles, True)

    index = STRtree(blocked)
    # Woods first: a wood inside a park is a wood.
    for kind in ("wood", "grass", "park"):
        for polygon, needles in ground[kind]:
            polygon = polygon.intersection(area.box)
            if polygon.is_empty:
                continue
            x0, y0, x1, y1 = polygon.bounds
            for cx in range(math.floor(x0 / CELL), math.floor(x1 / CELL) + 1):
                for cy in range(math.floor(y0 / CELL), math.floor(y1 / CELL) + 1):
                    if (cx, cy) in taken:
                        continue
                    rng = random.Random(f"{cx},{cy}")
                    x = (cx + rng.uniform(0.1, 0.9)) * CELL
                    y = (cy + rng.uniform(0.1, 0.9)) * CELL
                    p = Point(x, y)
                    if not polygon.contains(p):
                        continue
                    taken.add((cx, cy))  # decided, also for areas below
                    if rng.random() >= DENSITY[kind]:
                        continue
                    if len(index.query(p, predicate="intersects")):
                        continue
                    add(x, y, needles or (kind == "wood" and rng.random() < 0.2), False)
    return out


# --- Models ---------------------------------------------------------------

def _icosahedron() -> tuple[list, list]:
    t = (1 + math.sqrt(5)) / 2
    v = [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), (0, -1, t), (0, 1, t),
         (0, -1, -t), (0, 1, -t), (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)]
    n = math.hypot(1, t)
    f = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9),
         (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2),
         (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10),
         (8, 6, 7), (9, 8, 1)]
    return [tuple(c / n for c in p) for p in v], f


def blob(cx, cy, cz, rx, ry, rz):
    unit, faces = _icosahedron()
    return ([(cx + x * rx, cy + y * ry, cz + z * rz) for x, y, z in unit], unit, faces)


def cone(y0, y1, r, sides):
    """A cone or, seen from the side, one tier of a conifer. No base."""
    pos, nor, faces = [], [], []
    slope = r / (y1 - y0)
    for i in range(sides):
        a = 2 * math.pi * i / sides
        n = (math.cos(a), slope, math.sin(a))
        length = math.hypot(*n)
        pos += [(math.cos(a) * r, y0, math.sin(a) * r), (0, y1, 0)]
        nor += [tuple(c / length for c in n)] * 2
    for i in range(sides):
        faces.append((2 * i, 2 * i + 1, 2 * ((i + 1) % sides)))
    return pos, nor, faces


def trunk(top, r):
    pos, nor, faces = [], [], []
    for i in range(4):
        a = math.pi / 2 * i
        n = (math.cos(a), 0, math.sin(a))
        pos += [(n[0] * r, 0, n[2] * r), (n[0] * r, top, n[2] * r)]
        nor += [n, n]
    for i in range(4):
        a, b = 2 * i, 2 * ((i + 1) % 4)
        faces += [(a, a + 1, b), (b, a + 1, b + 1)]
    return pos, nor, faces


def closed(faces: list[tuple]) -> bool:
    """Whether every edge belongs to two faces."""
    edges = Counter(frozenset((f[i], f[i - 1])) for f in faces for i in range(3))
    return all(n == 2 for n in edges.values())


def linear(colour: str) -> list[float]:
    def channel(i):
        c = int(colour[i:i + 2], 16) / 255
        return round(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4, 5)
    return [channel(1), channel(3), channel(5), 1.0]


def glb(parts: list[tuple[str, str, tuple]]) -> bytes:
    """A binary glTF with one primitive and material per (name, colour, mesh).

    Open meshes are drawn from both sides, which doubles their vertices.
    """
    blob_, views, accessors, primitives, materials = b"", [], [], [], []
    for name, colour, (pos, nor, faces) in parts:
        arrays = [
            (b"".join(struct.pack("<3f", *p) for p in pos), 34962, 5126, len(pos), "VEC3",
             {"min": [min(p[i] for p in pos) for i in range(3)],
              "max": [max(p[i] for p in pos) for i in range(3)]}),
            (b"".join(struct.pack("<3f", *n) for n in nor), 34962, 5126, len(nor), "VEC3", {}),
            (b"".join(struct.pack("<3H", *f) for f in faces), 34963, 5123, len(faces) * 3,
             "SCALAR", {}),
        ]
        first = len(accessors)
        for data, target, component, count, kind, extra in arrays:
            views.append({"buffer": 0, "byteOffset": len(blob_), "byteLength": len(data),
                          "target": target})
            accessors.append({"bufferView": len(views) - 1, "componentType": component,
                              "count": count, "type": kind, **extra})
            blob_ += data + b"\0" * (-len(data) % 4)
        materials.append({"name": name, "doubleSided": not closed(faces), "pbrMetallicRoughness": {
            "baseColorFactor": linear(colour), "metallicFactor": 0}})
        primitives.append({"attributes": {"POSITION": first, "NORMAL": first + 1},
                           "indices": first + 2, "material": len(materials) - 1})
    text = json.dumps({
        "asset": {"version": "2.0", "generator": "maplibre-ivi demo/trees"},
        "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": primitives}], "materials": materials,
        "accessors": accessors, "bufferViews": views,
        "buffers": [{"byteLength": len(blob_)}]}, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    return (struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(blob_))
            + struct.pack("<I4s", len(text), b"JSON") + text
            + struct.pack("<I4s", len(blob_), b"BIN\0") + blob_)


# One metre high. Material names are what the app recolours per theme.
MODELS = {
    "broad": [
        ("trunk", "#8a6a4a", trunk(0.42, 0.035)),
        ("leaves", "#6fa65a", blob(0, 0.60, 0, 0.36, 0.33, 0.36)),
        ("leaves-top", "#86ba68", blob(0.10, 0.79, 0.08, 0.24, 0.2469, 0.24)),
    ],
    "conifer": [
        ("trunk", "#7a5c42", trunk(0.25, 0.03)),
        ("leaves", "#4f8556", cone(0.15, 0.72, 0.25, 7)),
        ("leaves-top", "#5e9662", cone(0.48, 1.0, 0.18, 7)),
    ],
}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bbox", required=True, metavar="WEST,SOUTH,EAST,NORTH")
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    features = trees(fetch(args.bbox, args.cache), Area(args.bbox))
    with open(args.out / "trees.geojsonl", "w") as f:
        for feature in features:
            f.write(json.dumps(feature, separators=(",", ":")) + "\n")
    for name, parts in MODELS.items():
        (args.out / f"tree-{name}.glb").write_bytes(glb(parts))
    count = Counter((f["properties"]["kind"], f["properties"]["mapped"]) for f in features)
    for (kind, real), n in sorted(count.items()):
        print(f"{n:6} {kind}, {'from OpenStreetMap' if real else 'invented'}")


if __name__ == "__main__":
    main()
