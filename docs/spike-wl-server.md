# Spike: MapLibre Native inside Flutter via ihs_wl_server

Issue [#1](https://github.com/dkastl/maplibre-ivi/issues/1). Done in December 2026.

![MapLibre Native showing Tokyo Station in 3D inside a Flutter app on ivi-homescreen](images/spike-wl-server-tokyo.png)

The picture shows the unchanged MapLibre Native GLFW sample app inside a Flutter app running on ivi-homescreen. The bar at the top is the Flutter app ([ihs_wl_server's example](https://github.com/toyota-connected/ihs_wl_server/tree/main/dart/ihs_wayland_server/example)); everything below it is the map, a Wayland client shown in a Flutter platform view. Style: [OpenFreeMap](https://openfreemap.org/) Liberty, with 3D buildings. Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright).

## Result

It works with no plugin code: ivi-homescreen, ihs_wl_server and MapLibre Native fit together as they are.

- **Setup:** Ubuntu 24.04 arm64 container, headless sway, CPU rendering (Mesa llvmpipe), 1280×720. ivi-homescreen with the Wayland EGL backend, as a client of sway.
- **Speed:** MapLibre reported 22–38 frames per second on 7 CPU cores, with no GPU (its "Frame time" lines in `out/map.log`, which `run.sh` prints at the end). That figure says nothing about car hardware; it only shows the path is not a bottleneck.
- **Not checked:** touch and keyboard input (headless, no input devices), a GPU path with dma-bufs end to end, and AGL images.

## How to run it

Versions used:

| Source | Revision |
| --- | --- |
| [toyota-connected/ivi-homescreen](https://github.com/toyota-connected/ivi-homescreen) | `3d16e3030b0e` |
| [toyota-connected/ihs_wl_server](https://github.com/toyota-connected/ihs_wl_server) | `2ac9766fdffd` |
| [toyota-connected/emb_cli](https://github.com/toyota-connected/emb_cli) | `e023562bfada` |
| [maplibre/maplibre-native](https://github.com/maplibre/maplibre-native) | `63df120cc539` |
| Flutter | 3.50.2 (from ivi-homescreen's `.flutter-version`) |

The commands assume an arm64 Linux container (for example Podman on an Apple Silicon Mac). On x86_64 the bundle gets another name; set `BUNDLE` for `run.sh`.

Build the image and start the container (from the repository root):

```sh
podman build --platform linux/arm64 -t maplibre-ivi-spike -f spike/wl-server/Containerfile spike/wl-server
podman volume create maplibre-ivi-work
podman run -d --init --name maplibre-ivi-spike --privileged \
  -v maplibre-ivi-work:/work maplibre-ivi-spike sleep infinity
podman exec -it maplibre-ivi-spike bash
```

With Docker, use the same commands with `docker`.

Inside the container:

```sh
cd /work
git clone --recursive https://github.com/toyota-connected/ivi-homescreen.git
git clone https://github.com/toyota-connected/ihs_wl_server.git
git clone https://github.com/toyota-connected/emb_cli.git
git clone --recursive --shallow-submodules https://github.com/maplibre/maplibre-native.git
# Check out the revisions in the table above for the same state.

# 1. ivi-homescreen: the shared library (for ihs_wl_server) and the shell.
cd /work/ivi-homescreen
export CC=clang-19 CXX=clang++-19
cmake -GNinja -S shared -B /work/build-shared \
  -DCMAKE_INSTALL_PREFIX=/work/prefix -DENABLE_DLT=OFF
ninja -C /work/build-shared install
cmake -GNinja -B /work/build-ihs -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_COMPOSITOR=ON -DBUILD_BACKEND_WAYLAND_EGL=ON -DDISABLE_PLUGINS=ON
ninja -C /work/build-ihs

# 2. emb and Flutter. bootstrap.sh installs Dart and emb.
eval "$(/work/emb_cli/bootstrap.sh --shellenv)"
export PATH="$PATH:$HOME/.local/state/Dart/install/bin"
emb flutter --flutter-version "$(cat .flutter-version)"
. ./setup_env.sh

# 3. The example app as an ivi-homescreen bundle. Its build hook compiles
#    ihs_wl_server with cargo against the shared library from step 1.
cat >> /work/ihs_wl_server/dart/ihs_wayland_server/example/pubspec.yaml <<'YAML'

hooks:
  user_defines:
    ihs_wayland_server:
      pkg_config_path: /work/prefix/lib/pkgconfig
YAML
export LIBCLANG_PATH=/usr/lib/llvm-19/lib
emb bundle --app-path /work/ihs_wl_server/dart/ihs_wayland_server/example \
  -m debug --build --exec-native
# Result: /work/ivi-homescreen/bundle/example-debug-arm64

# 4. MapLibre Native's GLFW app, with Wayland.
cd /work/maplibre-native
cmake --preset linux-opengl -DCMAKE_C_COMPILER=clang-19 \
  -DCMAKE_CXX_COMPILER=clang++-19 -DMLN_WITH_TOOLS=OFF
cmake --build build-linux-opengl --target mbgl-glfw

# 5. Run. The image contains run.sh as run-spike.
run-spike
```

Screenshots and logs land in `/work/out`. To watch and use it live over VNC, see [the immersive look](immersive-look.md#live-view-over-vnc). Copy them out with `podman cp maplibre-ivi-spike:/work/out .`.

## Pitfalls found

- **emb on arm64 hosts.** `emb bundle` sends its work to an x86_64 Docker container when the host is not x86_64, because `gen_snapshot` (needed for release builds) is x86_64 only. For debug builds, `--exec-native` builds on arm64 directly.
- **GLFW ignores activation tokens.** The example's `LAUNCH` setting binds the view to the client by `XDG_ACTIVATION_TOKEN`, which GLFW does not use, so the view stayed empty. Starting the client ourselves on the server's socket, with no `APP_ID`, binds the first window that maps.
- **Stale sockets.** A `wayland-ihs-0` socket left by an earlier run made the client connect before the server listened. The script deletes old sockets and takes the socket name from the server's "listening" log line.
- **Zombie processes.** With `sleep infinity` as the container's first process, processes that exit are never cleaned up and still show in `pgrep`. `podman run --init` avoids this.
- **No GPU means shared memory.** With CPU rendering, the client sends frames as `wl_shm` buffers. ihs_wl_server copies them into dma-bufs from a dma-heap or a GPU render node. By default it only tries contiguous (CMA) heaps; a VM usually has none, so `run.sh` sets `IHS_WL_STAGING_HEAP=system`.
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
