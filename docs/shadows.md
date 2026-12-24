# Building shadows (experimental)

Buildings cast shadows on the ground by day and at golden hour. MapLibre
Native has no shadows yet, so this needs a patched version.

![Driver's view at golden hour: the shadows of tall buildings lie across the road](images/shadows-golden.png)

Picture: © OpenMapTiles © OpenStreetMap contributors;
「3D都市モデル（Project PLATEAU）」（国土交通省）を加工して作成.

## The MapLibre Native branch

Build the plugin against the `ivi-experimental` branch of
[dkastl/maplibre-native](https://github.com/dkastl/maplibre-native/tree/ivi-experimental):

```sh
git clone --recursive --shallow-submodules --branch ivi-experimental \
  https://github.com/dkastl/maplibre-native.git
```

It is MapLibre Native's `main` of 2026-12-17 plus one commit: the changes of
the draft pull request
[maplibre-native#4599](https://github.com/maplibre/maplibre-native/pull/4599).
The new paint properties may still change or never land in this form. When
shadows land in MapLibre Native, the demo goes back to the official version.

With an official MapLibre Native the demo runs as before, without shadows.
The app asks the library first (`mapDrawsShadows`), because MapLibre drops
the whole buildings layer when it finds a property it doesn't know.

`MAPLIBRE_IVI_SHADOWS=0` turns the shadows off, for example to compare speed.

## In the style

`example/lib/themes.dart` sets four paint properties on the buildings:

| Property | Meaning |
| --- | --- |
| `fill-extrusion-shadow-opacity` | 0 (the default) turns shadows off |
| `fill-extrusion-shadow-color` | the colour laid over the ground |
| `fill-extrusion-shadow-azimuth` | the direction the shadow falls, in degrees from north |
| `fill-extrusion-shadow-length` | metres of shadow per metre of height |

The style's `light` does not move the shadows. When you change the light of
a theme, change both: the azimuth is the sun's plus 180 degrees, the length
the tangent of its polar angle. The golden theme cuts that from 4.7 to 1.8;
with the full length the whole city would lie in shadow.

## Limits

- Shadows fall on the flat ground only, not on other buildings.
- Trees and the vehicle cast none; trees get a soft dark spot instead.

## Speed

Golden hour, driver's view at Hanzomon, 1920x720, drawn on the CPU
(llvmpipe) on a machine with other work running, two runs each: about 161 ms
a frame without shadows and trees, 183 ms with both. A wide city view with
shadows only took about twice as long. Not measured on a real GPU yet.
