# Aerial photo

While driving, a button switches the land between the drawn map and an
aerial photo: at the bottom right of the cluster, left of the
[view](simulated-drive.md#map-views) and [theme](simulated-drive.md#themes)
buttons, and beside them in the toolbar of the normal demo.
`MAPLIBRE_IVI_PHOTO=1` starts with the photo.

![Hakone from above as an aerial photo, with the photo button at the bottom right](images/aerial-photo-hakone.png)

Picture: © OpenFreeMap © OpenMapTiles © OpenStreetMap contributors,
地理院タイル（全国最新写真）.

- Roads, 3D buildings and the route stay drawn on top. The
  [shaded slopes](elevation.md) are left out: the photo has its own light.
- It works in every view. Close behind the car the photo is blurry: one
  pixel covers about half a metre.
- The photos were taken by day. The golden hour theme warms them, the night
  theme darkens them.

## Limits

- The photos cover Japan only. Elsewhere the drawn land shows, except near
  Japan: parts of Korea and Russia are white.
- In the distance the land is a satellite image, coarser than the photos.
- They come from the internet, so there is no button with the
  [offline data](offline.md) folder.

## Credit

The photos are 全国最新写真 from 地理院タイル, tiles by the Geospatial Information
Authority of Japan (国土地理院). Its
[list of tiles](https://maps.gsi.go.jp/development/ichiran.html) says what to
credit. The demo shows that while the photo shows: the tiles with the address
of the list, and the sources of the satellite images.
