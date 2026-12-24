# Building shadows (experimental)

Buildings cast shadows on the ground by day and at golden hour. MapLibre
Native has no shadows yet, so this needs a patched version.

![Driver's view at golden hour: the shadows of tall buildings lie across the road](images/shadows-golden.png)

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
| `fill-extrusion-shadow-color` | |
| `fill-extrusion-shadow-azimuth` | the direction the shadow falls, in degrees from north |
| `fill-extrusion-shadow-length` | metres of shadow per metre of height |

The style's `light` does not move the shadows. When you change the light of
a theme, change both: the azimuth is the sun's plus 180 degrees, the length
the tangent of its polar angle.

## Limits

- Shadows fall on the flat ground only, not on other buildings.
- Trees and the vehicle cast none; trees get a soft dark spot instead.
