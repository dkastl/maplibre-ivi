# Notes on ivi-homescreen

Checked against `toyota-connected/ivi-homescreen` and `toyota-connected/ivi-homescreen-plugins` in December 2026. These are notes for planning, not a specification: check the upstream code before relying on them.

## External textures

The texture registrar (`shell/platform/homescreen/flutter_desktop_texture_registrar.h`) supports four kinds of texture:

- an OpenGL texture that the plugin owns (GPU surface)
- an OpenGL texture that the plugin names again for each frame
- a pixel buffer that the embedder uploads
- a Vulkan image (`VkImage`)

The first kind matches MapLibre Native's OpenGL ES backend: render into a framebuffer whose colour attachment is the registered texture, then mark a new frame as available.

## Platform views

ivi-homescreen implements Flutter's `AndroidView` interface for platform views. A view is drawn either into a texture or into a compositor sub-surface. Existing examples:

- `FilamentView` and `LayerPlaygroundView` (sub-surface)
- [`ihs_shadertoy_view`](https://github.com/toyota-connected/ihs_shadertoy_view) (renders into a dma-buf that the compositor imports, with no copy)
- `nav_render_view` in ivi-homescreen-plugins (texture or sub-surface; loads `libnav_render.so`, see below)

## `nav_render_view`

The plugin loads `libnav_render.so` with `dlopen` and calls functions from it to set up a navigation renderer with a size, an asset path, a cache path and an access token. The library itself is not part of the repository. A MapLibre Native build that exports the same functions could fill this slot.

## Wayland clients inside Flutter

[`ihs_wl_server`](https://github.com/toyota-connected/ihs_wl_server) is an embedded Wayland server. A Flutter app can show the windows of ordinary Wayland clients inside its widgets, passed to the shell as dma-bufs. It is in early development.

## Web views

`webview_flutter_view` in ivi-homescreen-plugins targets the Chromium Embedded Framework. It is marked as work in progress and needs a custom Chromium build, so running MapLibre GL JS inside Flutter on ivi-homescreen is not a practical path for now.
