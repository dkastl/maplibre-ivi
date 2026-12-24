# Trees

Low-poly trees stand in parks and woods and along streets, drawn as 3D
models that buildings can hide.

![Driver's view by day: trees between the lanes, along the moat and in the park](images/trees-day.png)

Picture: © OpenMapTiles © OpenStreetMap contributors;
「3D都市モデル（Project PLATEAU）」（国土交通省）を加工して作成.

They need a MapLibre Native with the glTF model layer and its OpenGL
support, merged on 2026-12-11. The [branch with shadows](shadows.md) has it.
The plugin's build finds the layer by itself and says so
(`maplibre_ivi: glTF model layer ON`). Without it the app leaves the trees
out.

## Build the data

You need [uv](https://docs.astral.sh/uv/) and
[tippecanoe](https://github.com/felt/tippecanoe).

```sh
demo/trees/build.sh
```

It writes `trees.pmtiles` and two models to `demo/trees/out/`, for the area
around the [Imperial Palace loop](simulated-drive.md#the-route-and-the-drive).
Give another area as `WEST,SOUTH,EAST,NORTH`. Keep it small: the data comes
from a public OpenStreetMap server (Overpass). The answer is kept in
`demo/trees/cache/`; delete that folder to get newer data.

Then point the app at the folder, or copy the files into the
[offline data](offline.md) folder:

```sh
MAPLIBRE_IVI_TREES=/path/to/demo/trees/out homescreen -b /path/to/bundle
```

## Which trees are real

- **Real places:** single trees and rows of trees mapped in OpenStreetMap.
  Along a row, the trees stand every 8 metres.
- **Invented:** woods, parks and grass are filled with trees on an irregular
  grid, dense in woods and sparse on grass, and never on water, roads or
  buildings.

Heights are invented for all of them. In the default area about a fifth of
the 8,200 trees stand at real places. The property `mapped` tells them apart.

## Limits

- MapLibre's model layer copies the model for every tree, and takes up to
  about a million vertices a tile. So the models are very simple.
- It draws plain colours only, no textures.
- Trees are drawn from zoom 14, their shade on the ground from zoom 15.

## Licence

The points are derived from OpenStreetMap: © OpenStreetMap contributors,
[ODbL](https://opendatacommons.org/licenses/odbl/). If you pass `trees.pmtiles`
on, offer it under the ODbL and keep the credit. The models are made by
`trees.py` and come under this repository's licence.
