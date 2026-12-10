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

The map renders into one of three textures, each with its own framebuffer and depth-stencil buffer. After a frame is finished (`glFinish`) it becomes the "front" texture and we mark a new frame. The engine's callback hands over the front texture; its release callback tells us when the engine no longer samples it. The map only renders into a texture that is neither the front one nor still held by the engine.

### Upside down

OpenGL's framebuffer starts at the bottom row; Flutter's texture contract wants the top row first. The Dart widget flips the texture with a transform.

## Not in the first version

- A Vulkan backend (the shell's Vulkan backends refuse GL textures; it would need MapLibre's Vulkan renderer and `VkImage` textures).
- Events from the map to Dart (style loaded, camera changed): a Dart native port later.
- Frame pacing against the display; for now at most 60 frames per second.
- Packaging: for now the library is built with CMake and copied into the bundle. A build hook that compiles it as part of `flutter build` comes later.

## Layout

| Path | Contents |
| --- | --- |
| `plugin/native/` | The C++ library `libmaplibre_ivi.so` and its C header. |
| `plugin/lib/` | The Dart package: FFI bindings and the `MapLibreMap` widget. |
| `example/` | A demo app. |
