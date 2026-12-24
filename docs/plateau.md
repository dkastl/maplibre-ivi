# Japanese 3D buildings from PLATEAU

By default the 3D buildings in the demo come from OpenStreetMap through the
OpenMapTiles schema: footprints extruded to a height or a number of floors.
In Japan, the national [Project PLATEAU](https://www.mlit.go.jp/plateau/)
publishes open 3D city models with measured heights and, in the city centres,
roof shapes (LOD2). `demo/plateau/` turns them into vector tiles for the area
of the demo route, and the app can draw those instead.

![Marunouchi from the Imperial Palace gardens with PLATEAU buildings](images/plateau-marunouchi-day.png)

*The same view with OpenStreetMap buildings:*

![Marunouchi with OpenStreetMap buildings](images/plateau-marunouchi-osm.png)

![Hibiya at golden hour with PLATEAU buildings](images/plateau-hibiya-golden.png)

*Buildings: 「3D都市モデル（Project PLATEAU）千代田区・中央区・港区（2025年度）」（国土交通省）を加工して作成. Map data © OpenStreetMap contributors, © OpenMapTiles; tiles and base style by OpenFreeMap. MapLibre Native (GLFW app, CPU rendering), pitch 70°.*

## What MapLibre Native can draw

MapLibre Native draws 3D buildings only as `fill-extrusion` layers: one
flat-topped block per polygon, from a base height to a top height. It has no
3D Tiles support, so PLATEAU's own 3D Tiles can't be used. Since December 2026
it has a layer for glTF models ([trees](trees.md) use it), but without textures;
PLATEAU's LOD3 landmark meshes would first have to be converted.

To come close to the LOD2 shapes anyway, every roof face of a building
becomes its own block, from the ground to the height of that face. Roof faces
of one building at about the same height are merged first. Podiums, setbacks
and towers keep their shape. Sloped and curved roofs become stairs: a sloped
face is cut into bands 1 m high, each a block at the height of its upper edge.

Buildings without LOD2 roofs fall back to their LOD1 block, then to their
LOD0 outline with the measured height.

## Building the tiles

Needs Python 3, [uv](https://docs.astral.sh/uv/) and
[tippecanoe](https://github.com/felt/tippecanoe) (2.17 or later, for PMTiles
output).

```sh
demo/plateau/build.sh
```

1. `fetch.py` asks the [PLATEAU data catalogue API](https://api.plateauview.mlit.go.jp/datacatalog/)
   which CityGML files cover each 1 km mesh, and downloads the building
   (`bldg`) files into `demo/plateau/cache/`, along with `sources.json`
   (wards, year and URL of each file). Tokyo publishes a mesh's file whole in
   every ward's dataset that touches the mesh, so a file can belong to
   several wards; it is fetched once.
2. `convert.py --sources cache/sources.json` turns them into blocks (see
   above), one GeoJSON feature per line. Heights go into `render_height` and `render_min_height`, the
   properties OpenMapTiles uses, in metres above the building's lowest
   point.
3. tippecanoe writes `demo/plateau/out/plateau-buildings.pmtiles`, layer
   `building`, zoom 13 to 16.

`--bbox WEST,SOUTH,EAST,NORTH` fetches every mesh covering a box instead;
the [offline data](offline.md) uses it for the area inside the Yamanote
line. Tiles leave out the smallest buildings where one would grow past
500 kB. For the Yamanote area that happens at zoom 13 and 14 only, which are
drawn far from the camera; from zoom 15 every building is there. For other
areas, the `strategies` in the tiles' metadata (`pmtiles show`) say where
buildings were left out.

By default it fetches the nine meshes around the
[Imperial Palace loop](simulated-drive.md#the-route-and-the-drive):

```text
53394529  53394620  53394621
53394519  53394610  53394611
53394509  53394600  53394601
```

That is about 1 GB of CityGML (FY2025 data, spec 5.0) and about 8,400
buildings, 7,000 of them with LOD2 roofs; the tiles are about 4.5 MB. Other meshes: `demo/plateau/build.sh MESH...`.
`demo/plateau/fetch.py --dry-run MESH...` lists the files and sizes without
downloading. Neither the downloads nor the tiles are in git.

## Using them in the app

Build the example with the tiles' URL:

```sh
flutter build bundle \
  --dart-define=PLATEAU_TILES_URL=pmtiles://file:///path/to/plateau-buildings.pmtiles
```

MapLibre Native reads PMTiles from a file or over HTTP
(`pmtiles://https://…`). The driving style (`drivingStyle` in
`example/lib/drive.dart`, see [the map style while driving](simulated-drive.md#the-map-style-while-driving))
then adds a `plateau` source and puts a PLATEAU building layer in place of
the OpenMapTiles 3D buildings (`example/lib/plateau.dart`):

- The new layer copies the paint of the style's building extrusion, so it
  looks the same and keeps any extra paint the base style sets, such as
  wall ambient occlusion.
- Its source layer is also called `building`, so the
  [themes](simulated-drive.md#themes) recolour it as they do the original.
- The OpenMapTiles 3D buildings go. MapLibre Native can't leave out only the
  ones inside the PLATEAU area, and both together draw doubled walls. Their
  flat footprints stay, so outside the PLATEAU area the city is flat.

Without `PLATEAU_TILES_URL` nothing changes.

## Licence and attribution

PLATEAU's open data comes under the
[PLATEAU site policy](https://www.mlit.go.jp/plateau/site-policy/): the
Public Data License version 1.0 (公共データ利用規約 第1.0版), which is
compatible with CC BY 4.0. You may also use it under ODbL or ODC-BY. The
copyright of the 3D city models belongs to the local governments, here the
Tokyo Metropolitan Government's wards.

The policy asks you to name the source and, for edited data, to say that it
was edited and not to present it as MLIT's own. The tiles are edited data,
so the app and the tiles' metadata credit them as:

> 「3D都市モデル（Project PLATEAU）千代田区・中央区・港区（2025年度）」（国土交通省）を加工して作成

(3D city model, Project PLATEAU, Chiyoda, Chuo and Minato wards, FY2025,
MLIT; processed for this demo.) `build.sh` writes this line from
`sources.json`, so it names the wards and years of the meshes you fetched.
The app shows a fixed line for the default meshes
(`plateauAttribution` in `example/lib/plateau.dart`); change it there if you
build other meshes.

The tiles made here may be shared under CC BY 4.0 with that credit.

## Limits

- Sloped and curved roofs are stairs, not slopes.
- No LOD3: landmark details such as Tokyo Station's domes would have to be
  converted to glTF models.
- Outside the meshes built, there are no 3D buildings.
- LOD1 and LOD0 fallbacks fill courtyards (their outlines lose inner rings)
  and use only a building's first LOD1 solid. Few buildings here need them.
- The normal demo's map credit names PLATEAU whenever the tiles are set,
  also before driving, when its map doesn't draw them.
- No textures and no bridges: only `bldg`. Trees come from
  [OpenStreetMap](trees.md).
