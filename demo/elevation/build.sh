#!/bin/sh
# Cuts elevation tiles for an area out of Mapterhorn, for the shaded slopes
# and the 3D terrain. See docs/elevation.md.
#
#   demo/elevation/build.sh [WEST,SOUTH,EAST,NORTH] [MAXZOOM] [OUTPUT]
#
# Needs curl, python3 and pmtiles. Default OUTPUT:
# demo/elevation/out/elevation.pmtiles. The default area is inside Tokyo's Yamanote line, as for the offline data.
#
# Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
bbox=${1:-139.690,35.620,139.785,35.745}
# z15 is about 2 m a pixel in Japan, z16 1 m and three times the size. At
# least 12.
maxzoom=${2:-15}
base=https://download.mapterhorn.com
out=${3:-$here/out/elevation.pmtiles}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$(dirname "$out")"

# The server is run on donations and at times answers 503: wait and retry.
extract() {
  for pause in 10 30 60 0; do
    pmtiles extract "$@" && return
    [ "$pause" = 0 ] || sleep "$pause"
  done
  return 1
}

# The whole world to z12 is one file; from z13 there is one per region.
curl -fsSL --retry 4 --retry-delay 10 -o "$tmp/urls.json" "$base/download_urls.json"
regions=$(python3 -I - "$tmp/urls.json" "$bbox" <<'PY'
import json, sys
w, s, e, n = map(float, sys.argv[2].split(","))
for i in json.load(open(sys.argv[1]))["items"]:
    if (i["name"] != "planet.pmtiles" and i["min_lon"] < e and i["max_lon"] > w
            and i["min_lat"] < n and i["max_lat"] > s):
        print(i["url"])
PY
)
# Up to z9 for a wide area around, for what is seen on the horizon.
wide=$(python3 -I - "$bbox" <<'PY'
import sys
w, s, e, n = map(float, sys.argv[1].split(","))
print(f"{w - 1},{s - 1},{e + 1},{n + 1}")
PY
)
extract "$base/planet.pmtiles" "$tmp/0.pmtiles" --bbox="$wide" --maxzoom=9
extract "$base/planet.pmtiles" "$tmp/1.pmtiles" --bbox="$bbox" --minzoom=10 --maxzoom=12
set -- "$tmp/0.pmtiles" "$tmp/1.pmtiles"
k=2
if [ "$maxzoom" -gt 12 ]; then
  for url in $regions; do
    extract "$url" "$tmp/$k.pmtiles" --bbox="$bbox" --minzoom=13 --maxzoom="$maxzoom"
    set -- "$@" "$tmp/$k.pmtiles"
    k=$((k + 1))
  done
fi
pmtiles merge "$@" "$tmp/elevation.pmtiles"
mv "$tmp/elevation.pmtiles" "$out"
ls -l "$out"
