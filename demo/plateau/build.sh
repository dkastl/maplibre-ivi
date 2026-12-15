#!/bin/sh
# Builds the PLATEAU building tiles for the demo routes:
# download (fetch.py), blocks from roof faces (convert.py), vector tiles
# (tippecanoe) in one PMTiles file. See docs/plateau.md.
#
#   demo/plateau/build.sh [MESH...] [--bbox WEST,SOUTH,EAST,NORTH]
#
# Needs python3, uv and tippecanoe. Output: demo/plateau/out/.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
cache="$here/cache"
out="$here/out"
mkdir -p "$out"

python3 -I "$here/fetch.py" --cache "$cache" "$@"

uv run --quiet "$here/convert.py" --sources "$cache/sources.json" \
  -o "$out/buildings.geojsonl"

attribution=$(python3 -I -c '
import json, sys
fs = json.load(open(sys.argv[1]))
wards = dict(sorted({c: w for f in fs
                     for c, w in zip(f["cityCodes"], f["cities"])}.items()))
years = sorted({str(f["year"]) for f in fs})
print("「3D都市モデル（Project PLATEAU）" + "・".join(wards.values())
      + "（" + "・".join(years) + "年度）」（国土交通省）を加工して作成")
' "$cache/sources.json")

# z13: the driving style shows 3D buildings from there. z16 is detailed
# enough; MapLibre overzooms it. Tiles stay under tippecanoe's 500 kB by
# leaving out the smallest buildings where needed. For the area inside the
# Yamanote line that is z13-14 only, drawn far from the camera; check the
# "strategies" in the metadata (pmtiles show) for other areas.
# Relative paths: tippecanoe records its command line in the metadata.
cd "$here"
tippecanoe --force --quiet \
  --output out/plateau-buildings.pmtiles \
  --layer building \
  --name "PLATEAU buildings (maplibre-ivi demo)" \
  --attribution "$attribution" \
  --minimum-zoom 13 --maximum-zoom 16 \
  --drop-smallest-as-needed \
  --no-tiny-polygon-reduction \
  out/buildings.geojsonl

printf '%s\n' "$attribution" > "$out/plateau-attribution.txt"
ls -l "$out/plateau-buildings.pmtiles"
echo "$attribution"
