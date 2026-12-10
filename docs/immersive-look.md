# Immersive look and live view

A first try at the look of MapLibre's [immersive 3D maps preview](https://github.com/maplibre/maplibre/discussions/555) with MapLibre Native, shown inside the Flutter app from the [ihs_wl_server spike](spike-wl-server.md). Also: how to watch and use the running app from the host over VNC.

![Tokyo Station with the immersive style and wall ambient occlusion, inside the Flutter app](images/immersive-look-tokyo.png)

*Map data © OpenStreetMap contributors, © OpenMapTiles; tiles and base style by OpenFreeMap. CPU rendering in a VM.*

## What it covers

| Feature of the preview | Here | How |
| --- | --- | --- |
| Light, warm-coloured buildings with lit and shaded sides | Yes | `light` and `fill-extrusion` paint in the style |
| Wall ambient occlusion (darker wall bottoms) | Yes | MapLibre Native [PR #4909](https://github.com/maplibre/maplibre-native/pull/4909), not merged yet |
| Calm colours, few labels, steep camera | Yes | style changes, pitch 70° |
| Ground ambient occlusion | No | [PR #4993](https://github.com/maplibre/maplibre-native/pull/4993) supports Metal, Vulkan and WebGPU only, not OpenGL |
| Sky and haze at the horizon | No | not in MapLibre Native |
| Shadows | No | not in MapLibre Native |
| Roof shapes, landmark meshes, trees | No | needs other data: OpenMapTiles has no roof shapes or trees; PLATEAU for Japan ([#5](https://github.com/dkastl/maplibre-ivi/issues/5)) |

## The style

[`demo/styles/make_immersive_style.py`](../demo/styles/make_immersive_style.py) turns OpenFreeMap's Liberty style into the immersive variant. `--ao` adds the wall ambient occlusion properties; only use it with a MapLibre Native build that has PR #4909, as other builds do not know these properties.

```sh
curl -sS https://tiles.openfreemap.org/styles/liberty -o liberty.json
python3 demo/styles/make_immersive_style.py liberty.json immersive-ao.json --ao
```

## MapLibre Native with wall ambient occlusion

Inside the spike container (see [the spike](spike-wl-server.md) for the setup), next to the normal build:

```sh
cd /work/maplibre-native
git fetch --depth 50 origin pull/4909/head:pr-4909
git worktree add /work/mln-ao pr-4909
cd /work/mln-ao
git submodule update --init --recursive --depth 1
cmake --preset linux-opengl -DCMAKE_C_COMPILER=clang-19 \
  -DCMAKE_CXX_COMPILER=clang++-19 -DMLN_WITH_TOOLS=OFF
cmake --build build-linux-opengl --target mbgl-glfw
```

Tested at PR commit `0474287`.

## Live view over VNC

[`spike/wl-server/view.sh`](../spike/wl-server/view.sh) runs the same stack as `run.sh`, but adds a VNC server (wayvnc) to the headless sway and keeps running. Mouse and keyboard work: drag to pan, Shift + drag to tilt, Ctrl + drag to rotate.

wayvnc runs without a password, so publish the port on the host's loopback only:

```sh
podman run -d --init --name maplibre-ivi-view --privileged \
  -p 127.0.0.1:5900:5900 -v maplibre-ivi-work:/work maplibre-ivi-spike sleep infinity
podman cp spike/wl-server/view.sh maplibre-ivi-view:/work/view.sh
podman cp immersive-ao.json maplibre-ivi-view:/work/immersive-ao.json
podman exec -d \
  -e MAP_STYLE=file:///work/immersive-ao.json \
  -e MLN_BIN=/work/mln-ao/build-linux-opengl/platform/glfw/mbgl-glfw \
  maplibre-ivi-view bash -c 'chmod +x /work/view.sh && /work/view.sh > /work/view.out 2>&1'
```

Then connect a VNC viewer to `localhost:5900`; on macOS, Finder → Go → Connect to Server → `vnc://localhost:5900`.

Settings, all optional: `MAP_STYLE`, `MLN_BIN`, `MAP_LON`, `MAP_LAT`, `MAP_ZOOM`, `MAP_PITCH`, `MAP_BEARING`, `WIDTH`, `HEIGHT`. Logs go to `/work/view`.

## Notes

- `podman cp` does not keep the execute bit, hence the `chmod` above.
- With CPU rendering the map runs at roughly 20–45 frames per second in the VM. That says nothing about car hardware.
- The ambient occlusion's strength and radius are guesses that look right at street level; they may need tuning per zoom level.
