#!/bin/sh
# Builds the offline data folder: the map style with its fonts and icons,
# OpenMapTiles vector tiles and PLATEAU 3D buildings, for the area inside
# Tokyo's Yamanote line. See docs/offline.md.
#
#   demo/offline/build.sh [DATA_DIR]
#
# Needs python3, uv, java 21 or later and tippecanoe (with tile-join).
# Default DATA_DIR: demo/offline/out/maplibre-ivi-data.
# Downloads, once: Planetiler (90 MB), the Geofabrik Kantō extract (about
# 520 MB), Planetiler's water and Natural Earth data (about 60 MB), and the
# PLATEAU building files for the area (about 11 GB). They stay in the caches.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
data=${1:-$here/out/maplibre-ivi-data}
cache="$here/cache"
mkdir -p "$data" "$cache"
data=$(cd "$data" && pwd)

# Inside the Yamanote line, with a little margin: west,south,east,north.
AREA=139.690,35.620,139.785,35.745
# The whole Kantō region at low zoom, so the view beyond the area isn't
# empty: from far away and towards the horizon at a steep pitch.
REGION_MAXZOOM=11

# 1. Style, fonts and icons.
python3 -I "$here/make_style.py" "$data"

# 2. OpenMapTiles vector tiles with Planetiler: the region at low zoom,
#    the area in full detail (z14; MapLibre overzooms it), then one file.
cd "$cache"
if [ ! -f planetiler.jar ]; then
  curl -fsSL -o planetiler.jar.part \
    https://github.com/onthegomap/planetiler/releases/latest/download/planetiler.jar
  mv planetiler.jar.part planetiler.jar
fi
planetiler() {
  java -Xmx4g -jar planetiler.jar --download --area=kanto \
    --download-dir=sources --tmpdir=tmp --force "$@"
}
planetiler --maxzoom="$REGION_MAXZOOM" --output=region.pmtiles
planetiler --bounds="$AREA" --minzoom=$((REGION_MAXZOOM + 1)) --maxzoom=14 \
  --output=area.pmtiles
tile-join --force --no-tile-size-limit --quiet \
  --attribution "© OpenMapTiles © OpenStreetMap contributors" \
  --output "$data/openmaptiles.pmtiles" region.pmtiles area.pmtiles
rm -rf tmp

# 3. PLATEAU buildings for the area.
"$repo/demo/plateau/build.sh" --bbox "$AREA"
cp "$repo/demo/plateau/out/plateau-buildings.pmtiles" \
  "$repo/demo/plateau/out/plateau-attribution.txt" "$data/"

cp "$here/DATA-README.md" "$data/README.md"
du -sh "$data"
