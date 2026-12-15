#!/bin/sh
# Builds the PLATEAU building tiles for the demo routes:
# download (fetch.py), blocks from roof faces (convert.py), vector tiles
# (tippecanoe) in one PMTiles file. See docs/plateau.md.
#
#   demo/plateau/build.sh [MESH...]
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

# Only the files of the meshes asked for (all in sources.json).
files=$(python3 -I -c '
import json, sys
for f in json.load(open(sys.argv[1])): print(sys.argv[2] + "/" + f["file"])
' "$cache/sources.json" "$cache")

# shellcheck disable=SC2086 # one path per word, no spaces in them
uv run --quiet "$here/convert.py" $files -o "$out/buildings.geojsonl"

attribution=$(python3 -I -c '
import json, sys
fs = json.load(open(sys.argv[1]))
wards = dict(sorted({c: w for f in fs
                     for c, w in zip(f["cityCodes"], f["cities"])}.items()))
years = sorted({str(f["year"]) for f in fs})
print("3D都市モデル（Project PLATEAU）" + "・".join(wards.values())
      + "（" + "・".join(years) + "年度）（国土交通省）を加工して作成")
' "$cache/sources.json")

# z13: the driving style shows 3D buildings from there. z16 is detailed
# enough; MapLibre overzooms it. Keep every building at every zoom: the
# area is small and buildings popping in at a steep pitch look wrong.
# Relative paths: tippecanoe records its command line in the metadata.
cd "$here"
tippecanoe --force --quiet \
  --output out/plateau-buildings.pmtiles \
  --layer building \
  --name "PLATEAU buildings (maplibre-ivi demo)" \
  --attribution "$attribution" \
  --minimum-zoom 13 --maximum-zoom 16 \
  --no-feature-limit --no-tile-size-limit \
  --no-tiny-polygon-reduction \
  out/buildings.geojsonl

ls -l "$out/plateau-buildings.pmtiles"
echo "$attribution"
