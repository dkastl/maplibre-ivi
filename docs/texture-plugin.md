# Design: the texture plugin

Issue [#2](https://github.com/dkastl/maplibre-ivi/issues/2). MapLibre Native renders into an OpenGL ES texture; Flutter shows it with a `Texture` widget.

## Decisions

### An FFI plugin, not a compiled-in plugin

ivi-homescreen has two plugin interfaces:

| | Compiled-in plugin | FFI plugin |
| --- | --- | --- |
| How it is loaded | built into the shell (ivi-homescreen-plugins) | the app's own `.so`, opened by Dart |
| Needs its own shell build | yes | no: any ivi-homescreen with `libihs_shared` ABI 1.27 or newer |
| Talks to Dart through | method channels | direct FFI calls |

We use the **FFI plugin**. The map then ships inside the app, and an AGL image needs no change. This is also the direction of Toyota Connected's newer plugins (ihs_wl_server, ihs_shadertoy_view).

`libihs_shared` gives an FFI library what a compiled-in plugin gets from its registrar:

- `ihs_pv_texture_registrar()`: the engine's texture registrar (ABI 1.26).
- `ihs_pv_egl_context()`: the shell's EGL display, config and a context to share with.
- `ihs_pv_post_platform_task()`: a way onto the platform thread, where both of the above must be called.
- The `FlutterDesktopTextureRegistrar*` functions themselves.

### A texture that may change each frame

We register a texture of type `kFlutterDesktopGpuSurfaceTypeGlTexture2DPerFrame` (ABI 1.27). The engine asks for the current GL texture each time we mark a new frame, so we can swap between buffers and change size without registering again.

### A thread of its own for the map

MapLibre Native's `Map` lives on a thread of its own, with MapLibre's run loop and its own EGL context. That context shares objects with the shell's, so the engine can sample the textures we render. Calls from Dart (camera, size, style) are posted to that run loop and return at once.

### Three buffers

The map renders into one of three textures, each with its own framebuffer and depth-stencil buffer. After a frame is finished (`glFinish`) it becomes the "front" texture and we mark a new frame. The engine's callback hands over the front texture; its release callback tells us when the engine no longer samples it. The map only renders into a texture that is neither the front one nor still held by the engine. If none is free, the frame is skipped and tried again 16 ms later.

The frames are shared (reference-counted) between the map, the texture registration and every frame the engine holds, so a late engine callback never touches freed memory. At teardown, a texture the engine still holds after a second is leaked rather than deleted.

### Pixel ratio

MapLibre's renderer keeps the pixel ratio it was created with. When the ratio changes (the window moves to a screen with another scale), the widget creates a new map, and the camera goes back to `initialCamera`.

### Upside down

OpenGL's framebuffer starts at the bottom row; Flutter's texture contract wants the top row first. The Dart widget flips the texture with a transform.

### Memory

MapLibre creates and deletes GL buffers all the time as tiles come into view and leave it. The buffers range from a few KB to several MB. With CPU rendering (Mesa llvmpipe) they live in the process's own heap. MapLibre frees them correctly: in the shuttle demo the live vertex and index buffers level off at about 300 MB after five minutes (`MAPLIBRE_IVI_STATS=1` logs them).

The process most likely keeps memory that has already been freed. glibc's malloc maps large blocks separately, but when it frees such a block it raises its threshold to that block's size (up to 32 MB). Later large buffers then go into the heap, which fragments and does not shrink. Without a fix the shell grew by 150–300 MB an hour, to more than 2 GB after six hours (issue [#64](https://github.com/dkastl/maplibre-ivi/issues/64)). Fewer malloc arenas (`MALLOC_ARENA_MAX`) do not help.

A fixed threshold (glibc only; musl ignores it) maps every block of that size or larger separately and returns it to the system when it is freed:

```bash
MALLOC_MMAP_THRESHOLD_=131072 homescreen ...
```

`tools/run-example.sh` sets it; pass another value to override it. On a target, set it where the shell is started (for example the systemd unit). With it, the growth slows and nearly stops: over four hours the hourly average went from 1.06 to 1.23 GB, rising by 87, 55 and 27 MB, and the peak stayed at about 1.3 GB in the third and fourth hour. Each block of 128 KB or more now costs its own `mmap` and `munmap`; in the demo that made no measurable difference (9.3 against 9.2 frames a second, 108 against 109 ms a frame).

### Its own C++ runtime

The library carries its own copy of GCC's C++ runtime, linked in and hidden (`-static-libstdc++ -static-libgcc` with `--exclude-libs,ALL`), and no C++ exception leaves its C API (the functions are `noexcept`). ivi-homescreen is built with libc++. With the runtime as a shared library, the library's exception calls went to the shell's libc++abi while the rest of its code used libstdc++: exceptions were not caught ("Unknown exception type") and the heap got corrupted. A second map app whose font server lacks some glyph ranges crashed within two minutes (issue [#72](https://github.com/dkastl/maplibre-ivi/issues/72)).

To check a build: `readelf -d libmaplibre_ivi.so` lists neither `libstdc++` nor `libgcc_s`, and `nm -D --undefined-only libmaplibre_ivi.so | grep __cxa` shows only glibc's `__cxa_atexit`, `__cxa_finalize` and `__cxa_thread_atexit_impl`. A Yocto recipe needs the static C++ runtime in its sysroot (`libstdc++-staticdev` with GCC's runtime).

## Not in the first version

- A Vulkan backend (the shell's Vulkan backends refuse GL textures; it would need MapLibre's Vulkan renderer and `VkImage` textures).
- Events from the map to Dart (style loaded, camera changed): a Dart native port later.
- Frame pacing against the display; for now at most 60 frames per second.
- Packaging: for now the library is built by hand with CMake and found through `MAPLIBRE_IVI_LIBRARY`. A build hook that builds it as part of `flutter build` is issue #15.
- A view from the driver's seat (free camera) and moving along roads: issue #10. The plugin already allows up to 85° of tilt.

## Layout

| Path | Contents |
| --- | --- |
| `plugin/native/` | The C++ library `libmaplibre_ivi.so` and its C header. |
| `plugin/lib/` | The Dart package: FFI bindings and the `MapLibreMap` widget. |
| `example/` | A demo app. |

## Build and run

The library needs a MapLibre Native checkout and an ivi-homescreen build with `libihs_shared` (ABI 1.27 or newer) and its pkg-config file.

```bash
cmake -S plugin/native -B plugin-build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DMLN_SOURCE_DIR=/path/to/maplibre-native \
  -DIHS_SOURCE_DIR=/path/to/ivi-homescreen
ninja -C plugin-build maplibre_ivi
```

An official MapLibre Native works. For [building shadows](shadows.md) and
[trees](trees.md), use the `ivi-experimental` branch named there.

Bundle the example with `emb bundle --app-path example -m debug --build` and start the shell with the library's path:

```bash
MAPLIBRE_IVI_LIBRARY=$PWD/plugin-build/libmaplibre_ivi.so \
  homescreen -b <bundle> --backend=wayland-egl
```

`tools/run-example.sh` does this inside the development container (see `spike/wl-server/`): headless sway, screenshots, or a live view with `VNC_PORT=5900 SECONDS_RUN=0`.

Switches for testing:

| Variable | Effect |
| --- | --- |
| `MAPLIBRE_IVI_DEBUG=1` | Logs texture hand-off and map events to stderr (first 200 lines). |
| `MAPLIBRE_IVI_STYLE=<url>` | Uses another style. |
| `MAPLIBRE_IVI_TILE_BORDERS=1` | Draws tile borders. |
| `MAPLIBRE_IVI_STATS=1` | Logs frames a second and render times every 5 s, and MapLibre's live GL buffers and their memory. |
| `MAPLIBRE_IVI_SELFTEST=1` | The example opens and closes the side panel, then removes and adds the map, on a timer. |

![The example on ivi-homescreen, rendered on the CPU](images/texture-plugin-tokyo.png)
