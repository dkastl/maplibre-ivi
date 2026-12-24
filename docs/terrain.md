# 3D ground (experimental)

With a draft of MapLibre Native, the demo raises the ground itself: hills
stand beside the road, and the car drives over the pass.

![Route 1 in Hakone at golden hour](images/terrain-hakone-golden.png)

Picture: © OpenFreeMap © OpenMapTiles © OpenStreetMap contributors,
© Mapterhorn 基盤地図情報（数値標高モデル）（国土地理院）を加工して作成.

The terrain is a [draft pull request](https://github.com/maplibre/maplibre-native/pull/4190)
in MapLibre Native. It can change at any time, so this is a test, not a
feature to rely on. With any other MapLibre Native the ground stays flat,
with [shaded slopes](elevation.md).

## Try it

Build the plugin (see [Texture plugin](texture-plugin.md)) against the
draft: branch `feature/terrain-3d` of `maplibre/maplibre-native`, tested at
commit `48d173f2f73c5247f4d6e4091082aa4a9694fd6a`. The build finds the
terrain by itself and says so (`maplibre_ivi: … 3D terrain ON`).

Then drive in Hakone, with the [elevation cut out](elevation.md#cut-out-an-area)
for it:

```sh
MAPLIBRE_IVI_ROUTE=hakone MAPLIBRE_IVI_DEMO=drive \
MAPLIBRE_IVI_ELEVATION=$PWD/demo/elevation/out/elevation.pmtiles \
tools/run-example.sh
```

`MAPLIBRE_IVI_ROUTE=hakone-tunnel` starts 300 m before a tunnel.
`MAPLIBRE_IVI_TERRAIN=0` keeps the ground flat.

## The camera

The camera keeps its place behind the car, measured from the ground: it
rises and falls with the land, smoothed over about half a
second, and never comes closer to a slope than 3 m. Distant hills fade into the colour of the sky.

## Tunnels

The heights describe the surface, so MapLibre lays a road in a tunnel over
the hill, and the camera would climb the hill.

![In the tunnel on Route 138, seen from above](images/terrain-tunnel.png)

- The route names its tunnels, from and to in metres along the line:
  `"tunnels": [[310, 415]]` in the properties of its GeoJSON feature. They
  are entered by hand for now.
- In a tunnel, the camera's height runs straight from one entrance to the other.
  The map has to have loaded the ground at both once; until then it takes the
  hill's height, which can happen in a long tunnel.
- The low view rises to the view from above before the entrance and comes
  back down after the exit.
- Roads and railways in tunnels are dashed.

Bridges have the opposite problem and are not handled: the road follows the
valley floor.

## With the aerial photo

The [aerial photo](aerial-photo.md) lies on the hills too, with the button or
`MAPLIBRE_IVI_PHOTO=1`. Tunnels stay dashed on top of it.

![Route 1 in Hakone with the aerial photo on the hills](images/terrain-hakone-photo.png)

Picture: © OpenFreeMap © OpenMapTiles © OpenStreetMap contributors,
© Mapterhorn 基盤地図情報（数値標高モデル）（国土地理院）を加工して作成,
地理院タイル（全国最新写真）.

## Limits

- **Speed.** Without a graphics chip, a frame in the low view takes roughly
  350 to 1,000 ms at 1920×720, at times more, against 35 ms on flat ground
  with shaded slopes. The view from above takes about 140 ms. With
  less detail in the distance (`MAPLIBRE_IVI_TILE_LOD_SCALE=6`) the low view
  took 240 to 400 ms instead of 550 to 850 ms on the same stretch. Not
  measured on a graphics chip yet.
- **Trees.** MapLibre's model layer doesn't lift its models onto the
  terrain, so the [trees](trees.md) are left out.
- **Shadows.** The draft doesn't have the [building shadows](shadows.md).
- While tiles load, a slope can show for some seconds without its shading, and
  distant buildings can stand before the hill under them is there.
