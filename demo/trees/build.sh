#!/bin/sh
# Builds the trees for the demo routes: points from OpenStreetMap (trees.py),
# vector tiles (tippecanoe) in one PMTiles file, and two tree models. See
# docs/trees.md.
#
#   demo/trees/build.sh [WEST,SOUTH,EAST,NORTH]
#
# Needs uv and tippecanoe. Output: demo/trees/out/. The default area is
# around the Imperial Palace loop. The OpenStreetMap data comes from the
# public Overpass server: keep the area small.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
bbox=${1:-139.738,35.668,139.776,35.697}

uv run --quiet "$here/trees.py" --bbox="$bbox" \
  --cache "$here/cache" --out "$here/out"

# z14 and z15: the app draws trees from z14, and MapLibre overzooms z15. Every
# tree is kept.
# Relative paths: tippecanoe records its command line in the metadata.
cd "$here"
tippecanoe --force --quiet \
  --output out/trees.pmtiles \
  --layer tree \
  --name "Trees (maplibre-ivi demo)" \
  --attribution "© OpenStreetMap contributors" \
  --minimum-zoom 14 --maximum-zoom 15 \
  --drop-rate 1 --no-feature-limit --no-tile-size-limit \
  out/trees.geojsonl
ls -l out/
