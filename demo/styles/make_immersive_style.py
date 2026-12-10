#!/usr/bin/env python3
"""Turn OpenFreeMap's Liberty style into an "immersive" looking style.

Aims at the look of MapLibre's immersive 3D maps preview, within what
MapLibre Native supports today: warm light-coloured buildings with lighting,
teal water, sandy ground, fewer labels. With --ao it also sets the wall
ambient occlusion properties from maplibre-native PR #4909, which a build
without that PR does not know.

Usage:
  curl -sS https://tiles.openfreemap.org/styles/liberty -o liberty.json
  make_immersive_style.py liberty.json out.json [--ao]

The output keeps Liberty's sources and attribution.
"""
import json
import sys

src, dst = sys.argv[1], sys.argv[2]
with_ao = "--ao" in sys.argv[3:]
style = json.load(open(src))

style["name"] = "Immersive (approximation)"
style["light"] = {
    "anchor": "map",
    "position": [1.15, 210, 30],
    "color": "#fff9ef",
    "intensity": 0.28,
}

WATER = "#73aab4"
GREEN = "#b2d394"
WOOD = "#94c178"
GROUND = "#efe7d8"
BUILDING = "#f7f4ee"

DROP_PREFIXES = ("poi_r", "highway-shield", "road_shield", "road_one_way",
                 "highway-name-minor", "highway-name-path", "highway-name-major",
                 "poi_transit", "waterway_line_label", "airport")

layers = []
for layer in style["layers"]:
    lid = layer["id"]
    paint = layer.setdefault("paint", {})
    if lid.startswith(DROP_PREFIXES):
        continue
    if lid == "background":
        paint["background-color"] = GROUND
    elif lid == "landuse_residential":
        paint["fill-color"] = "#ebe2d1"
    elif lid in ("park", "landcover_grass", "landuse_pitch", "landuse_cemetery"):
        paint["fill-color"] = GREEN
        paint.pop("fill-outline-color", None)
    elif lid == "park_outline":
        continue
    elif lid == "landcover_wood":
        paint["fill-color"] = WOOD
    elif lid == "water":
        paint["fill-color"] = WATER
    elif lid.startswith("waterway_") and layer["type"] == "line":
        paint["line-color"] = WATER
    elif lid == "building":
        paint["fill-color"] = BUILDING
        paint["fill-outline-color"] = "#e4dccf"
    elif lid == "building-3d":
        layer["minzoom"] = 13
        paint["fill-extrusion-color"] = BUILDING
        paint["fill-extrusion-opacity"] = 1
        paint["fill-extrusion-vertical-gradient"] = False
        if with_ao:
            paint["fill-extrusion-ambient-occlusion-wall-intensity"] = 0.6
            paint["fill-extrusion-ambient-occlusion-wall-radius"] = 5
    elif lid == "label_other":
        layout = layer.setdefault("layout", {})
        layout["text-transform"] = "uppercase"
        layout["text-letter-spacing"] = 0.12
        paint["text-color"] = "#5f5a52"
        paint["text-halo-color"] = "rgba(255,255,255,0.8)"
    layers.append(layer)

style["layers"] = layers
json.dump(style, open(dst, "w"), ensure_ascii=False, indent=1)
print(f"{dst}: {len(layers)} layers, ao={with_ao}")
