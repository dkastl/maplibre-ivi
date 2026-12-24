# maplibre-ivi offline map data

Built by `demo/offline/build.sh` in [maplibre-ivi](https://github.com/dkastl/maplibre-ivi)
for the area inside Tokyo's Yamanote line. Point the app at this folder
with `MAPLIBRE_IVI_DATA=/path/to/this/folder`; see `docs/offline.md` there.

| File | What | Licence and credit |
| --- | --- | --- |
| `openmaptiles.pmtiles` | Vector tiles, OpenMapTiles schema, made with Planetiler from OpenStreetMap | Data: [ODbL](https://opendatacommons.org/licenses/odbl/), © OpenStreetMap contributors. Schema: © OpenMapTiles |
| `plateau-buildings.pmtiles` | 3D buildings from Project PLATEAU, processed | [PLATEAU site policy](https://www.mlit.go.jp/plateau/site-policy/) (compatible with CC BY 4.0); credit in `plateau-attribution.txt` |
| `elevation.pmtiles` | Elevation tiles by [Mapterhorn](https://mapterhorn.com/), cut to the area. Not there if it was left out | © Mapterhorn ([sources](https://mapterhorn.com/attribution)); in Japan 基盤地図情報（数値標高モデル）（国土地理院）, processed, under the [GSI content terms](https://www.gsi.go.jp/kikakuchousei/kikakuchousei40182.html) |
| `style.json` | OpenFreeMap's "liberty" style, URLs pointing into this folder | Derived from [OSM Liberty](https://github.com/maputnik/osm-liberty/blob/gh-pages/LICENSE.md) by OpenFreeMap: style code BSD-3-Clause; design derived from OSM Bright (CC BY 3.0) and the OpenMapTiles design (CC BY 4.0), which asks for the OpenMapTiles credit |
| `sprites/` | The style's icons | as the style |
| `fonts/` | Noto Sans glyphs as served by OpenFreeMap, only the ranges for Japanese and English labels (others are empty files) | [SIL Open Font License](https://openfontlicense.org/) |

This folder contains a database derived from OpenStreetMap. If you pass it
on, offer it under the ODbL and keep the credits.
