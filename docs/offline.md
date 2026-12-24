# Offline map data

A car often drives without a network, and a demo shouldn't fail because the
venue's Wi-Fi does. With an offline data folder, the demo loads everything
from disk and needs no internet: the map style, the vector tiles, the fonts
and icons, the [PLATEAU 3D buildings](plateau.md) and the
[elevation](elevation.md). The folder covers the
area inside Tokyo's Yamanote line in full detail, and the Kantō region at
low zoom, so the view beyond the area isn't empty.

Without the folder, the demo loads the map online, as before.

![Shinjuku by day, rendered with no network](images/offline-shinjuku-day.png)

*Rendered by MapLibre Native (GLFW app, CPU rendering) in a container with
no network, from the data folder only. Buildings: 「3D都市モデル（Project
PLATEAU）千代田区・中央区・港区・新宿区・文京区・台東区・江東区・品川区・目黒区・渋谷区・中野区・豊島区・北区・荒川区・板橋区（2025年度）」（国土交通省）を加工して作成.
Map data © OpenStreetMap contributors, © OpenMapTiles.*

## Prepare the data

Do this once, on a machine with internet. You need Python 3,
[uv](https://docs.astral.sh/uv/), Java 21 or later and
[tippecanoe](https://github.com/felt/tippecanoe) (2.17 or later, with
`tile-join`), [pmtiles](https://github.com/protomaps/go-pmtiles) for the
elevation (left out without it), and about 13 GB of free disk space.

```sh
demo/offline/build.sh
```

It writes the folder to `demo/offline/out/maplibre-ivi-data/` (or give
another path as the first argument). It takes about half an hour, most of
it downloading. Then copy the folder to where the demo runs.

What it does:

1. **Style, fonts and icons** (`make_style.py`): downloads OpenFreeMap's
   "liberty" style, its sprites and the glyph ranges of the fonts it names
   that Japanese and English labels need (Latin, Greek, symbols, kana and
   the CJK ideographs; not Hangul, CJK Extension A or other scripts).
   It writes `style.json` with every URL pointing into the folder as
   `{data}/…`; the app puts in the folder's location when it loads the
   style, so the folder can live anywhere. The style's own shaded relief
   layer, which needs another online source, is left out.
2. **Vector tiles**: [Planetiler](https://github.com/onthegomap/planetiler)
   0.11.2 (a fixed release, checked by SHA-256) with its OpenMapTiles profile, from Geofabrik's Kantō extract (about
   520 MB) and Planetiler's water and Natural Earth data (about 60 MB). Two runs: the
   whole region up to zoom 11, and the Yamanote area from zoom 12 to 14
   (MapLibre overzooms 14). `tile-join` puts them into
   `openmaptiles.pmtiles`.
3. **PLATEAU buildings**: `demo/plateau/build.sh --bbox …` for the 128
   meshes of the area (about 11 GB of CityGML) into
   `plateau-buildings.pmtiles`, with its credit in `plateau-attribution.txt`.
4. **Elevation**: `demo/elevation/build.sh` cuts the area out of
   Mapterhorn's tiles into `elevation.pmtiles`.

The downloads stay in `demo/offline/cache/` and `demo/plateau/cache/`, so
running it again only rebuilds; the elevation is fetched each time. Neither they nor the folder are in git.

| In the folder | Size |
| --- | --- |
| `fonts/` | about 56 MB |
| `openmaptiles.pmtiles` | about 25 MB |
| `plateau-buildings.pmtiles` | about 60 MB (about 430,000 buildings) |
| `elevation.pmtiles` | about 20 MB |
| `style.json`, `sprites/`, `README.md`, `plateau-attribution.txt` | under 1 MB |

## Use it

Set `MAPLIBRE_IVI_DATA` in the app's environment, for example when running
it on ivi-homescreen:

```sh
MAPLIBRE_IVI_DATA=/path/to/maplibre-ivi-data homescreen -b /path/to/bundle
```

Then:

- every map in the demo, the cluster's and the normal demo's, uses the
  folder's style instead of `STYLE_URL` or `THEME_BASE_STYLE_URL`;
- the driving style and the [themes](simulated-drive.md#themes) are made
  from it as before;
- the PLATEAU buildings come from the folder, unless `PLATEAU_TILES_URL`
  is set at build time;
- the heights for the shaded slopes come from the folder, unless
  `MAPLIBRE_IVI_ELEVATION` names others;
- the map credit names OpenMapTiles and OpenStreetMap, PLATEAU with the
  wards the folder was built from, and the source of the heights.

If the folder's `style.json` can't be read, the normal demo says so instead
of showing a map, and the driving map is blank: the demo never falls back
to the online map while `MAPLIBRE_IVI_DATA` is set.

Outside the area there is only the low-zoom map. Close up, the map ends at
the edge of the area; towards the horizon the region's low-zoom map shows
again:

![The northern edge of the area at Ikebukuro](images/offline-ikebukuro-edge.png)

## Licences

The folder's `README.md` lists them. In short: the tiles are a database
derived from OpenStreetMap (ODbL, © OpenStreetMap contributors,
© OpenMapTiles); the PLATEAU buildings as in [PLATEAU buildings](plateau.md); the elevation as in
[Elevation](elevation.md#licence);
the style is OpenFreeMap's version of OSM Liberty (code BSD-3-Clause; design derived from OSM Bright, CC BY 3.0, and the OpenMapTiles design, CC BY 4.0, which asks for the OpenMapTiles credit); the
fonts are Noto Sans (SIL Open Font License). If you pass the folder on,
offer it under the ODbL and keep the credits.
