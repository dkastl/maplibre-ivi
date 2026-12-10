# maplibre-ivi

MapLibre maps for Flutter apps on in-vehicle infotainment (IVI) systems running embedded Linux, such as [Automotive Grade Linux](https://www.automotivelinux.org/) (AGL).

> **Status:** planning. Nothing runs yet. See the [issues](https://github.com/dkastl/maplibre-ivi/issues) for the roadmap.

## Why

Flutter is the easiest way to ship an app to AGL, through Toyota Connected's [ivi-homescreen](https://github.com/toyota-connected/ivi-homescreen) embedder. MapLibre's Flutter plugins support Android, iOS and the web, but not Linux. So a Flutter app on AGL has no open-source map today.

This project wants to close that gap. Its demo app should show what a modern open-source map can look like in a car, including the [immersive 3D map features](https://github.com/maplibre/maplibre/discussions/555) that MapLibre is working on: roof shapes, landmark meshes, ambient occlusion, shadows and lighting.

## Approach

[MapLibre Native](https://github.com/maplibre/maplibre-native) already runs on Linux with OpenGL ES (and Vulkan in progress). ivi-homescreen can show native rendering inside a Flutter app in several ways. We will try them in this order:

1. **Spike: Wayland client inside Flutter.** Run an unchanged MapLibre Native Linux app inside a Flutter widget with [ihs_wl_server](https://github.com/toyota-connected/ihs_wl_server). It needs no plugin code, so it shows quickly what the hardware can do.
2. **Plugin: external texture.** MapLibre Native renders into an OpenGL ES texture that is registered with ivi-homescreen's texture registrar, and Flutter draws it as a `Texture` widget. This is the main deliverable.
3. **Option: `nav_render_view`.** The [ivi-homescreen-plugins](https://github.com/toyota-connected/ivi-homescreen-plugins) repository has a `nav_render_view` plugin that loads a separate `libnav_render.so`. A MapLibre Native build of that library would fit this existing slot.

## Layout

| Folder | Contents |
| --- | --- |
| [`plugin/`](plugin/) | The ivi-homescreen plugin (C++) and its Dart package. |
| [`example/`](example/) | The demo Flutter app. |
| [`docs/`](docs/) | Notes on ivi-homescreen, targets and test setups. |

## Targets

- Any Linux desktop running Wayland (development)
- Raspberry Pi 5 (affordable hardware with a real GPU)
- AGL images, including the QEMU x86-64 image (to check that the app installs and runs as AGL users run it)

## Licence

[BSD-2-Clause](LICENSE), the same as MapLibre Native.
