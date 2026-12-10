# Spike: MapLibre Native inside Flutter via ihs_wl_server

Issue [#1](https://github.com/dkastl/maplibre-ivi/issues/1). Run in December 2026.

![MapLibre Native showing Tokyo Station in 3D inside a Flutter app on ivi-homescreen](images/spike-wl-server-tokyo.png)

The picture shows the unchanged MapLibre Native GLFW sample app inside a Flutter app running on ivi-homescreen. The bar at the top is the Flutter app ([ihs_wl_server's example](https://github.com/toyota-connected/ihs_wl_server/tree/main/dart/ihs_wayland_server/example)); everything below it is the map, a Wayland client shown in a Flutter platform view. Style: [OpenFreeMap](https://openfreemap.org/) Liberty, with 3D buildings.

## Result

It works with no plugin code: ivi-homescreen, ihs_wl_server and MapLibre Native fit together as they are.

- **Setup:** Ubuntu 24.04 arm64 container, headless sway, CPU rendering (Mesa llvmpipe), 1280×720. ivi-homescreen with the Wayland EGL backend, as a client of sway.
- **Speed:** MapLibre rendered 22–29 frames per second on 7 CPU cores, with no GPU. That figure says nothing about car hardware; it only shows the path is not a bottleneck.
- **Not checked:** touch and keyboard input (headless, no input devices), a GPU path with dma-bufs end to end, and AGL images.

## How to run it

On a Linux or macOS host with Podman (or Docker) running arm64 Linux:

```sh
podman build --platform linux/arm64 -t maplibre-ivi-spike spike/wl-server
podman volume create maplibre-ivi-work
podman run -d --name maplibre-ivi-spike --privileged \
  -v maplibre-ivi-work:/work maplibre-ivi-spike sleep infinity
```

Inside the container, under `/work`:

1. Clone `toyota-connected/ivi-homescreen` (with submodules), `toyota-connected/ihs_wl_server`, `toyota-connected/emb_cli` and `maplibre/maplibre-native` (with submodules).
2. Build ivi-homescreen's shared library into `/work/prefix` and the shell into `/work/build-ihs` with `-DBUILD_COMPOSITOR=ON -DBUILD_BACKEND_WAYLAND_EGL=ON -DDISABLE_PLUGINS=ON` (clang-19), as in ivi-homescreen's `wayland-smoke` CI job.
3. Install Flutter with `emb flutter --flutter-version "$(cat .flutter-version)"` in the ivi-homescreen checkout.
4. Add `hooks: user_defines: ihs_wayland_server: pkg_config_path: /work/prefix/lib/pkgconfig` to the example's `pubspec.yaml`, then `emb bundle --app-path <example> -m debug --build --exec-native`.
5. Build MapLibre Native: `cmake --preset linux-opengl -DCMAKE_C_COMPILER=clang-19 -DCMAKE_CXX_COMPILER=clang++-19 -DMLN_WITH_TOOLS=OFF`, then build the `mbgl-glfw` target.
6. Copy [`spike/wl-server/run.sh`](../spike/wl-server/run.sh) into the container and run it. Screenshots land in `/work/out`.

## Pitfalls found

- **emb on arm64 hosts.** `emb bundle` sends its work to an x86_64 Docker container when the host is not x86_64, because `gen_snapshot` (needed for release builds) is x86_64 only. For debug builds, `--exec-native` builds on arm64 directly.
- **GLFW ignores activation tokens.** The example's `LAUNCH` setting binds the view to the client by `XDG_ACTIVATION_TOKEN`, which GLFW does not use, so the view stayed empty. Starting the client ourselves on the server's socket, with no `APP_ID`, binds the first window that maps.
- **Stale sockets.** A `wayland-ihs-0` socket left by an earlier run made the client connect before the server listened. The script deletes old sockets and waits for the server's "listening" log line.
- **No GPU means shared memory.** With CPU rendering, the client sends frames as `wl_shm` buffers. ihs_wl_server copies them into dma-bufs from a dma-heap or a GPU render node. It picks contiguous heaps only by itself, so `IHS_WL_STAGING_HEAP=system` is needed in a VM.
- **Rootless containers.** In rootless Podman, `/dev/dma_heap/system` belongs to the VM's root and cannot be opened from the container. Either run the container rootful, or make the device readable in the VM (lasts until the VM restarts):

  ```sh
  podman --connection podman-machine-default-root run --rm --privileged \
    -v /dev:/hostdev docker.io/library/alpine:3 \
    chmod 666 /hostdev/dma_heap/system /hostdev/udmabuf
  ```

## What it means for the plan

- The Wayland-client route is a working fallback and a quick way to show any MapLibre Native build (for example one with the immersive 3D features) inside a Flutter app.
- It is not the product: the map is a separate process with its own window, camera control from Dart would need a side channel, and on a GPU every frame still crosses a process boundary (zero-copy with dma-bufs, but more moving parts). The texture plugin ([#2](https://github.com/dkastl/maplibre-ivi/issues/2)) stays the main deliverable.
- Next useful checks: the same run on hardware with a GPU (Raspberry Pi 5 or an AGL board, [#4](https://github.com/dkastl/maplibre-ivi/issues/4)), and input.
