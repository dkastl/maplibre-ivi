# Elevation

The demo shades the slopes of the land, so hills and valleys show on the
map. The heights come from [Mapterhorn](https://mapterhorn.com/), open
elevation tiles for the whole world; in Japan they are made from the
Geospatial Information Authority's models with 1, 5 and 10 m grids.

![Route 1 in the hills of Hakone, seen from above](images/hillshade-hakone.png)

Picture: © OpenFreeMap © OpenMapTiles © OpenStreetMap contributors,
© Mapterhorn 基盤地図情報（数値標高モデル）（国土地理院）を加工して作成.

The light comes from the theme's sun: from the south-west by day, from the
west at golden hour. At night a weak light comes from the north-west. The
slopes are drawn below water, roads and buildings. The ground itself stays
flat; a draft of MapLibre can [raise it](terrain.md). Any MapLibre Native can
draw the slopes.

## Where the heights come from

| `MAPLIBRE_IVI_ELEVATION` | Elevation |
| --- | --- |
| not set, no offline data folder | Mapterhorn's tiles online |
| not set, with an [offline data](offline.md) folder | its `elevation.pmtiles`, none without that file |
| a PMTiles file, or the URL of one or of a TileJSON | that one |
| `0` | none |

The tiles must be Terrarium-encoded and 512 pixels wide, as Mapterhorn's are.
The demo credits Mapterhorn whichever tiles it uses.

## Cut out an area

You need [pmtiles](https://github.com/protomaps/go-pmtiles).

```sh
demo/elevation/build.sh                                # Tokyo, as the offline data
demo/elevation/build.sh 138.970,35.160,139.110,35.270  # Hakone
```

It writes `demo/elevation/out/elevation.pmtiles` with zoom 0 to 15, 15 being
about 2 metres a pixel. Tokyo takes 20 MB, Hakone 45 MB. A second argument
sets another highest zoom, 12 to 16; a third, another output file. Mapterhorn runs on donations: keep the
area small.

## Drive in the hills

`MAPLIBRE_IVI_ROUTE=hakone` drives a 20 km loop in Hakone instead of the one
in Tokyo: Route 1 over the pass, along Lake Ashi, and back by Owakudani. The
offline data doesn't cover Hakone, so the map comes from the internet:

```sh
MAPLIBRE_IVI_ROUTE=hakone MAPLIBRE_IVI_DEMO=drive \
MAPLIBRE_IVI_ELEVATION=$PWD/demo/elevation/out/elevation.pmtiles \
tools/run-example.sh
```

With the vehicle on KUKSA, `tools/drive-feeder.sh` drives the route:
give it the same one with `ROUTE=$PWD/example/assets/routes/hakone-loop.geojson`.

## Speed

In Hakone, in the low view behind the car, a frame takes about 35 ms with
the slopes and 20 ms without (1920×720, drawn by the CPU alone, no graphics
chip).

## Licence

Show "© Mapterhorn" and the source of the heights with the map; the demo
does. Mapterhorn lists its sources on
[its attribution page](https://mapterhorn.com/attribution).

In Japan the source is 基盤地図情報（数値標高モデル） by 国土地理院. Processed data
must be marked as such (を加工して作成), see the
[terms](https://www.gsi.go.jp/kikakuchousei/kikakuchousei40182.html). This
repository contains no elevation data. Before you pass a file you cut out on
to others, check with 国土地理院 whether you need its approval under the
Survey Act ([questions and answers](https://www.gsi.go.jp/LAW/2930-qa.html)).
